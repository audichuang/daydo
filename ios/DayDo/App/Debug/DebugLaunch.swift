import MachO
import os
import GoogleSignIn
import SwiftUI
import UIKit
import UserNotifications
import DayDoCore

/// `-DayDoScreen <name>` opens a screen directly (used for screenshots).
@MainActor
enum DebugLaunch {
    static func apply(to model: AppModel) async {
        let args = ProcessInfo.processInfo.arguments
#if DEBUG
        if args.contains("-DayDoDebugAccount") {
            model.debugAccountPreview = true
        }
        if args.contains("-DayDoSeedManyAllDay") {
            let start = model.today.description
            for n in 1...8 {
                _ = try? await model.api.createTask(CreateTaskInput(title: "全天壓測 \(n)", start: start, allDay: true))
            }
            await model.reloadData()
        }
        if args.contains("-DayDoSeedLinkDescription") {
            let content = """
            12:00・3 人・冠安副理請客

            台北市內湖區瑞光路 333 號 1 樓（宏匯瑞光廣場）
            02-7756-6298
            [在地圖開啟](https://maps.apple.com/?q=一番地壽喜燒%20內湖宏匯店&address=台北市內湖區瑞光路333號1樓)

            待確認：用餐時間
            """
            _ = try? await model.api.createTask(CreateTaskInput(
                title: "連結描述測試任務",
                content: content,
                start: model.today.description,
                allDay: true
            ))
            await model.reloadData()
        }
        if args.contains("-DayDoSeedPerf") {
            // Heavy-family load for hitch measurement: ~600 tasks over ±90 days, ~20 on today.
            let projectIds = model.projects.filter(\.canEditTasks).map(\.id)
            let tz = TimeZone.current.identifier
            for n in 0..<600 {
                let offset = n % 20 == 0 ? 0 : (n * 37) % 181 - 90
                let day = model.today.adding(days: offset)
                let schedule: Schedule = n % 3 == 0
                    ? .allDay(day)
                    : .timed(day, start: 480 + (n * 53) % 720, end: 480 + (n * 53) % 720 + 60, timeZone: tz)
                _ = try? await model.api.createTask(CreateTaskInput(
                    projectId: projectIds[n % projectIds.count], title: "壓測任務 \(n)", content: n % 4 == 0 ? "備註 \(n)" : "",
                    priority: [Priority.none, .low, .medium, .high][n % 4], schedule: schedule,
                    subtasks: n % 5 == 0 ? ["子任務 A", "子任務 B"] : [], tags: n % 6 == 0 ? ["壓測"] : []))
            }
            await model.reloadData()
            // Image load addresses let ios/scripts/perf symbolicate with atos (xctrace can't for attached
            // simulator apps); the signpost marks where the analysis window starts.
            let images = (0..<_dyld_image_count()).map { i in
                "\(UInt(bitPattern: _dyld_get_image_header(i))) \((String(cString: _dyld_get_image_name(i)) as NSString).lastPathComponent)"
            }.joined(separator: "\n")
            try? images.write(toFile: NSTemporaryDirectory() + "perf-images.txt", atomically: true, encoding: .utf8)
            os_signpost(.event, log: OSLog(subsystem: "com.audichuang.daydo", category: .pointsOfInterest), name: "seedDone")
        }
#endif
        guard let i = args.firstIndex(of: "-DayDoScreen"), i + 1 < args.count else { return }
        let screen = args[i + 1]
        if args.contains("-DayDoCompact") { model.compact = true }
        let tasks = (try? await model.api.searchTasks(text: "簡報", activeOnly: true)) ?? []
        switch screen {
        case "drawer": model.drawerOpen = true
        case "calendar": model.tab = .calendar
        case "day": model.defaults.set("day", forKey: "calendarViewMode"); model.tab = .calendar
        case "events": model.defaults.set("month", forKey: "calendarViewMode"); model.tab = .calendar
        case "week": model.defaults.set("week", forKey: "calendarViewMode"); model.tab = .calendar
        case "search": model.tab = .search
        case "detail", "date", "time":
            if screen != "detail" { model.defaults.set(screen, forKey: "debugDetailPage") }
            if let id = tasks.first?.id {
                model.openTask(id)
            }
        case "editlist": model.editingProjectId = model.projects.first { !$0.isInbox }?.id
        case "compose": model.composing = ComposeRequest(day: model.today)
        case "settings": model.tab = .settings
#if DEBUG
        case "subscriptions":
            await seedSubscriptions(into: model)
            model.tab = .subscriptions
        case "invite":
            model.invitePrompt = PendingInvitePrompt(
                code: "preview",
                info: InviteInfo(
                    projectName: "家庭採買",
                    inviterName: "小安",
                    role: "editor",
                    expiresAt: EpochMillis(Date().addingTimeInterval(7 * 86400).timeIntervalSince1970 * 1000)
                ),
                isLoading: false,
                error: nil
            )
#endif
        default: break
        }
    }

#if DEBUG
    private static func seedSubscriptions(into model: AppModel) async {
        let today = model.today
        let cloudIcon = SubscriptionIconCache.makeSymbolIconBase64(symbol: "icloud.fill", backgroundRGB: (0.18, 0.54, 0.94))
        let musicIcon = SubscriptionIconCache.makeSymbolIconBase64(symbol: "music.note", backgroundRGB: (0.12, 0.72, 0.36))
        let videoIcon = SubscriptionIconCache.makeSymbolIconBase64(symbol: "play.rectangle.fill", backgroundRGB: (0.86, 0.16, 0.18))

        let billedDay: LocalDay = today.day > 3
            ? LocalDay(year: today.year, month: today.month, day: max(1, today.day - 3))
            : today.adding(days: -5)
        let upcomingOne = today.adding(days: 2)
        let stackedDay = today.adding(days: 5)
        let stoppedStart = today.adding(months: -2)
        let stoppedUntil = today.adding(days: -7)
        let stoppedRRule = SubscriptionSchedule.stoppedRRule("RRULE:FREQ=MONTHLY", on: stoppedUntil)
            ?? "RRULE:FREQ=MONTHLY"

        let seeds: [CreateTaskInput] = [
            CreateTaskInput(
                title: "雲端空間",
                content: "200GB 家庭方案",
                schedule: .allDay(billedDay),
                reminders: [Reminder(offsetSeconds: -15 * 3600).trigger],
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(
                    amount: "90",
                    currency: "TWD",
                    icon: cloudIcon.map(SubscriptionIcon.image) ?? .emoji("☁️")
                )
            ),
            CreateTaskInput(
                title: "音樂串流",
                content: "家庭共享",
                schedule: .allDay(today),
                reminders: [Reminder(offsetSeconds: 9 * 3600).trigger],
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(
                    amount: "168",
                    currency: "TWD",
                    icon: musicIcon.map(SubscriptionIcon.image) ?? .emoji("🎵")
                )
            ),
            CreateTaskInput(
                title: "影音平台",
                content: "標準方案",
                schedule: .allDay(upcomingOne),
                reminders: [Reminder(offsetSeconds: -15 * 3600).trigger],
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(
                    amount: "390",
                    currency: "TWD",
                    icon: videoIcon.map(SubscriptionIcon.image) ?? .emoji("🎬")
                )
            ),
            CreateTaskInput(
                title: "AI 助理",
                content: "Plus 月付",
                schedule: .allDay(stackedDay),
                reminders: [],
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(amount: "20.00", currency: "USD", icon: .emoji("✨"))
            ),
            CreateTaskInput(
                title: "筆記工具",
                content: "雲端同步",
                schedule: .allDay(stackedDay),
                reminders: [],
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(amount: "10.00", currency: "USD", icon: .emoji("📝"))
            ),
            CreateTaskInput(
                title: "健身房會員",
                content: "暫停使用",
                schedule: .allDay(stoppedStart),
                reminders: [],
                repeat: stoppedRRule,
                subscription: Subscription(amount: "1288", currency: "TWD", icon: .emoji("🏋️"))
            ),
        ]

        for input in seeds {
            _ = try? await model.api.createTask(input)
        }
        await model.reloadData()
    }
#endif
}
