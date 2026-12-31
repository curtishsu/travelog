import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class TripStore {
    /// What screens show. In Guest Mode, locked content is already removed.
    private(set) var trips: [Trip] = []
    /// The full trips. Only this class uses them, for saving changes.
    @ObservationIgnored private var allTrips: [Trip] = []
    /// Goes up when `trips` changes, so views can watch it without comparing every trip.
    private(set) var tripsVersion = 0
    /// Starts on, so locked entries stay hidden until the real setting has loaded.
    private(set) var guestMode = true
    /// True once there are trips to show, saved or fresh.
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    /// True once this session has the latest trips. Editing waits for it, so changes never start from old text.
    private(set) var isUpToDate = false
    private(set) var companions = Companions()
    private(set) var companionsVersion = 0
    /// Why people and groups couldn't load, if they couldn't.
    private(set) var companionsError: String?
    var errorMessage: String?

    private let repository: TripRepository
    private let userID: UUID
    /// Goes up when the person changes Guest Mode, so an older answer can't undo the change.
    @ObservationIgnored private var guestModeChanges = 0
    @ObservationIgnored private var guestModeSaves = 0
    /// Goes up when trips are edited here, so a refresh that started earlier can't undo the edit.
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var companionEdits = 0
    /// Trips that may have been created even though the request failed, by lowercase name, with
    /// the ids that already existed. The next try looks for the trip first.
    @ObservationIgnored private var uncertainTrips: [String: Set<UUID>] = [:]
    /// Groups the server created before failing, by lowercase name. The next try finishes them.
    @ObservationIgnored private var unfinishedGroups: [String: UUID] = [:]

    init(repository: TripRepository, userID: UUID) {
        self.repository = repository
        self.userID = userID
    }

    /// Shows the saved trips right away, then replaces them with the latest.
    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if !hasLoaded { await showSaved() }
        do {
            let changes = guestModeChanges
            let wasSaving = guestModeSaves > 0
            async let latest: Void = refreshTrips()
            async let latestCompanions: Void = refreshCompanions()
            let guestMode = try await repository.fetchGuestMode()
            if changes == guestModeChanges, !wasSaving {
                show(guestMode: guestMode)
                await repository.saveGuestMode(guestMode, for: userID)
            }
            try await latest
            isUpToDate = true
            Performance.logSinceLaunch("fresh trips ready")
            errorMessage = nil
            await latestCompanions
        } catch is CancellationError {
            // The screen went away or the person pulled to refresh again.
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fetches again if a trip was edited in the meantime.
    private func refreshTrips() async throws {
        while true {
            let started = edits
            let latest = try await repository.fetchTrips()
            await prepareCovers(latest.trips)
            guard started == edits else { continue }
            // Nothing can run between the check and this, so an edit can't be lost.
            show(latest.trips)
            await repository.saveTrips(latest.response, for: userID)
            // An edit during the save wrote its own copy, which may have been replaced just now.
            if started != edits { await repository.saveTrips(allTrips, for: userID) }
            return
        }
    }

    private func showSaved() async {
        guard let saved = await repository.savedTrips(for: userID) else { return }
        let changes = guestModeChanges
        let savedGuestMode = await repository.savedGuestMode(for: userID) ?? true
        if changes == guestModeChanges { show(guestMode: savedGuestMode) }
        if let saved = await repository.savedCompanions(for: userID), companionsVersion == 0 { show(saved) }
        await prepareCovers(saved)
        show(saved)
        Performance.logSinceLaunch("saved trips ready")
    }

    /// Before the cards appear, so their photos wait for one batch instead of asking one by one.
    private func prepareCovers(_ trips: [Trip]) async {
        await repository.preparePhotos(
            trips.compactMap(cover(of:)).flatMap { [$0.thumbnailURL, $0.fullURL] }
        )
    }

    private func show(_ newTrips: [Trip]) {
        if !hasLoaded || newTrips != allTrips {
            allTrips = newTrips
            publish()
        }
        hasLoaded = true
    }

    private func show(guestMode enabled: Bool) {
        guard enabled != guestMode else { return }
        guestMode = enabled
        publish()
    }

    private func publish() {
        trips = guestMode ? allTrips.map(\.maskedForGuests) : allTrips
        tripsVersion += 1
    }

    func trip(_ id: UUID) -> Trip? { trips.first { $0.id == id } }

    // MARK: Editing

    var canEdit: Bool { repository.canEdit }

    /// Why trips can't be changed right now, or nil if they can.
    var editingBlock: String? {
        if !repository.canEdit {
            return "Editing isn't set up in this copy of the app. Add the web app's address to Config/Secrets.xcconfig and build again."
        }
        if guestMode { return "Turn off Guest Mode in Settings to make changes." }
        if !isUpToDate { return "Your latest trips haven't loaded yet. Check your connection, then pull down on the Journal to refresh." }
        return nil
    }

    /// Creates a trip. Returns it, and a message if its dates overlap other trips.
    func createTrip(_ draft: TripDraft) async throws -> (id: UUID, warning: String?) {
        let created = try await create(draft.creation(timeZone: .current))
        // The trip exists now, so a problem loading it must not look like it wasn't created.
        if let trip = try? await repository.fetchTrip(created.id) {
            await commit { $0.removeAll { $0.id == trip.id }; $0.append(trip) }
        } else {
            await load()
        }
        return (created.id, Self.message(for: created.overlap))
    }

    /// Creates the trip. If the answer never arrives, or the server fails partway, this looks for
    /// the trip instead of leaving the person to create it twice.
    private func create(_ trip: TripCreate) async throws -> (id: UUID, overlap: OverlapWarning?) {
        let key = trip.name.lowercased()
        let known = uncertainTrips[key] ?? Set(allTrips.map(\.id))
        if uncertainTrips[key] != nil {
            if let id = try await finishCreating(trip, known: known) { return (id, nil) }
            uncertainTrips[key] = nil
        }
        do {
            let created = try await repository.createTrip(trip)
            edits += 1
            return created
        } catch let error as APIError where error.mayHaveSaved {
            uncertainTrips[key] = known
            guard let id = try? await finishCreating(trip, known: known) else { throw error }
            return (id, nil)
        }
    }

    /// Finds a trip that was created without an answer, and adds any details that are missing.
    private func finishCreating(_ trip: TripCreate, known: Set<UUID>) async throws -> UUID? {
        try await refreshTrips()
        guard let match = allTrips.first(where: { trip.matches($0) && !known.contains($0.id) }) else { return nil }
        guard match.days.count == TripDates.length(from: trip.startDate, to: trip.endDate) else {
            throw APIError(message: "“\(trip.name)” was only partly created. Delete it in the Journal, then try again.")
        }
        if let missing = trip.missing(from: match) { _ = try await updateTrip(match.id, missing) }
        uncertainTrips[trip.name.lowercased()] = nil
        return match.id
    }

    /// Trips whose names can't be used again. One that may come from an unanswered request isn't
    /// among them, because trying again finishes that trip.
    var tripsWithTakenNames: [Trip] {
        trips.filter { trip in uncertainTrips[trip.name.lowercased()].map { $0.contains(trip.id) } ?? true }
    }

    // MARK: Quick add

    func createPastTrip(_ trip: QuickTrip) async throws -> UUID {
        try await create(trip.creation(timeZone: .current)).id
    }

    /// Adds places and hashtags to the trip's days. It starts from what the server has, so trying
    /// again only sends what's missing.
    func fillPastTrip(_ id: UUID, from quick: QuickTrip, progress: (Double) -> Void) async throws {
        var trip = try await repository.fetchTrip(id)
        let updates = quick.updates(for: trip)
        do {
            for (index, update) in updates.enumerated() {
                progress(Double(index) / Double(updates.count))
                let day = try await repository.updateDay(update.dayIndex, of: id, update.changes)
                if let position = trip.days.firstIndex(where: { $0.id == day.id }) { trip.days[position] = day }
            }
        } catch {
            await commit { $0.removeAll { $0.id == id }; $0.append(trip) }
            throw error
        }
        await commit { $0.removeAll { $0.id == id }; $0.append(trip) }
    }

    // MARK: Companions

    /// Fetches again if someone was edited in the meantime.
    func refreshCompanions() async {
        guard repository.canEdit else { return }
        do {
            while true {
                let started = companionEdits
                let latest = try await repository.fetchCompanions()
                guard started == companionEdits else { continue }
                show(latest)
                companionsError = nil
                await repository.saveCompanions(latest, for: userID)
                return
            }
        } catch {
            if !Task.isCancelled { companionsError = error.localizedDescription }
        }
    }

    func createPerson(_ input: PersonInput) async throws -> Person {
        let known = Set(companions.people.map(\.id))
        let person: Person
        do {
            person = try await repository.createPerson(input)
        } catch let error as APIError where error.mayHaveSaved {
            await refreshCompanions()
            guard let saved = companions.people.first(where: {
                !known.contains($0.id) && $0.firstName == input.firstName && ($0.lastName ?? "") == (input.lastName ?? "")
            }) else { throw error }
            return saved
        }
        await commitCompanions { $0.save(person) }
        return person
    }

    func updatePerson(_ id: UUID, _ input: PersonInput) async throws {
        let person = try await repository.updatePerson(id, input)
        await commitCompanions { $0.save(person) }
    }

    func deletePerson(_ id: UUID) async throws {
        try await repository.deletePerson(id)
        await commitCompanions { $0.removePerson(id) }
        await commit { trips in
            for index in trips.indices { trips[index].companionPersonIDs.removeAll { $0 == id } }
        }
    }

    func createGroup(_ input: GroupInput) async throws -> TripGroup {
        let key = (input.name ?? "").lowercased()
        let group: TripGroup
        if let id = unfinishedGroups[key], companions.group(id) != nil {
            group = try await repository.updateGroup(id, input)
        } else {
            let known = Set(companions.groups.map(\.id))
            do {
                group = try await repository.createGroup(input)
            } catch {
                // The server adds the group before checking its members, so a failure can leave it empty.
                await refreshCompanions()
                unfinishedGroups[key] = companions.groups.first { !known.contains($0.id) && $0.name.lowercased() == key }?.id
                throw error
            }
        }
        unfinishedGroups[key] = nil
        await commitCompanions { $0.save(group) }
        return group
    }

    func updateGroup(_ id: UUID, _ input: GroupInput) async throws {
        do {
            let group = try await repository.updateGroup(id, input)
            await commitCompanions { $0.save(group) }
        } catch {
            // The server saves in steps, so part of the change may be there.
            await refreshCompanions()
            throw error
        }
    }

    func deleteGroup(_ id: UUID) async throws {
        try await repository.deleteGroup(id)
        await commitCompanions { $0.removeGroup(id) }
        await commit { trips in
            for index in trips.indices { trips[index].companionGroupIDs.removeAll { $0 == id } }
        }
    }

    private func commitCompanions(_ change: (inout Companions) -> Void) async {
        companionEdits += 1
        var updated = companions
        change(&updated)
        show(updated)
        await repository.saveCompanions(updated, for: userID)
    }

    private func show(_ updated: Companions) {
        guard updated != companions || companionsVersion == 0 else { return }
        companions = updated
        companionsVersion += 1
    }

    func updateTrip(_ id: UUID, _ update: TripUpdate) async throws -> String? {
        let result = try await repository.updateTrip(id, update)
        await commit { trips in
            guard let index = trips.firstIndex(where: { $0.id == id }) else { return }
            var updated = result.trip
            // A photo may have finished uploading after the server put this answer together.
            for day in updated.days.indices {
                if let current = trips[index].days.first(where: { $0.id == updated.days[day].id }) {
                    updated.days[day].photos = current.photos
                }
            }
            trips[index] = updated
        }
        // Without new dates, the overlap was already there.
        return update.startDate == nil ? nil : Self.message(for: result.overlap)
    }

    func deleteTrip(_ id: UUID) async throws {
        try await repository.deleteTrip(id)
        await commit { $0.removeAll { $0.id == id } }
    }

    func updateDay(_ dayID: UUID, of tripID: UUID, _ update: DayUpdate) async throws {
        // Looked up now, because changing a trip's dates renumbers its days.
        guard let dayIndex = trip(tripID)?.days.first(where: { $0.id == dayID })?.dayIndex else {
            throw APIError(message: "This day is no longer part of the trip.")
        }
        let day = try await repository.updateDay(dayIndex, of: tripID, update)
        await commitDay(dayID, of: tripID) { current in
            let photos = current.photos
            current = day
            current.photos = photos
        }
    }

    /// Loads one trip again, to see what the server has after an answer got lost.
    func refreshTrip(_ id: UUID) async throws -> Trip {
        let trip = try await repository.fetchTrip(id)
        await commit { trips in
            if let index = trips.firstIndex(where: { $0.id == id }) { trips[index] = trip }
        }
        return trip
    }

    func searchPlaces(_ query: String) async throws -> [PlaceSuggestion] {
        try await repository.searchPlaces(query)
    }

    func uploadPhoto(_ jpeg: Data, to dayID: UUID, of tripID: UUID, progress: @escaping @Sendable (Double) -> Void) async throws -> TripPhoto {
        let photo = try await repository.uploadPhoto(jpeg, tripID: tripID, dayID: dayID, progress: progress)
        await commitDay(dayID, of: tripID) { day in
            if !day.photos.contains(where: { $0.id == photo.id }) { day.photos.append(photo) }
        }
        return photo
    }

    func deletePhoto(_ photoID: UUID, from dayID: UUID, of tripID: UUID) async throws {
        try await repository.deletePhoto(photoID)
        await commitDay(dayID, of: tripID) { $0.photos.removeAll { $0.id == photoID } }
    }

    private func commitDay(_ dayID: UUID, of tripID: UUID, _ change: (inout TripDay) -> Void) async {
        await commit { trips in
            guard let trip = trips.firstIndex(where: { $0.id == tripID }),
                  let day = trips[trip].days.firstIndex(where: { $0.id == dayID }) else { return }
            change(&trips[trip].days[day])
        }
    }

    /// Applies what the server saved, and updates the copy on the phone.
    private func commit(_ change: (inout [Trip]) -> Void) async {
        var updated = allTrips
        change(&updated)
        updated = updated.enumerated().sorted {
            $0.element.startDate == $1.element.startDate ? $0.offset < $1.offset : $0.element.startDate > $1.element.startDate
        }.map(\.element)
        edits += 1
        allTrips = updated
        publish()
        await repository.saveTrips(updated, for: userID)
    }

    private static func message(for overlap: OverlapWarning?) -> String? {
        guard let overlap else { return nil }
        let names = overlap.overlaps.map(\.name)
        return names.isEmpty ? overlap.message : "The dates overlap with \(names.formatted(.list(type: .and)))."
    }

    /// Hashtags and trip types used before, most used first.
    var knownHashtags: [String] { Self.ranked(trips.flatMap(\.days).flatMap(\.hashtags).map(\.hashtag)) }
    var knownTypes: [String] { Self.ranked(trips.flatMap(\.typeNames)) }

    private static func ranked(_ values: [String]) -> [String] {
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    // MARK: Today

    /// The trip happening now and its day for today, using the trip's own time zone.
    func current(at now: Date) -> (trip: Trip, day: TripDay)? {
        for trip in trips where !(guestMode && trip.isContentLocked) {
            let today = TripDates.today(in: trip.timezone.flatMap(TimeZone.init(identifier:)) ?? .current, now: now)
            guard trip.startDate <= today, trip.endDate >= today,
                  let day = trip.days.first(where: { $0.date == today }), !hides(day, in: trip) else { continue }
            return (trip, day)
        }
        return nil
    }

    /// Hides locked content right away, and shows it again only if the change can't be saved.
    func turnOnGuestMode() async throws {
        try await changeGuestMode(to: true, showFirst: true) { try await repository.turnOnGuestMode() }
    }

    func turnOffGuestMode(password: String) async throws {
        try await changeGuestMode(to: false, showFirst: false) { try await repository.turnOffGuestMode(password: password) }
    }

    private func changeGuestMode(to enabled: Bool, showFirst: Bool, save: () async throws -> Void) async throws {
        guestModeChanges += 1
        guestModeSaves += 1
        defer { guestModeSaves -= 1 }
        if showFirst { show(guestMode: enabled) }
        do {
            try await save()
        } catch {
            if showFirst { show(guestMode: !enabled) }
            throw error
        }
        show(guestMode: enabled)
        await repository.saveGuestMode(enabled, for: userID)
    }

    // MARK: Photos

    /// The photo on a trip's card, from a favorite day if there is one.
    func cover(of trip: Trip) -> TripPhoto? {
        let visible = trip.days.filter { !hides($0, in: trip) && !$0.photos.isEmpty }
        return (visible.first(where: \.isFavorite) ?? visible.first)?.photos.first
    }

    func photo(for storedURL: String, target: PhotoTarget) async -> UIImage? {
        await repository.photo(for: storedURL, target: target)
    }

    func cachedPhoto(for storedURL: String, target: PhotoTarget) -> UIImage? {
        repository.cachedPhoto(for: storedURL, target: target)
    }

    func prepareThumbnails(_ photos: [TripPhoto]) async {
        await repository.preparePhotos(photos.map(\.thumbnailURL))
    }

    // MARK: Guest Mode

    func hidesReflection(of trip: Trip) -> Bool {
        guestMode && (trip.isContentLocked || trip.isReflectionLocked)
    }

    func hides(_ day: TripDay, in trip: Trip) -> Bool {
        guestMode && (trip.isContentLocked || day.isLocked)
    }
}
