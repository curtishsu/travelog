import Foundation
import Supabase

/// Turns saved photo URLs into short-lived signed links. Links stay in memory and are never written to disk.
actor PhotoLinks {
    private struct Link {
        let url: URL
        let renewAt: Date
    }

    private typealias Signing = Task<[String: URL], Never>

    private static let bucket = "photos"
    private static let lifetime = 3600
    private static let batchSize = 500
    /// Links are replaced 10 minutes before they expire.
    private static let reuseInterval: TimeInterval = 50 * 60

    private let client: SupabaseClient
    private var links: [String: Link] = [:]
    /// Paths being signed now, so several requests for one photo share the same call.
    private var pending: [String: Signing] = [:]
    /// Changes on sign-out, so links from an earlier account are dropped.
    private var generation = 0

    init(client: SupabaseClient) {
        self.client = client
    }

    func clear() {
        generation += 1
        links = [:]
        pending = [:]
    }

    /// Starts signing many photos in a few requests. Returns before the links arrive, and
    /// `url(for:)` waits for them.
    func prepare(_ savedURLs: [String]) {
        var seen = Set<String>()
        let paths = savedURLs
            .compactMap { URL(string: $0).flatMap(Self.storagePath(of:)) }
            .filter { seen.insert($0).inserted && validLink(for: $0) == nil && pending[$0] == nil }
        for start in stride(from: 0, to: paths.count, by: Self.batchSize) {
            sign(Array(paths[start..<min(start + Self.batchSize, paths.count)]))
        }
    }

    func url(for savedURL: String) async throws -> URL {
        guard let original = URL(string: savedURL) else { throw URLError(.badURL) }
        // Demo photos live outside the bucket and load as they are.
        guard let path = Self.storagePath(of: original) else { return original }
        if let link = validLink(for: path) { return link }
        if let signing = pending[path], let url = await signing.value[path] { return url }
        // Nothing was in progress, or a batch couldn't sign this one.
        try Task.checkCancellation()
        if let link = validLink(for: path) { return link }
        let signing = pending[path] ?? sign([path])
        return await signing.value[path] ?? original
    }

    private func validLink(for path: String) -> URL? {
        guard let link = links[path], link.renewAt > .now else { return nil }
        return link.url
    }

    @discardableResult
    private func sign(_ paths: [String]) -> Signing {
        let renewAt = Date.now.addingTimeInterval(Self.reuseInterval)
        let generation = generation
        let signing = Signing {
            let urls = await requestLinks(for: paths)
            if generation == self.generation {
                for path in paths { pending[path] = nil }
                for (path, url) in urls { links[path] = Link(url: url, renewAt: renewAt) }
            }
            return urls
        }
        for path in paths { pending[path] = signing }
        return signing
    }

    private func requestLinks(for paths: [String]) async -> [String: URL] {
        let bucket = client.storage.from(Self.bucket)
        if paths.count == 1 {
            let url = try? await bucket.createSignedURL(path: paths[0], expiresIn: Self.lifetime)
            return url.map { [paths[0]: $0] } ?? [:]
        }
        let results = (try? await bucket.createSignedURLs(paths: paths, expiresIn: Self.lifetime)) ?? []
        var urls: [String: URL] = [:]
        for case .success(let path, let url) in results { urls[path] = url }
        return urls
    }

    /// The photo's path inside the bucket, or nil if the URL doesn't point there.
    static func storagePath(of url: URL) -> String? {
        let path = url.path(percentEncoded: false)
        for prefix in ["/storage/v1/object/public/photos/", "/storage/v1/object/sign/photos/"]
        where path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count)).nilIfBlank
        }
        return nil
    }
}
