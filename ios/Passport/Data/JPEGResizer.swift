import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes photos small enough to upload. The new file has no location or camera details.
enum JPEGResizer {
    static let maxPixels = 2560
    /// The server's host rejects requests over 4.5 MB.
    static let maxBytes = 3_900_000

    static func resize(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw APIError(message: "This photo's format isn't supported.") }
        for pixels in [maxPixels, 2048, 1600, 1200] {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ] as CFDictionary) else { throw APIError(message: "This photo couldn't be read.") }
            for quality in [0.85, 0.7, 0.55] {
                if let jpeg = encode(image, quality: quality), jpeg.count <= maxBytes { return jpeg }
            }
        }
        throw APIError(message: "This photo is too large to upload.")
    }

    private static func encode(_ image: CGImage, quality: Double) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
