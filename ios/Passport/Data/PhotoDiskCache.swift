import CryptoKit
import Foundation

/// Downloaded photo files, capped in size. iOS encrypts them while the phone is locked and may
/// delete them when space is low. They are deleted on sign-out.
actor PhotoDiskCache {
    private static let root = URL.cachesDirectory.appending(path: "Photos", directoryHint: .isDirectory)
    private static let maxBytes = 250_000_000
    private static let trimmedBytes = 200_000_000
    private static let writesBetweenTrims = 50

    /// Saves for anyone else are ignored, so a download that finishes after sign-out can't write.
    private var userID: UUID?
    private var writes = 0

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

    func data(for key: String, userID: UUID) -> Data? {
        guard userID == self.userID else { return nil }
        let url = file(key, userID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        // The date marks when a photo was last used, so trimming removes the oldest.
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path(percentEncoded: false))
        return data
    }

    func save(_ data: Data, for key: String, userID: UUID) {
        guard userID == self.userID else { return }
        let url = file(key, userID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        writes += 1
        if writes % Self.writesBetweenTrims == 1 { trim(userID) }
    }

    func remove(_ key: String, userID: UUID) {
        try? FileManager.default.removeItem(at: file(key, userID))
    }

    private func folder(_ userID: UUID) -> URL {
        Self.root.appending(path: userID.uuidString, directoryHint: .isDirectory)
    }

    /// Hashed, because storage paths contain slashes and shouldn't be readable as file names.
    private func file(_ key: String, _ userID: UUID) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder(userID).appending(path: name)
    }

    private func trim(_ userID: UUID) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder(userID), includingPropertiesForKeys: Array(keys))) ?? []
        var files = urls.compactMap { url -> (url: URL, size: Int, date: Date)? in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.size }
        guard total > Self.maxBytes else { return }
        files.sort { $0.date < $1.date }
        for file in files where total > Self.trimmedBytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}
