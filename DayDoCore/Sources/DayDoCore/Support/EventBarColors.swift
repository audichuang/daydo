import Foundation

/// Pure sRGB color value with channels in `0...1`.
public struct SRGBColor: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let a = s.count == 8 ? Double(v & 0xFF) / 255 : 1
        if s.count == 8 { v >>= 8 }
        self.init(
            r: Double((v >> 16) & 0xFF) / 255,
            g: Double((v >> 8) & 0xFF) / 255,
            b: Double(v & 0xFF) / 255,
            a: a
        )
    }

    /// WCAG 2.1 relative luminance (sRGB).
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG 2.1 contrast ratio between two opaque colors.
    public func contrastRatio(with other: SRGBColor) -> Double {
        let la = relativeLuminance
        let lb = other.relativeLuminance
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// Resolved dark and light sRGB colors for a calendar or widget event bar.
public struct EventBarStyle: Equatable, Sendable {
    public var darkFill: SRGBColor
    public var lightFill: SRGBColor
    public var darkText: SRGBColor
    public var lightText: SRGBColor
    public var darkSecondaryText: SRGBColor
    public var lightSecondaryText: SRGBColor
    public var stripe: SRGBColor

    public init(
        darkFill: SRGBColor,
        lightFill: SRGBColor,
        darkText: SRGBColor,
        lightText: SRGBColor,
        darkSecondaryText: SRGBColor,
        lightSecondaryText: SRGBColor,
        stripe: SRGBColor
    ) {
        self.darkFill = darkFill
        self.lightFill = lightFill
        self.darkText = darkText
        self.lightText = lightText
        self.darkSecondaryText = darkSecondaryText
        self.lightSecondaryText = lightSecondaryText
        self.stripe = stripe
    }
}

/// Shared event-bar color math used by both the app (`Palette`) and widgets (`WidgetPalette`).
///
/// Active fills are opaque tints mixed over a dark or light base and luminance-clamped so:
/// - primary title text (`#F1F3F2` dark / `#111314` light) stays >= 7:1 WCAG AAA, and
/// - secondary/time text (`#C9CFCC` dark / `#4E5653` light) stays >= 4.5:1 WCAG AA
/// across every built-in list color and arbitrary/extreme RGB inputs.
public enum EventBarColors {
    public static let defaultListHex = "#5B6461"
    /// Completed fill over the app's `#0E0F10` dark canvas (+10 RGB steps).
    public static let appCompletedDarkFillHex = "#18191B"
    /// Completed fill over the widget's `#1A1B1D` dark canvas (+10 RGB steps).
    public static let widgetCompletedDarkFillHex = "#242628"
    public static let completedLightFillHex = "#ECEDEF"

    private static let darkBase = SRGBColor(hex: "#0E0F10")
    private static let lightBase = SRGBColor(r: 1, g: 1, b: 1)

    private static let activeDarkText = SRGBColor(hex: "#F1F3F2")
    private static let activeLightText = SRGBColor(hex: "#111314")
    private static let activeDarkSecondaryText = SRGBColor(hex: "#C9CFCC")
    private static let activeLightSecondaryText = SRGBColor(hex: "#4E5653")

    private static let completedDarkText = SRGBColor(hex: "#9BA3A0")
    private static let completedLightText = SRGBColor(hex: "#5F6764")

    public static func resolve(
        _ hex: String?,
        completed: Bool = false,
        completedDarkFillHex: String
    ) -> EventBarStyle {
        let trimmed = hex?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedHex = (trimmed?.isEmpty == false ? trimmed : nil) ?? defaultListHex
        let tint = SRGBColor(hex: resolvedHex)
        let stripe = SRGBColor(r: tint.r, g: tint.g, b: tint.b, a: completed ? 0.38 : 1)

        if completed {
            return EventBarStyle(
                darkFill: SRGBColor(hex: completedDarkFillHex),
                lightFill: SRGBColor(hex: completedLightFillHex),
                darkText: completedDarkText,
                lightText: completedLightText,
                darkSecondaryText: completedDarkText,
                lightSecondaryText: completedLightText,
                stripe: stripe
            )
        }

        let darkFill = mixedForContrast(
            base: darkBase,
            tint: tint,
            weight: 0.34,
            maxLuminance: 0.078
        )
        let lightFill = mixedForContrast(
            base: lightBase,
            tint: tint,
            weight: 0.18,
            minLuminance: 0.72
        )
        return EventBarStyle(
            darkFill: darkFill,
            lightFill: lightFill,
            darkText: activeDarkText,
            lightText: activeLightText,
            darkSecondaryText: activeDarkSecondaryText,
            lightSecondaryText: activeLightSecondaryText,
            stripe: stripe
        )
    }

    private static func mix(_ base: SRGBColor, _ tint: SRGBColor, weight: Double) -> SRGBColor {
        SRGBColor(
            r: base.r * (1 - weight) + tint.r * weight,
            g: base.g * (1 - weight) + tint.g * weight,
            b: base.b * (1 - weight) + tint.b * weight,
            a: 1
        )
    }

    private static func mixedForContrast(
        base: SRGBColor,
        tint: SRGBColor,
        weight: Double,
        maxLuminance: Double? = nil,
        minLuminance: Double? = nil
    ) -> SRGBColor {
        let initial = mix(base, tint, weight: weight)
        if let maxL = maxLuminance, initial.relativeLuminance > maxL {
            var lo = 0.0
            var hi = weight
            for _ in 0..<16 {
                let mid = (lo + hi) / 2
                if mix(base, tint, weight: mid).relativeLuminance <= maxL {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            return mix(base, tint, weight: lo)
        }
        if let minL = minLuminance, initial.relativeLuminance < minL {
            var lo = 0.0
            var hi = weight
            for _ in 0..<16 {
                let mid = (lo + hi) / 2
                if mix(base, tint, weight: mid).relativeLuminance >= minL {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            return mix(base, tint, weight: lo)
        }
        return initial
    }
}

/// Foreground for text drawn on a solid accent fill (widget today pill).
public enum AccentColors {
    private static let lightOnAccent = SRGBColor(r: 1, g: 1, b: 1)
    private static let darkOnAccentHex = "#1A1206"
    private static let darkOnAccent = SRGBColor(hex: darkOnAccentHex)

    /// White or the warm near-black, whichever contrasts more with `accentHex`; pure black when
    /// neither reaches 4.5:1 (mid-luminance accents such as the built-in blue `#4772FA`).
    public static func onAccentHex(_ accentHex: String) -> String {
        let fill = SRGBColor(hex: accentHex)
        let white = fill.contrastRatio(with: lightOnAccent)
        let dark = fill.contrastRatio(with: darkOnAccent)
        if max(white, dark) >= 4.5 {
            return white >= dark ? "#FFFFFF" : darkOnAccentHex
        }
        return "#000000"
    }
}
