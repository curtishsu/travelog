import Foundation

/// The signed-in person's last trips, saved so the app opens with them. Files are encrypted by iOS
/// while the phone is locked, stay out of backups, and are deleted on sign-out.
actor TripCache {
    private static let root = URL.applicationSupportDirectory.appending(path: "TripCache", directoryHint: .isDirectory)
    private static let tripsFile = "trips.json"
    private static let companionsFile = "companions.json"
    private static let guestModeFile = "guest-mode.json"

    /// Saves for anyone else are ignored, so a request that finishes after sign-out can't write.
    private var userID: UUID?

    func activate(_ userID: UUID) {
        self.userID = userID
        let files = FileManager.default
        let others = (try? files.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        for folder in others where folder.lastPathComponent != userID.uuidString {
            try? files.removeItem(at: folder)
        }
    }

    func clear() {
        userID = nil
        try? FileManager.default.removeItem(at: Self.root)
    }

    func trips(for userID: UUID) -> Data? { read(Self.tripsFile, for: userID) }
    func saveTrips(_ data: Data, for userID: UUID) { write(data, to: Self.tripsFile, for: userID) }
    func removeTrips(for userID: UUID) { try? FileManager.default.removeItem(at: file(Self.tripsFile, userID)) }

    func companions(for userID: UUID) -> Companions? {
        read(Self.companionsFile, for: userID).flatMap { try? JSONDecoder().decode(Companions.self, from: $0) }
    }

    func saveCompanions(_ companions: Companions, for userID: UUID) {
        guard let data = try? JSONEncoder().encode(companions) else { return }
        write(data, to: Self.companionsFile, for: userID)
    }

    func guestMode(for userID: UUID) -> Bool? {
        read(Self.guestModeFile, for: userID).flatMap { try? JSONDecoder().decode(Bool.self, from: $0) }
    }

    func saveGuestMode(_ enabled: Bool, for userID: UUID) {
        guard let data = try? JSONEncoder().encode(enabled) else { return }
        write(data, to: Self.guestModeFile, for: userID)
    }

    private func file(_ name: String, _ userID: UUID) -> URL {
        Self.root.appending(path: userID.uuidString, directoryHint: .isDirectory).appending(path: name)
    }

    private func read(_ name: String, for userID: UUID) -> Data? {
        guard userID == self.userID else { return nil }
        return try? Data(contentsOf: file(name, userID))
    }

    private func write(_ data: Data, to name: String, for userID: UUID) {
        guard userID == self.userID else { return }
        let url = file(name, userID)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Excluding the folder also covers everything inside it.
            var root = Self.root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // The app still works without a saved copy. It just loads from the network next time.
        }
    }
}
