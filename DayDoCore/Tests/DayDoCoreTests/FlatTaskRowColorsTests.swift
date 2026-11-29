import DayDoCore
import Testing

@Suite struct FlatTaskRowColorsTests {
    @Test func allFlatRowTextRolesMeetWCAGAAAcrossAllBuiltInAccentsAndSurfaces() {
        let darkPlain = FlatTaskRowColors.darkCanvas
        let lightPlain = FlatTaskRowColors.lightCanvas

        for accentHex in FlatTaskRowColors.builtInAccentHexes {
            let style = FlatTaskRowColors.resolve(accentHex: accentHex)
            let darkSelected = FlatTaskRowColors.selectedSurface(accentHex: accentHex, isLight: false)
            let lightSelected = FlatTaskRowColors.selectedSurface(accentHex: accentHex, isLight: true)

            let darkRoles: [(String, SRGBColor)] = [
                ("text", style.darkText),
                ("secondary", style.darkSecondary),
                ("tertiary", style.darkTertiary),
                ("done", style.darkDone),
                ("overdue", style.darkOverdue),
                ("accentText", style.darkAccentText),
            ]
            for (name, fg) in darkRoles {
                let q = fg.quantized8Bit
                #expect(
                    q.contrastRatio(with: darkPlain) >= 4.5,
                    "Dark plain \(name) < 4.5:1 for accent \(accentHex): \(q.contrastRatio(with: darkPlain))"
                )
                #expect(
                    q.contrastRatio(with: darkSelected) >= 4.5,
                    "Dark selected \(name) < 4.5:1 for accent \(accentHex): \(q.contrastRatio(with: darkSelected))"
                )
            }

            let lightRoles: [(String, SRGBColor)] = [
                ("text", style.lightText),
                ("secondary", style.lightSecondary),
                ("tertiary", style.lightTertiary),
                ("done", style.lightDone),
                ("overdue", style.lightOverdue),
                ("accentText", style.lightAccentText),
            ]
            for (name, fg) in lightRoles {
                let q = fg.quantized8Bit
                #expect(
                    q.contrastRatio(with: lightPlain) >= 4.5,
                    "Light plain \(name) < 4.5:1 for accent \(accentHex): \(q.contrastRatio(with: lightPlain))"
                )
                #expect(
                    q.contrastRatio(with: lightSelected) >= 4.5,
                    "Light selected \(name) < 4.5:1 for accent \(accentHex): \(q.contrastRatio(with: lightSelected))"
                )
            }
        }
    }
}
