import ImageIO
import UIKit

/// How large a photo appears on screen, in pixels.
struct PhotoTarget: Hashable, Sendable {
    let width: Int
    let height: Int
    /// True when the photo covers the whole area, false when it fits inside.
    let fills: Bool

    /// Rounded up, so views of nearly the same size share one decoded image.
    init(size: CGSize, scale: CGFloat, fills: Bool) {
        func round(_ points: CGFloat) -> Int { Int((points * scale / 64).rounded(.up)) * 64 }
        width = round(size.width)
        height = round(size.height)
        self.fills = fills
    }
}

/// Loads photos at the size they're shown. Checks memory, then disk, then the network.
actor PhotoLoader {
    private struct Job {
        let id = UUID()
        let task: Task<UIImage?, Never>
        var waiters = 0
    }

    private let links: PhotoLinks
    private let disk = PhotoDiskCache()
    private let memory = PhotoMemory()
    private let session: URLSession
    private var userID: UUID?
    private var jobs: [String: Job] = [:]

    init(links: PhotoLinks) {
        self.links = links
        // Signed links change, so URLSession's own cache would never match. PhotoDiskCache is used instead.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func activate(_ userID: UUID) async {
        self.userID = userID
        await disk.activate(userID)
    }

    func clear() async {
        userID = nil
        for job in jobs.values { job.task.cancel() }
        jobs = [:]
        memory.removeAll()
        await links.clear()
        await disk.clear()
    }

    func prepare(_ savedURLs: [String]) async {
        await links.prepare(savedURLs)
    }

    /// The decoded photo if it's already in memory.
    nonisolated func cachedImage(for savedURL: String, target: PhotoTarget) -> UIImage? {
        memory[Self.memoryKey(savedURL, target)]
    }

    /// Requests for the same photo and size share one download. It stops when nobody is waiting anymore.
    func image(for savedURL: String, target: PhotoTarget) async -> UIImage? {
        guard let userID else { return nil }
        let key = Self.memoryKey(savedURL, target)
        if let image = memory[key] { return image }

        var job = jobs[key] ?? Job(task: Task { await load(savedURL, target: target, userID: userID) })
        job.waiters += 1
        jobs[key] = job
        let id = job.id
        let image = await withTaskCancellationHandler {
            await job.task.value
        } onCancel: {
            Task { await self.leave(key, id) }
        }
        if jobs[key]?.id == id { jobs[key] = nil }
        if let image, userID == self.userID { memory[key] = image }
        return image
    }

    private func leave(_ key: String, _ id: UUID) {
        guard var job = jobs[key], job.id == id else { return }
        job.waiters -= 1
        if job.waiters > 0 {
            jobs[key] = job
        } else {
            job.task.cancel()
            jobs[key] = nil
        }
    }

    private func load(_ savedURL: String, target: PhotoTarget, userID: UUID) async -> UIImage? {
        let key = Self.storageKey(savedURL)
        if let data = await disk.data(for: key, userID: userID) {
            if let image = await Self.decode(data, target: target) { return image }
            await disk.remove(key, userID: userID)
        }
        do {
            try Task.checkCancellation()
            let url = try await links.url(for: savedURL)
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = await Self.decode(data, target: target)
            else { return nil }
            await disk.save(data, for: key, userID: userID)
            return image
        } catch {
            return nil
        }
    }

    /// The path in the bucket, which stays the same when the signed link changes.
    private static func storageKey(_ savedURL: String) -> String {
        URL(string: savedURL).flatMap(PhotoLinks.storagePath(of:)) ?? savedURL
    }

    private static func memoryKey(_ savedURL: String, _ target: PhotoTarget) -> String {
        "\(storageKey(savedURL))|\(target.width)x\(target.height)|\(target.fills)"
    }

    /// Decodes straight to the size needed, without unpacking the full photo first.
    /// This isn't tied to the actor, so photos decode in parallel and off the main thread.
    private nonisolated static func decode(_ data: Data, target: PhotoTarget) async -> UIImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? Double,
              var height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0
        else { return nil }
        // Orientations 5 to 8 are stored on their side.
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        let ratios = [Double(target.width) / width, Double(target.height) / height]
        let scale = min(1, (target.fills ? ratios.max() : ratios.min()) ?? 1)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, (max(width, height) * scale).rounded(.up)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// Decoded photos. NSCache is safe to use from any thread and empties itself when memory is low.
private final class PhotoMemory: @unchecked Sendable {
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.totalCostLimit = 120_000_000
    }

    subscript(key: String) -> UIImage? {
        get { cache.object(forKey: key as NSString) }
        set {
            guard let newValue else { return cache.removeObject(forKey: key as NSString) }
            let cost = newValue.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            cache.setObject(newValue, forKey: key as NSString, cost: cost)
        }
    }

    func removeAll() { cache.removeAllObjects() }
}
