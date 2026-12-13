import SwiftUI
import WidgetKit
import DayDoCore

/// Small widget inspired by TickTick's "Capture your thoughts" shortcut.
/// Tapping anywhere opens DayDo directly into quick-add compose (`daydo://compose`).
struct QuickCaptureWidgetView: View {
    var accent: WidgetAccent

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.height < 130
            let padding: CGFloat = isCompact ? 11 : 14
            let badgeSize: CGFloat = isCompact ? 32 : 40
            let plusSize: CGFloat = isCompact ? 15 : 19
            let sparkleSize: CGFloat = isCompact ? 13 : 16
            let titleSize: CGFloat = isCompact ? 14 : 16
            let captionSize: CGFloat = isCompact ? 10.5 : 11.5

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: "plus")
                        .font(.system(size: plusSize, weight: .bold))
                        .foregroundStyle(accent.onAccent)
                        .frame(width: badgeSize, height: badgeSize)
                        .background(accent.color, in: Circle())
                        .widgetAccentable()
                    Spacer(minLength: 4)
                    Image(systemName: "sparkles")
                        .font(.system(size: sparkleSize, weight: .semibold))
                        .foregroundStyle(accent.text.opacity(0.85))
                        .widgetAccentable()
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: isCompact ? 2 : 3) {
                    Text("記下想法或計畫")
                        .font(.system(size: titleSize, weight: .bold))
                        .foregroundStyle(WidgetPalette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("快速記錄")
                        .font(.system(size: captionSize, weight: .semibold))
                        .foregroundStyle(accent.text)
                        .widgetAccentable()
                        .lineLimit(1)
                }
            }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetDeepLink.compose.url)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("快速記錄：記下想法或計畫")
    }
}
