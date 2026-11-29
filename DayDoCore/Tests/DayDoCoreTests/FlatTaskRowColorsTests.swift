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

    @Test func dateRoleClassifiesDoneOverdueTodayAndMultiDayByDisplayDay() {
        let today = LocalDay("2026-11-29")!
        let yesterday = today.adding(days: -1)
        let tomorrow = today.adding(days: 1)

        func task(schedule: Schedule?, status: Int = 0) -> TodoTask {
            TodoTask(
                id: "t",
                projectId: "p1",
                title: "t",
                content: "",
                priority: .none,
                status: status,
                schedule: schedule,
                start: nil,
                due: nil,
                allDay: schedule?.isAllDay ?? false,
                timeZone: nil,
                reminders: [],
                repeat: nil,
                tags: [],
                items: [],
                assigneeId: nil,
                sortKey: "a",
                completedAt: status == 2 ? 1000 : nil,
                createdAt: 0,
                updatedAt: 0,
                deletedAt: nil,
                attachments: [],
                commentCount: 0,
                sourceRaw: nil,
                importNote: nil
            )
        }

        let overdueTask = task(schedule: .allDay(yesterday))
        let todayTask = task(schedule: .timed(today, start: 600, end: 660))
        let multiDay = task(schedule: .allDay(today, through: tomorrow))
        let futureTask = task(schedule: .allDay(tomorrow))
        let undatedTask = task(schedule: nil)

        #expect(FlatTaskRowColors.dateRole(for: overdueTask, isDone: true, today: today) == .done)
        #expect(FlatTaskRowColors.dateRole(for: overdueTask, isDone: false, today: today) == .overdue)
        #expect(FlatTaskRowColors.dateRole(for: todayTask, isDone: false, today: today, forceOverdue: true) == .overdue)
        #expect(FlatTaskRowColors.dateRole(for: todayTask, isDone: false, today: today) == .today)
        #expect(FlatTaskRowColors.dateRole(for: multiDay, isDone: false, today: today, displayDay: today) == .today)
        // Multi-day task shown under 明天 (section or agenda day) reads as secondary, not today.
        #expect(FlatTaskRowColors.dateRole(for: multiDay, isDone: false, today: today, displayDay: tomorrow) == .secondary)
        #expect(FlatTaskRowColors.dateRole(for: futureTask, isDone: false, today: today, displayDay: tomorrow) == .secondary)
        #expect(FlatTaskRowColors.dateRole(for: undatedTask, isDone: false, today: today) == .secondary)
    }
}
