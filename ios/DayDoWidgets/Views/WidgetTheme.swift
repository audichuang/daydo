import SwiftUI
import UIKit
import WidgetKit
import DayDoCore

enum WidgetPalette {
    private static func dynamic(dark: String, light: String) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ? uiColor(light) : uiColor(dark)
        })
    }

    private static func uiColor(_ hex: String) -> UIColor {
        let (r, g, b, a) = parseRGBA(hex)
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }

    static let background = dynamic(dark: "#1A1B1D", light: "#FFFFFF")
    static let cellBackground = dynamic(dark: "#222427", light: "#F5F6F7")
    static let border = dynamic(dark: "#26282A", light: "#E3E5E7")
    static let divider = dynamic(dark: "#26282A", light: "#E7E9EB")
    static let dividerSoft = dynamic(dark: "#2A2C2E", light: "#E7E9EB")
    static let text = dynamic(dark: "#F1F3F2", light: "#111314")
    static let textSecondary = dynamic(dark: "#9BA3A0", light: "#5F6764")
    static let textTertiary = dynamic(dark: "#8A928F", light: "#646C69")
    static let textMuted = dynamic(dark: "#737B78", light: "#68706D")
    static let textSection = dynamic(dark: "#C9CFCC", light: "#3A403E")
    static let textDay = dynamic(dark: "#E6E9E8", light: "#1D201F")
    static let doneBackground = dynamic(dark: "#26282A", light: "#ECEDEF")
    static let doneText = dynamic(dark: "#7A827F", light: "#7C8481")
    static let overdue = dynamic(dark: "#FF7A70", light: "#D9383E")

    static func priority(_ p: Priority) -> Color {
        switch p {
        case .high: return dynamic(dark: "#F2555A", light: "#E03E43")
        case .medium: return dynamic(dark: "#F7B500", light: "#C98F00")
        case .low: return dynamic(dark: "#4E8BF7", light: "#3270DF")
        case .none: return dynamic(dark: "#7C8582", light: "#8A928F")
        }
    }

    static func listColor(_ hex: String?) -> Color {
        color(hex ?? "#5B6461")
    }

    /// Legible colored header text for a list card in light and dark widget themes.
    static func listHeaderText(_ hex: String?) -> Color {
        guard let hex, !hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return textSection
        }
        return tintedListText(hex, darkAmount: 0.15, lightAmount: 0.35)
    }

    private static func dynamic(dark: SRGBColor, light: SRGBColor) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
        })
    }

    /// Opaque event-bar fill computed from an arbitrary list hex via `EventBarColors`.
    static func eventBarFill(_ hex: String?, completed: Bool = false) -> Color {
        let style = EventBarColors.resolve(
            hex,
            completed: completed,
            completedDarkFillHex: EventBarColors.widgetCompletedDarkFillHex
        )
        return dynamic(dark: style.darkFill, light: style.lightFill)
    }

    static func eventBarText(_ hex: String?, completed: Bool = false) -> Color {
        let style = EventBarColors.resolve(
            hex,
            completed: completed,
            completedDarkFillHex: EventBarColors.widgetCompletedDarkFillHex
        )
        return dynamic(dark: style.darkText, light: style.lightText)
    }

    static func eventBarSecondaryText(_ hex: String?, completed: Bool = false) -> Color {
        let style = EventBarColors.resolve(
            hex,
            completed: completed,
            completedDarkFillHex: EventBarColors.widgetCompletedDarkFillHex
        )
        return dynamic(dark: style.darkSecondaryText, light: style.lightSecondaryText)
    }

    static func eventBarStripe(_ hex: String?, completed: Bool = false) -> Color {
        let stripe = EventBarColors.resolve(
            hex,
            completed: completed,
            completedDarkFillHex: EventBarColors.widgetCompletedDarkFillHex
        ).stripe
        return Color(uiColor: UIColor(red: stripe.r, green: stripe.g, blue: stripe.b, alpha: stripe.a))
    }

    static func tintedListText(_ hex: String?, darkAmount: Double = 0.45, lightAmount: Double = 0.45) -> Color {
        let (r, g, b) = parseRGB(hex ?? "#5B6461")
        let pd = max(0, min(1, darkAmount))
        let pl = max(0, min(1, lightAmount))
        return Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .light {
                return UIColor(red: r * (1 - pl), green: g * (1 - pl), blue: b * (1 - pl), alpha: 1)
            }
            return UIColor(red: r * (1 - pd) + pd, green: g * (1 - pd) + pd, blue: b * (1 - pd) + pd, alpha: 1)
        })
    }

    static func color(_ hex: String) -> Color {
        let (r, g, b, a) = parseRGBA(hex)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    static func parseRGB(_ hex: String) -> (Double, Double, Double) {
        let (r, g, b, _) = parseRGBA(hex)
        return (r, g, b)
    }

    private static func parseRGBA(_ hex: String) -> (Double, Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let a = s.count == 8 ? Double(v & 0xFF) / 255 : 1
        if s.count == 8 { v >>= 8 }
        return (
            Double((v >> 16) & 0xFF) / 255,
            Double((v >> 8) & 0xFF) / 255,
            Double(v & 0xFF) / 255,
            a
        )
    }
}

struct WidgetAccent: Equatable, Sendable {
    static let defaultHex = "#FF8A1E"
    static let defaultsKey = "accent"

    var hex: String

    init(hex: String = WidgetAccent.defaultHex) {
        self.hex = hex
    }

    static func fromSharedDefaults() -> WidgetAccent {
        let hex = WidgetStorage.sharedDefaults()?.string(forKey: defaultsKey)
        if let hex, !hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return WidgetAccent(hex: hex)
        }
        return WidgetAccent(hex: defaultHex)
    }

    var color: Color { WidgetPalette.color(hex) }

    var text: Color { WidgetPalette.tintedListText(hex, darkAmount: 0.1, lightAmount: 0.3) }

    /// Text on the solid accent fill (today pill); the fill is the same in light and dark.
    var onAccent: Color { WidgetPalette.color(AccentColors.onAccentHex(hex)) }
}

enum WidgetAppearance {
    static func fromSharedDefaults() -> AppAppearance {
        AppAppearance.from(defaults: WidgetStorage.sharedDefaults())
    }
}

private struct WidgetAppearanceModifier: ViewModifier {
    var appearance: AppAppearance

    @ViewBuilder
    func body(content: Content) -> some View {
        switch appearance {
        case .dark:
            content.environment(\.colorScheme, .dark)
        case .light:
            content.environment(\.colorScheme, .light)
        case .system:
            content
        }
    }
}

struct WidgetPriorityBox: View {
    var priority: Priority
    var size: CGFloat
    var cornerRadius: CGFloat
    var lineWidth: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(WidgetPalette.priority(priority), lineWidth: lineWidth)
            .frame(width: size, height: size)
    }
}

/// Interactive checkbox button that completes or uncompletes a task directly
/// from the widget without opening the app. Read-only (`isViewer`) tasks
/// render a static dimmed box instead of an interactive button.
struct WidgetTaskCheckboxButton: View {
    var task: TodoTask
    var isViewer: Bool
    var accent: WidgetAccent
    var size: CGFloat
    var cornerRadius: CGFloat
    var lineWidth: CGFloat
    var hitWidth: CGFloat
    var hitHeight: CGFloat

    var body: some View {
        if isViewer {
            box
                .opacity(0.45)
                .frame(width: hitWidth, height: hitHeight, alignment: .leading)
        } else {
            Button(intent: ToggleTaskCompletionIntent(task: task)) {
                box
                    .frame(width: hitWidth, height: hitHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "取消完成任務" : "完成任務")
        }
    }

    @ViewBuilder
    private var box: some View {
        if task.isCompleted {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(accent.color)
                .widgetAccentable()
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.55, weight: .heavy))
                        .foregroundStyle(accent.onAccent)
                }
                .frame(width: size, height: size)
        } else {
            WidgetPriorityBox(
                priority: task.priority,
                size: size,
                cornerRadius: cornerRadius,
                lineWidth: lineWidth
            )
        }
    }
}

/// Header "+" link that opens DayDo directly into quick-add compose, on list `projectId` when given.
struct WidgetComposeLink: View {
    var accent: WidgetAccent
    var size: CGFloat = 22
    var projectId: String?

    var body: some View {
        Link(destination: (projectId.map(WidgetDeepLink.composeInList) ?? .compose).url) {
            Image(systemName: "plus")
                .font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(accent.text)
                .frame(width: size, height: size)
                .background(accent.color.opacity(0.16), in: Circle())
                .widgetAccentable()
                .contentShape(Circle())
        }
        .accessibilityLabel("新增任務")
    }
}

struct WidgetUnavailableView: View {
    var title: String
    var message: String
    var accent: WidgetAccent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(accent.text)
                .widgetAccentable()
            Spacer(minLength: 0)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(WidgetPalette.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Named typography tokens for iOS Lock Screen accessory widgets.
enum WidgetAccessoryTypography {
    static let circularCount: Font = .system(size: 22, weight: .bold, design: .rounded)
    static let circularCaption: Font = .system(size: 10, weight: .semibold)
    static let rectangularIcon: Font = .caption2.weight(.semibold)
    static let rectangularHeadline: Font = .caption.weight(.bold)
    static let rectangularBody: Font = .subheadline.weight(.semibold)
    static let rectangularMeta: Font = .caption2
}

/// Subtle accent-tinted surface used by the Quick Capture widget container background.
struct QuickCaptureBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var accent: WidgetAccent

    var body: some View {
        let topOpacity = colorScheme == .dark ? 0.24 : 0.14
        let bottomOpacity = colorScheme == .dark ? 0.05 : 0.03
        ZStack {
            WidgetPalette.background
            LinearGradient(
                colors: [
                    accent.color.opacity(topOpacity),
                    accent.color.opacity(bottomOpacity),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

/// Accented (tinted) home screen mode drops hue, so list colors become opacity steps.
/// Tokens: widgetAccentedSteps (stripe/bar opacity), widgetAccentedChipScale (chip fill = step * scale).
extension WidgetPalette {
    static let widgetAccentedSteps: [Double] = [0.45, 0.7, 1.0]
    static let widgetAccentedChipScale = 0.3

    /// Stable step per list color; same hex always maps to the same opacity.
    static func accentedStep(_ hex: String?) -> Double {
        let sum = (hex ?? "").uppercased().unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return widgetAccentedSteps[sum % widgetAccentedSteps.count]
    }
}

enum WidgetBarRole { case stripe, chip, listBar }

private struct WidgetBarFill<S: Shape>: View {
    @Environment(\.widgetRenderingMode) private var mode
    var shape: S
    var role: WidgetBarRole
    var hex: String?
    var completed: Bool

    var body: some View {
        if mode == .accented {
            let step = WidgetPalette.accentedStep(hex) * (completed ? 0.5 : 1)
            shape.fill(Color.white.opacity(role == .chip ? step * WidgetPalette.widgetAccentedChipScale : step))
                .widgetAccentable(role != .chip)
        } else {
            switch role {
            case .stripe: shape.fill(WidgetPalette.eventBarStripe(hex, completed: completed))
            case .chip: shape.fill(WidgetPalette.eventBarFill(hex, completed: completed))
            case .listBar: shape.fill(WidgetPalette.listColor(hex))
            }
        }
    }
}

extension Shape {
    func widgetBarFill(_ role: WidgetBarRole, _ hex: String?, completed: Bool = false) -> some View {
        WidgetBarFill(shape: self, role: role, hex: hex, completed: completed)
    }
}

extension WidgetFamily {
    var isAccessory: Bool {
#if os(iOS) && !targetEnvironment(macCatalyst)
        switch self {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            return true
        default:
            return false
        }
#else
        return false
#endif
    }
}

extension View {
    func widgetAppearance(_ appearance: AppAppearance) -> some View {
        modifier(WidgetAppearanceModifier(appearance: appearance))
    }

    @ViewBuilder
    func widgetPadding(for family: WidgetFamily) -> some View {
        if family.isAccessory {
            self
        } else {
            let insets: EdgeInsets = switch family {
            case .systemSmall:
                EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
            case .systemMedium:
                EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
            case .systemLarge:
                EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14)
            default:
                EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
            }
            self.padding(insets)
        }
    }
}
