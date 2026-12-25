import CryptoKit
import Foundation
import UIKit
import DayDoCore

/// Off-render-path image decoder, square-crop JPEG encoder, and in-memory cache for
/// subscription service icons so scrolling and page-curl frames never decode base64 on the UI thread.
final class SubscriptionIconCache: @unchecked Sendable {
    static let shared = SubscriptionIconCache()

    static let targetPixelSize = 180
    private static let qualitySteps: [CGFloat] = [0.82, 0.72, 0.60, 0.48, 0.36, 0.25, 0.15]

    private let memory = NSCache<NSString, UIImage>()

    private init() {
        memory.countLimit = 256
    }

    private func cacheKey(for base64: String) -> NSString {
        let digest = SHA256.hash(data: Data(base64.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() as NSString
    }

    func cachedImage(for base64: String) -> UIImage? {
        memory.object(forKey: cacheKey(for: base64))
    }

    /// Decodes `base64` off the main actor and stores the decoded `UIImage` in memory.
    func decodeImage(base64: String) async -> UIImage? {
        let key = cacheKey(for: base64)
        if let cached = memory.object(forKey: key) {
            return cached
        }
        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            guard let data = Data(base64Encoded: base64),
                  let image = UIImage(data: data) else {
                return nil
            }
            return image.preparingForDisplay() ?? image
        }.value
        if let decoded {
            memory.setObject(decoded, forKey: key)
        }
        return decoded
    }

    /// Pre-warms cached images for a batch of subscription tasks off the main actor.
    func prewarm(tasks: [TodoTask]) async {
        let payloads: [String] = tasks.compactMap { task in
            guard case let .image(b64) = task.subscription?.icon else { return nil }
            return cachedImage(for: b64) == nil ? b64 : nil
        }
        guard !payloads.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for b64 in Set(payloads) {
                group.addTask {
                    _ = await self.decodeImage(base64: b64)
                }
            }
        }
    }

    /// Center-crops `image` to a square, scales to `targetSize` px (180px by default), and encodes
    /// a base64 JPEG guaranteed to fit within `maxBase64Length` (40,000 chars).
    static func encodeSquareJPEG(
        from image: UIImage,
        targetSize: Int = targetPixelSize,
        maxBase64Length: Int = Subscription.maxImageBase64Length
    ) -> String? {
        let normalized = normalizeOrientation(image)
        guard let cgImage = normalized.cgImage else { return nil }
        let side = min(cgImage.width, cgImage.height)
        guard side > 0 else { return nil }
        let cropRect = CGRect(
            x: (cgImage.width - side) / 2,
            y: (cgImage.height - side) / 2,
            width: side,
            height: side
        )
        guard let croppedCG = cgImage.cropping(to: cropRect) else { return nil }
        let cropped = UIImage(cgImage: croppedCG, scale: 1, orientation: .up)

        let sizes = [targetSize, min(targetSize, 144), min(targetSize, 112), 88]
        for px in sizes where px > 0 {
            let rendered = renderOpaqueSquare(cropped, pixels: px)
            for quality in qualitySteps {
                guard let data = rendered.jpegData(compressionQuality: quality) else { continue }
                let b64 = data.base64EncodedString()
                if b64.count <= maxBase64Length, Subscription.isValidBase64Image(b64) {
                    if let decoded = UIImage(data: data) {
                        shared.memory.setObject(decoded, forKey: shared.cacheKey(for: b64))
                    }
                    return b64
                }
            }
        }
        return nil
    }

    static func encodeSquareJPEG(
        from data: Data,
        targetSize: Int = targetPixelSize,
        maxBase64Length: Int = Subscription.maxImageBase64Length
    ) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        return encodeSquareJPEG(from: image, targetSize: targetSize, maxBase64Length: maxBase64Length)
    }

    /// Generates a clean 180px square SF Symbol icon encoded as base64 JPEG
    /// for debug fixtures and stub App Store results (never uses third-party assets).
    static func makeSymbolIconBase64(
        symbol: String,
        backgroundRGB: (CGFloat, CGFloat, CGFloat),
        foregroundWhite: Bool = true
    ) -> String? {
        let size = CGSize(width: targetPixelSize, height: targetPixelSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let topColor = UIColor(
                red: min(1, backgroundRGB.0 * 1.12),
                green: min(1, backgroundRGB.1 * 1.12),
                blue: min(1, backgroundRGB.2 * 1.12),
                alpha: 1
            )
            let bottomColor = UIColor(
                red: backgroundRGB.0 * 0.84,
                green: backgroundRGB.1 * 0.84,
                blue: backgroundRGB.2 * 0.84,
                alpha: 1
            )
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.cgContext.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            } else {
                topColor.setFill()
                ctx.fill(rect)
            }
            let cfg = UIImage.SymbolConfiguration(pointSize: CGFloat(targetPixelSize) * 0.44, weight: .semibold)
            let inkColor = UIColor(white: foregroundWhite ? 1 : 0, alpha: 1)
            if let glyph = UIImage(systemName: symbol, withConfiguration: cfg)?
                .withTintColor(inkColor, renderingMode: .alwaysOriginal) {
                let gSize = glyph.size
                let origin = CGPoint(
                    x: (size.width - gSize.width) * 0.5,
                    y: (size.height - gSize.height) * 0.5
                )
                glyph.draw(in: CGRect(origin: origin, size: gSize))
            }
        }
        return encodeSquareJPEG(from: image)
    }

    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func renderOpaqueSquare(_ image: UIImage, pixels: Int) -> UIImage {
        let size = CGSize(width: pixels, height: pixels)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            UIColor(white: 1, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
