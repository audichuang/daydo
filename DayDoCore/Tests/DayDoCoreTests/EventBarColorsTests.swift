import DayDoCore
import Testing

@Suite struct EventBarColorsTests {
    private static let builtInListColors = [
        "#5B6461", "#F2555A", "#E98A5B", "#E8C14E",
        "#4FC3A1", "#4AA8E8", "#4E8BF7", "#C77DDB",
        // Built-in accents: the Next widget tints its primary block from the accent.
        "#FF8A1E", "#4772FA", "#2BB673", "#8B6CE8",
    ]
    private static let extremeRGBs: [String?] = [
        nil, "", "   ",
        "#000000", "#FFFFFF", "#FF0000", "#00FF00", "#0000FF",
        "#FFFF00", "#00FFFF", "#FF00FF",
    ]

    /// Quantizes to 8-bit sRGB channels to match what UIKit/CoreGraphics renders.
    private func quantized(_ c: SRGBColor) -> SRGBColor {
        SRGBColor(
            r: (c.r * 255).rounded() / 255,
            g: (c.g * 255).rounded() / 255,
            b: (c.b * 255).rounded() / 255,
            a: c.a
        )
    }

    @Test func activeEventBarsMeetContrastForTitleAndSecondaryAcrossAllColorsAndExtremes() {
        let probes: [String?] = Self.builtInListColors.map(Optional.some) + Self.extremeRGBs
        for completedDarkHex in [EventBarColors.appCompletedDarkFillHex, EventBarColors.widgetCompletedDarkFillHex] {
            for hex in probes {
                let style = EventBarColors.resolve(hex, completed: false, completedDarkFillHex: completedDarkHex)
                let label = hex ?? "nil"

                #expect(style.darkFill.a == 1, "Dark fill must be opaque for \(label)")
                #expect(style.lightFill.a == 1, "Light fill must be opaque for \(label)")
                #expect(style.stripe.a == 1, "Active stripe must be opaque for \(label)")

                let darkFill = quantized(style.darkFill)
                let lightFill = quantized(style.lightFill)

                #expect(
                    darkFill.contrastRatio(with: style.darkText) >= 7.0,
                    "Dark title contrast < 7:1 for \(label)"
                )
                #expect(
                    lightFill.contrastRatio(with: style.lightText) >= 7.0,
                    "Light title contrast < 7:1 for \(label)"
                )
                #expect(
                    darkFill.contrastRatio(with: style.darkSecondaryText) >= 4.5,
                    "Dark secondary contrast < 4.5:1 for \(label)"
                )
                #expect(
                    lightFill.contrastRatio(with: style.lightSecondaryText) >= 4.5,
                    "Light secondary contrast < 4.5:1 for \(label)"
                )
            }
        }
    }

    @Test func completedEventBarsRespectExplicitDarkFillAndMeetAAContrast() {
        let appStyle = EventBarColors.resolve(
            "#E8C14E",
            completed: true,
            completedDarkFillHex: EventBarColors.appCompletedDarkFillHex
        )
        let widgetStyle = EventBarColors.resolve(
            "#E8C14E",
            completed: true,
            completedDarkFillHex: EventBarColors.widgetCompletedDarkFillHex
        )

        #expect(appStyle.darkFill == SRGBColor(hex: "#18191B"))
        #expect(widgetStyle.darkFill == SRGBColor(hex: "#242628"))
        #expect(appStyle.lightFill == SRGBColor(hex: "#ECEDEF"))
        #expect(widgetStyle.lightFill == SRGBColor(hex: "#ECEDEF"))
        #expect(appStyle.stripe.a < 0.5)
        #expect(widgetStyle.stripe.a < 0.5)

        for style in [appStyle, widgetStyle] {
            #expect(style.darkFill.contrastRatio(with: style.darkText) >= 4.5)
            #expect(style.darkFill.contrastRatio(with: style.darkSecondaryText) >= 4.5)
            #expect(style.lightFill.contrastRatio(with: style.lightText) >= 4.5)
            #expect(style.lightFill.contrastRatio(with: style.lightSecondaryText) >= 4.5)
        }
    }
}
