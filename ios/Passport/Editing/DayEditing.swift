import CoreGraphics
import Foundation
import Observation

/// A day's unsaved changes, including photos to add and delete. Nothing reaches the server until `save`.
/// What a failed save did finish leaves the draft, so saving again only does the rest.
@MainActor
@Observable
final class DayEditing {
    typealias PhotoSource = @Sendable () async throws -> Data?

    enum Preview {
        case loading
        case ready(CGImage)
        case unreadable
    }

    struct NewPhoto: Identifiable {
        let id = UUID()
        /// Reads the photo from the library when it's needed, so full-size photos don't pile up in memory.
        let load: PhotoSource
        var preview: Preview = .loading
        var hasFailed = false
        /// Set while the photo is being sent, and kept if the answer never came. The server may have it then.
        var sentSize: PixelSize?
    }

    struct Progress: Equatable {
        let label: String
        /// Nil when there's nothing to measure.
        var fraction: Double?
    }

    private static let maxAtOnce = 2
    /// Stops trying the rest after this many server failures in one save.
    private static let maxFailures = 3

    let tripID: UUID
    private(set) var day: TripDay
    var draft: DayDraft
    /// A hashtag that's typed but not added yet.
    var pendingTag = ""
    private(set) var newPhotos: [NewPhoto] = []
    private(set) var removedPhotoIDs: Set<UUID> = []
    private(set) var progress: Progress?
    private var hasSavedPart = false
    var error: String?

    private var original: DayDraft
    private let store: TripStore
    /// The day's changes were sent and the answer got lost.
    private var isDayUncertain = false
    /// Saved photos this editor can account for. Any other one may be from a lost answer.
    @ObservationIgnored private var knownPhotoIDs: Set<UUID> = []
    @ObservationIgnored private var uploadFractions: [UUID: Double] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var previews: Task<Void, Never>?
    @ObservationIgnored private let backgroundTime = BackgroundTime()

    init(store: TripStore, tripID: UUID, day: TripDay) {
        self.store = store
        self.tripID = tripID
        self.day = day
        let draft = DayDraft(day)
        self.draft = draft
        original = draft
    }

    var isSaving: Bool { progress != nil }
    /// True after a save that failed partway, or may have. Discarding can't undo what it saved.
    var mayHaveSavedPart: Bool { hasSavedPart || isUncertain }
    private var isUncertain: Bool { isDayUncertain || newPhotos.contains { $0.sentSize != nil } }
    var isTripLocked: Bool { store.trip(tripID)?.isContentLocked ?? false }

    var isDirty: Bool {
        draft != original || pendingTag.nilIfBlank != nil || !newPhotos.isEmpty || !removedPhotoIDs.isEmpty
    }

    /// The day's photos on the server, without the ones being removed.
    var savedPhotos: [TripPhoto] { storedPhotos.filter { !removedPhotoIDs.contains($0.id) } }
    private var storedPhotos: [TripPhoto] { store.trip(tripID)?.days.first { $0.id == day.id }?.photos ?? [] }

    static func count(_ photos: Int) -> String { photos == 1 ? "1 photo" : "\(photos) photos" }

    // MARK: Editing

    /// Moves to another day, dropping any unsaved changes.
    func open(_ next: TripDay) {
        reset(to: store.trip(tripID)?.days.first { $0.id == next.id } ?? next)
    }

    /// Lets go of held photos and stops any save.
    func close() {
        saving?.cancel()
        reset(to: day)
    }

    private func reset(to day: TripDay) {
        previews?.cancel()
        previews = nil
        self.day = day
        draft = DayDraft(day)
        original = draft
        pendingTag = ""
        newPhotos = []
        removedPhotoIDs = []
        hasSavedPart = false
        isDayUncertain = false
        error = nil
    }

    func addPhotos(_ sources: [PhotoSource]) {
        newPhotos += sources.map { NewPhoto(load: $0) }
        loadPreviews()
    }

    func removeNew(_ id: UUID) { newPhotos.removeAll { $0.id == id } }
    func removeSaved(_ id: UUID) { removedPhotoIDs.insert(id) }

    /// One at a time, because each full-size photo is in memory while its preview is made.
    private func loadPreviews() {
        guard previews == nil else { return }
        previews = Task {
            while !Task.isCancelled, let next = newPhotos.first(where: { if case .loading = $0.preview { true } else { false } }) {
                let image = await Self.preview(of: next.load)
                guard !Task.isCancelled else { return }
                update(next.id) { $0.preview = image.map(Preview.ready) ?? .unreadable }
            }
            if !Task.isCancelled { previews = nil }
        }
    }

    nonisolated private static func preview(of load: @escaping PhotoSource) async -> CGImage? {
        guard let data = try? await load() else { return nil }
        return await Task.detached(priority: .userInitiated) { JPEGResizer.thumbnail(data, pixels: 400) }.value
    }

    private func update(_ id: UUID, _ change: (inout NewPhoto) -> Void) {
        if let index = newPhotos.firstIndex(where: { $0.id == id }) { change(&newPhotos[index]) }
    }

    // MARK: Saving

    /// Runs `finish` only if everything was saved.
    func save(then finish: @escaping () -> Void) {
        guard !isSaving else { return }
        if let tag = Limits.tag(pendingTag), !draft.hashtags.contains(tag) { draft.hashtags.append(tag) }
        pendingTag = ""
        if let problem = draft.problem {
            error = problem
            return
        }
        progress = Progress(label: "Saving…")
        backgroundTime.begin()
        saving = Task {
            let failure = await saveAll()
            backgroundTime.end()
            progress = nil
            saving = nil
            guard !Task.isCancelled else { return }
            if let failure { error = failure } else { finish() }
        }
    }

    /// The day first, then new photos, and deletes only once nothing else can fail.
    /// Returns what went wrong, or nil.
    private func saveAll() async -> String? {
        var saved: [String] = []
        let toUpload = newPhotos.count
        let toDelete = removedPhotoIDs.count
        for index in newPhotos.indices { newPhotos[index].hasFailed = false }

        func report(_ reason: String) -> String {
            var parts: [String] = []
            if !saved.isEmpty { parts.append("Saved: \(saved.joined(separator: ", ")).") } else if !isUncertain { parts.append("Nothing was saved.") }
            var left: [String] = []
            if draft.changes(from: day) != nil { left.append("changes to the day") }
            if !newPhotos.isEmpty { left.append("\(newPhotos.count) new \(newPhotos.count == 1 ? "photo" : "photos")") }
            if !left.isEmpty { parts.append("Not saved: \(left.joined(separator: ", ")).") }
            if !removedPhotoIDs.isEmpty { parts.append("Not deleted: \(Self.count(removedPhotoIDs.count)).") }
            if isUncertain {
                parts.append("The connection dropped, so some of this may have been saved already. Tap Save to check and finish the rest.")
            } else {
                parts += [reason, "Tap Save to try the rest again."]
            }
            return parts.joined(separator: " ")
        }

        do {
            if try await saveDay() {
                saved.append("changes to the day")
                hasSavedPart = true
            }
        } catch {
            return report(Self.reason(error))
        }

        let problem = await uploadPhotos()
        if newPhotos.count < toUpload {
            saved.append("\(toUpload - newPhotos.count) of \(toUpload) new \(toUpload == 1 ? "photo" : "photos")")
            hasSavedPart = true
        }
        if !newPhotos.isEmpty { return report(problem ?? "Something went wrong.") }

        for (index, id) in removedPhotoIDs.sorted(by: { $0.uuidString < $1.uuidString }).enumerated() {
            progress = Progress(label: "Deleting photo \(index + 1) of \(toDelete)")
            do {
                // Harmless to repeat after a lost answer. The server accepts deleting a photo that's gone.
                try await store.deletePhoto(id, from: day.id, of: tripID)
                removedPhotoIDs.remove(id)
                hasSavedPart = true
            } catch {
                if index > 0 { saved.append("\(index) of \(toDelete) photo deletions") }
                return report(Self.reason(error))
            }
        }
        return nil
    }

    /// Returns true if there was something to save.
    private func saveDay() async throws -> Bool {
        if isDayUncertain, try await catchUp() { return true }
        guard let changes = draft.changes(from: day) else { return false }
        do {
            try await store.updateDay(day.id, of: tripID, changes)
        } catch {
            guard Self.mayHaveSaved(error) else { throw error }
            isDayUncertain = true
            // If this can't tell either, the next save asks again before sending anything.
            if (try? await catchUp()) == true { return true }
            throw error
        }
        day = store.trip(tripID)?.days.first { $0.id == day.id } ?? day
        draft = DayDraft(day)
        original = draft
        return true
    }

    /// Finds out what the server has after a lost answer. Returns true if the day's changes are all there.
    private func catchUp() async throws -> Bool {
        let latest = try await latestDay()
        draft = draft.rebased(from: day, onto: latest)
        day = latest
        original = DayDraft(latest)
        isDayUncertain = false
        guard draft.changes(from: day) == nil else { return false }
        draft = original
        return true
    }

    private func latestDay() async throws -> TripDay {
        guard let latest = try await store.refreshTrip(tripID).days.first(where: { $0.id == day.id }) else {
            throw APIError(message: "This day is no longer part of the trip.")
        }
        return latest
    }

    /// Uploads new photos, two at a time. Each one leaves `newPhotos` when it's saved. Returns why any are left.
    private func uploadPhotos() async -> String? {
        guard !newPhotos.isEmpty else { return nil }
        let total = newPhotos.count
        uploadFractions = [:]
        showUploadProgress(total)
        do {
            if newPhotos.contains(where: { $0.sentSize != nil }) {
                try await findSentPhotos()
            } else {
                knownPhotoIDs = Set(storedPhotos.map(\.id))
            }
        } catch {
            return error.localizedDescription
        }

        var problems: [UUID: String] = [:]
        var lastProblem: String?
        var failures = 0
        var waiting = newPhotos.map(\.id)
        while !waiting.isEmpty, !Task.isCancelled {
            var stops = false
            await withTaskGroup(of: (UUID, (any Error)?).self) { group in
                func startNext() {
                    guard !stops, !waiting.isEmpty else { return }
                    let id = waiting.removeFirst()
                    group.addTask { (id, await self.upload(id, total: total)) }
                }
                for _ in 0..<Self.maxAtOnce { startNext() }
                for await (id, error) in group {
                    if let error {
                        problems[id] = Self.reason(error)
                        lastProblem = Self.reason(error)
                        update(id) { $0.hasFailed = true }
                        let mayHaveSaved = Self.mayHaveSaved(error)
                        if mayHaveSaved || (error as? APIError)?.status != nil { failures += 1 }
                        // A lost answer has to be cleared up before more photos go out.
                        if mayHaveSaved { stops = true }
                        let isOffline = error is URLError && !mayHaveSaved
                        if isOffline || (error as? APIError)?.status == 401 || failures >= Self.maxFailures { waiting = [] }
                    }
                    startNext()
                }
            }
            if newPhotos.contains(where: { $0.sentSize != nil }) {
                do { try await findSentPhotos() } catch { return error.localizedDescription }
                showUploadProgress(total)
            }
        }
        return newPhotos.lazy.compactMap { problems[$0.id] }.first ?? lastProblem
    }

    /// Returns the error, or nil if the photo was saved.
    private func upload(_ id: UUID, total: Int) async -> (any Error)? {
        guard let photo = newPhotos.first(where: { $0.id == id }) else { return nil }
        do {
            guard let source = try await photo.load() else { throw APIError(message: "A photo couldn't be read from your library.") }
            var limit = JPEGResizer.maxPixels
            var jpeg = Data()
            var size: PixelSize?
            repeat {
                (jpeg, size) = try await Self.prepare(source, limit: limit)
                limit = max(size?.width ?? 0, size?.height ?? 0) - 16
                // Photos sent together get slightly different sizes. If an answer is lost, the size tells which one arrived.
            } while size != nil && limit > 0 && newPhotos.contains { $0.sentSize == size }
            try Task.checkCancellation()
            update(id) { $0.sentSize = size }
            let saved = try await store.uploadPhoto(jpeg, to: day.id, of: tripID) { fraction in
                Task { @MainActor in self.report(fraction, for: id, total: total) }
            }
            knownPhotoIDs.insert(saved.id)
            newPhotos.removeAll { $0.id == id }
            showUploadProgress(total)
            return nil
        } catch {
            if !Self.mayHaveSaved(error) { update(id) { $0.sentSize = nil } }
            return error
        }
    }

    nonisolated private static func prepare(_ data: Data, limit: Int) async throws -> (Data, PixelSize?) {
        try await Task.detached(priority: .userInitiated) {
            let jpeg = try JPEGResizer.resize(data, limit: limit)
            return (jpeg, JPEGResizer.pixelSize(of: jpeg))
        }.value
    }

    /// Looks on the server for photos whose answer got lost, and drops the ones that arrived from the draft.
    private func findSentPhotos() async throws {
        var unknown = try await latestDay().photos.filter { !knownPhotoIDs.contains($0.id) }
        for photo in newPhotos {
            guard let size = photo.sentSize else { continue }
            if let index = unknown.firstIndex(where: { $0.width == size.width && $0.height == size.height }) {
                knownPhotoIDs.insert(unknown.remove(at: index).id)
                newPhotos.removeAll { $0.id == photo.id }
            } else {
                update(photo.id) { $0.sentSize = nil }
            }
        }
    }

    private func report(_ fraction: Double, for id: UUID, total: Int) {
        guard isSaving, newPhotos.contains(where: { $0.id == id }) else { return }
        uploadFractions[id] = fraction
        showUploadProgress(total)
    }

    private func showUploadProgress(_ total: Int) {
        let done = total - newPhotos.count
        let partial = newPhotos.compactMap { uploadFractions[$0.id] }.reduce(0, +)
        progress = Progress(label: "Saving photo \(min(done + 1, total)) of \(total)", fraction: min((Double(done) + partial) / Double(total), 1))
    }

    // MARK: Errors

    /// These happen before anything is sent.
    private static let notSent: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
        .internationalRoamingOff, .callIsActive, .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection,
    ]

    private static func mayHaveSaved(_ error: any Error) -> Bool {
        if let error = error as? APIError { return error.mayHaveSaved }
        if let error = error as? URLError { return !notSent.contains(error.code) }
        return false
    }

    private static func reason(_ error: any Error) -> String {
        // The usual message asks the person to refresh and check, which saving again does here.
        let isLostAnswer = mayHaveSaved(error) && (error as? APIError)?.status == nil
        return isLostAnswer ? "The connection dropped." : error.localizedDescription
    }
}
