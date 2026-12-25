import XCTest

/// The calendar's 月 mode slides to the neighbouring month under the finger on both iPhone and iPad.
final class MonthSlideTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    func testMonthFollowsFingerAndSettles() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments = ["-DayDoReset", "-DayDoDemo", "-DayDoSkipLogin"]
        app.launch()
        dismissNotificationPrompt()

        let tab = isPad ? app.buttons["rail.calendar"] : app.buttons["日曆"]
        XCTAssertTrue(tab.waitForExistence(timeout: 6), app.debugDescription)
        tab.tap()
        let mode = app.buttons["calendarMode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 4), app.debugDescription)
        mode.tap()
        let month = app.buttons["月"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 3), app.debugDescription)
        month.tap()

        let title = app.descendants(matching: .any)["calendarTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3), app.debugDescription)
        let current = title.label
        shot("month-slide-before")

        // Low on the page: nothing but day cells there, whatever the demo tasks are.
        let from = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6))
        func pull(_ dx: CGFloat) {
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.6)
            Thread.sleep(forTimeInterval: 0.9)
        }

        pull(-55)
        XCTAssertEqual(title.label, current, "A short pull must fall back")
        pull(isPad ? -330 : -220)
        XCTAssertNotEqual(title.label, current, "A long pull must change the month")
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS ' 日 週'")).element(boundBy: 10)
        XCTAssertTrue(day.isHittable, "Days must stay reachable by touch in VoiceOver after a swipe")
        shot("month-slide-after")

        // Back again: the previous month comes in from the left.
        let left = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6))
        left.press(forDuration: 0.05, thenDragTo: left.withOffset(CGVector(dx: isPad ? 330 : 220, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.6)
        Thread.sleep(forTimeInterval: 0.9)
        XCTAssertEqual(title.label, current)

        // Quick flicks one after another each count.
        app.windows.firstMatch.swipeLeft(velocity: .fast)
        app.windows.firstMatch.swipeLeft(velocity: .fast)
        Thread.sleep(forTimeInterval: 1.0)
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        let ahead = Calendar.current.dateComponents([.year, .month], from: Calendar.current.date(byAdding: .month, value: 2, to: Date())!)
        // The year only shows when it is not this one; without it "12月" would pass for "2月".
        let expected = ahead.year == now.year ? "\(ahead.month!)月" : "\(ahead.year!)年\(ahead.month!)月"
        XCTAssertTrue(title.label.replacingOccurrences(of: " ", with: "").contains(expected), "Expected \(expected), got \(title.label)")
        shot("month-slide-two-ahead")
    }

    @MainActor
    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["DAYDO_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        XCTAssertNoThrow(try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")))
    }

    @MainActor
    private func dismissNotificationPrompt() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["允許"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
    }
}
