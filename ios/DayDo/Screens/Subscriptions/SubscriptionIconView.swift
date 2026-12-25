import SwiftUI
import UIKit
import DayDoCore

/// Displays a subscription's service icon (cached base64 JPEG, emoji, or stable-color first letter)
/// inside a continuous squircle. Decodes base64 images off the render path via `SubscriptionIconCache`.
struct SubscriptionIconView: View {
    var icon: SubscriptionIcon?
    var title: String
    var size: CGFloat
    var shadow: Bool = false

    @State private var decodedPayload: String?
    @State private var decodedImage: UIImage?

    private static let emojiSizeRatio: CGFloat = 0.54
    private static let initialSizeRatio: CGFloat = 0.44
    private static let minGlyphSize: CGFloat = 9

    private var cornerRadius: CGFloat {
        (size * SubscriptionMetrics.iconCornerRatio).rounded()
    }

    private var base64Payload: String? {
        if case let .image(b64) = icon { return b64 }
        return nil
    }

    private var resolvedImage: UIImage? {
        guard let b64 = base64Payload else { return nil }
        if decodedPayload == b64, let decodedImage {
            return decodedImage
        }
        return SubscriptionIconCache.shared.cachedImage(for: b64)
    }

    private var fallbackInitial: String {
        let initial = Member.makeInitial(from: title)
        return initial.isEmpty ? "?" : initial
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let image = resolvedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else if case let .emoji(emoji) = icon {
                ZStack {
                    shape.fill(Palette.raised)
                    Text(emoji)
                        .font(.system(size: max(Self.minGlyphSize, (size * Self.emojiSizeRatio).rounded())))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
                .overlay(shape.strokeBorder(Palette.separatorSoft, lineWidth: 0.75))
            } else {
                ZStack {
                    shape.fill(Palette.subscriptionFallbackColor(for: title))
                    Text(fallbackInitial)
                        .font(.system(size: max(Self.minGlyphSize, (size * Self.initialSizeRatio).rounded()), weight: .bold))
                        .foregroundStyle(Palette.subscriptionFallbackText(for: title))
                        .lineLimit(1)
                }
                .frame(width: size, height: size)
            }
        }
        .shadow(
            color: shadow ? Palette.subscriptionBadgeShadow : .clear,
            radius: shadow ? 3 : 0,
            y: shadow ? 1.5 : 0
        )
        .task(id: base64Payload) {
            guard let b64 = base64Payload else {
                decodedPayload = nil
                decodedImage = nil
                return
            }
            if let cached = SubscriptionIconCache.shared.cachedImage(for: b64) {
                decodedPayload = b64
                decodedImage = cached
                return
            }
            let image = await SubscriptionIconCache.shared.decodeImage(base64: b64)
            guard !Task.isCancelled else { return }
            decodedPayload = b64
            decodedImage = image
        }
    }
}
