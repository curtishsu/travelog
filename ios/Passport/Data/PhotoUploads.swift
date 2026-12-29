import Observation
import PhotosUI
import SwiftUI

/// Photos on their way to the server. Lives outside the editor, so uploads continue after it closes.
@MainActor
@Observable
final class PhotoUploads {
    enum Status: Equatable {
        case waiting
        case uploading(Double)
        case failed(String)
    }

    struct Upload: Identifiable {
        let id = UUID()
        let item: PhotosPickerItem
        let tripID: UUID
        let dayID: UUID
        var status: Status = .waiting
    }

    private static let maxAtOnce = 2

    private(set) var uploads: [Upload] = []
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    private let store: TripStore

    init(store: TripStore) {
        self.store = store
    }

    func uploads(for dayID: UUID) -> [Upload] { uploads.filter { $0.dayID == dayID } }

    func add(_ items: [PhotosPickerItem], to dayID: UUID, of tripID: UUID) {
        uploads += items.map { Upload(item: $0, tripID: tripID, dayID: dayID) }
        startNext()
    }

    func retry(_ id: UUID) {
        setStatus(.waiting, for: id)
        startNext()
    }

    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        uploads.removeAll { $0.id == id }
        startNext()
    }

    private func startNext() {
        while tasks.count < Self.maxAtOnce, let next = uploads.first(where: { $0.status == .waiting }) {
            setStatus(.uploading(0), for: next.id)
            tasks[next.id] = Task { await run(next) }
        }
        updateBackgroundTime()
    }

    private func run(_ upload: Upload) async {
        do {
            guard let original = try await upload.item.loadTransferable(type: Data.self) else {
                throw APIError(message: "This photo couldn't be read from your library.")
            }
            let jpeg = try await Task.detached(priority: .userInitiated) { try JPEGResizer.resize(original) }.value
            try Task.checkCancellation()
            try await store.uploadPhoto(jpeg, to: upload.dayID, of: upload.tripID) { fraction in
                Task { @MainActor in self.report(fraction, for: upload.id) }
            }
            uploads.removeAll { $0.id == upload.id }
        } catch {
            if !Task.isCancelled { setStatus(.failed(error.localizedDescription), for: upload.id) }
        }
        guard !Task.isCancelled else { return }
        tasks[upload.id] = nil
        startNext()
    }

    private func report(_ fraction: Double, for id: UUID) {
        if case .uploading = uploads.first(where: { $0.id == id })?.status { setStatus(.uploading(fraction), for: id) }
    }

    private func setStatus(_ status: Status, for id: UUID) {
        guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
        uploads[index].status = status
    }

    /// Asks iOS for a little more time, so an upload can finish if the person leaves the app.
    private func updateBackgroundTime() {
        if tasks.isEmpty {
            endBackgroundTime()
        } else if backgroundTime == .invalid {
            backgroundTime = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTime() }
            }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }
}
