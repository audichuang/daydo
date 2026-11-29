import Foundation

/// Resolved dark and light sRGB text colors for flat iPad task rows on `Palette.background`
/// (`#0E0F10` dark / `#F2F3F5` light), guaranteed >= 4.5:1 WCAG AA contrast on both the plain
/// canvas and the `accent.soft` (18% opacity) selected-row fill across all built-in accents.
public struct FlatTaskRowStyle: Equatable, Sendable {
    public var darkText: SRGBColor
    public var lightText: SRGBColor
    public var darkSecondary: SRGBColor
    public var lightSecondary: SRGBColor
    public var darkTertiary: SRGBColor
    public var lightTertiary: SRGBColor
    public var darkDone: SRGBColor
    public var lightDone: SRGBColor
    public var darkOverdue: SRGBColor
    public var lightOverdue: SRGBColor
    public var darkAccentText: SRGBColor
    public var lightAccentText: SRGBColor

    public init(
        darkText: SRGBColor,
        lightText: SRGBColor,
        darkSecondary: SRGBColor,
        lightSecondary: SRGBColor,
        darkTertiary: SRGBColor,
        lightTertiary: SRGBColor,
        darkDone: SRGBColor,
        lightDone: SRGBColor,
        darkOverdue: SRGBColor,
        lightOverdue: SRGBColor,
        darkAccentText: SRGBColor,
        lightAccentText: SRGBColor
    ) {
        self.darkText = darkText
        self.lightText = lightText
        self.darkSecondary = darkSecondary
        self.lightSecondary = lightSecondary
        self.darkTertiary = darkTertiary
        self.lightTertiary = lightTertiary
        self.darkDone = darkDone
        self.lightDone = lightDone
        self.darkOverdue = darkOverdue
        self.lightOverdue = lightOverdue
        self.darkAccentText = darkAccentText
        self.lightAccentText = lightAccentText
    }
}

public extension SRGBColor {
    /// Alpha-composites `self` (using `self.a`) over an opaque `background`.
    func composited(over background: SRGBColor) -> SRGBColor {
        SRGBColor(
            r: background.r * (1 - a) + r * a,
            g: background.g * (1 - a) + g * a,
            b: background.b * (1 - a) + b * a,
            a: 1
        )
    }

    /// Quantizes RGB channels to 8-bit sRGB to match UIKit/CoreGraphics rendering.
    var quantized8Bit: SRGBColor {
        SRGBColor(
            r: (r * 255).rounded() / 255,
            g: (g * 255).rounded() / 255,
            b: (b * 255).rounded() / 255,
            a: a
        )
    }
}

/// Shared contrast-checked color roles for flat iPad task rows.
public enum FlatTaskRowColors {
    public enum DateRole: Equatable, Sendable {
        case done
        case overdue
        case today
        case secondary
    }

    /// Single flat-row date-role rule shared by `TaskRow` and `AgendaRow`.
    /// Colors by `displayDay` when provided so a multi-day task shown under a future day
    /// (e.g. a 明天 section or a future agenda day) reads as `.secondary`, not `.today`.
    public static func dateRole(
        for task: TodoTask,
        isDone: Bool,
        today: LocalDay,
        displayDay: LocalDay? = nil,
        forceOverdue: Bool = false
    ) -> DateRole {
        if isDone { return .done }
        guard let schedule = task.schedule else { return .secondary }
        if forceOverdue || TaskGrouping.isOverdue(task, today: today) {
            return .overdue
        }
        if schedule.occurs(on: today) && (displayDay ?? today) == today {
            return .today
        }
        return .secondary
    }

    public static let darkCanvas = SRGBColor(hex: "#0E0F10")
    public static let lightCanvas = SRGBColor(hex: "#F2F3F5")
    public static let selectedOverlayAlpha: Double = 0.18
    public static let builtInAccentHexes = ["#FF8A1E", "#4772FA", "#2BB673", "#8B6CE8"]

    public static let darkText = SRGBColor(hex: "#F1F3F2")
    public static let lightText = SRGBColor(hex: "#111314")
    public static let darkSecondary = SRGBColor(hex: "#9BA3A0")
    public static let lightSecondary = SRGBColor(hex: "#4E5653")
    public static let darkTertiary = SRGBColor(hex: "#909895")
    public static let lightTertiary = SRGBColor(hex: "#545C59")
    public static let darkDone = SRGBColor(hex: "#8B9390")
    public static let lightDone = SRGBColor(hex: "#58605D")
    public static let darkOverdue = SRGBColor(hex: "#FF7A70")
    public static let lightOverdue = SRGBColor(hex: "#B51F26")

    /// Target slightly above 4.5:1 so 8-bit channel quantization stays >= 4.5:1.
    private static let minContrastTarget: Double = 4.6

    public static func selectedSurface(accentHex: String, isLight: Bool) -> SRGBColor {
        let base = isLight ? lightCanvas : darkCanvas
        let accent = SRGBColor(hex: accentHex)
        let overlay = SRGBColor(r: accent.r, g: accent.g, b: accent.b, a: selectedOverlayAlpha)
        return overlay.composited(over: base).quantized8Bit
    }

    public static func resolve(accentHex: String) -> FlatTaskRowStyle {
        let accent = SRGBColor(hex: accentHex)
        let darkSelected = selectedSurface(accentHex: accentHex, isLight: false)
        let lightSelected = selectedSurface(accentHex: accentHex, isLight: true)

        return FlatTaskRowStyle(
            darkText: darkText,
            lightText: lightText,
            darkSecondary: darkSecondary,
            lightSecondary: lightSecondary,
            darkTertiary: darkTertiary,
            lightTertiary: lightTertiary,
            darkDone: darkDone,
            lightDone: lightDone,
            darkOverdue: darkOverdue,
            lightOverdue: lightOverdue,
            darkAccentText: resolveDarkAccentText(accent, plain: darkCanvas, selected: darkSelected),
            lightAccentText: resolveLightAccentText(accent, plain: lightCanvas, selected: lightSelected)
        )
    }

    private static func resolveDarkAccentText(
        _ accent: SRGBColor,
        plain: SRGBColor,
        selected: SRGBColor
    ) -> SRGBColor {
        func candidate(_ whiteMix: Double) -> SRGBColor {
            SRGBColor(
                r: accent.r * (1 - whiteMix) + whiteMix,
                g: accent.g * (1 - whiteMix) + whiteMix,
                b: accent.b * (1 - whiteMix) + whiteMix
            ).quantized8Bit
        }
        let initial = candidate(0.1)
        if min(initial.contrastRatio(with: plain), initial.contrastRatio(with: selected)) >= minContrastTarget {
            return initial
        }
        var lo = 0.1
        var hi = 1.0
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            let c = candidate(mid)
            if min(c.contrastRatio(with: plain), c.contrastRatio(with: selected)) >= minContrastTarget {
                hi = mid
            } else {
                lo = mid
            }
        }
        return candidate(hi)
    }

    private static func resolveLightAccentText(
        _ accent: SRGBColor,
        plain: SRGBColor,
        selected: SRGBColor
    ) -> SRGBColor {
        func candidate(_ scale: Double) -> SRGBColor {
            SRGBColor(
                r: accent.r * scale,
                g: accent.g * scale,
                b: accent.b * scale
            ).quantized8Bit
        }
        let initial = candidate(0.7)
        if min(initial.contrastRatio(with: plain), initial.contrastRatio(with: selected)) >= minContrastTarget {
            return initial
        }
        var lo = 0.0
        var hi = 0.7
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            let c = candidate(mid)
            if min(c.contrastRatio(with: plain), c.contrastRatio(with: selected)) >= minContrastTarget {
                lo = mid
            } else {
                hi = mid
            }
        }
        return candidate(lo)
    }
}
