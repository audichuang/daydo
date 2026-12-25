import XCTest

/// End-to-end UI tests for the subscription calendar on iPhone and iPad:
/// add with a stub icon, calendar & hero total updates, edit, stop, resume, delete,
/// absence from 今天, and page-turn transitions (forward, back, rapid taps).
final class SubscriptionFlowTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "notifications") { alert in
            let allow = alert.buttons["允許"].exists ? alert.buttons["允許"] : alert.buttons["Allow"]
            if allow.exists { allow.tap(); return true }
            return false
        }
    }

    override func tearDown() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["DAYDO_SHOTS"] {
            do {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            } catch {
                XCTFail("DAYDO_SHOTS: could not write \(name).png to \(dir): \(error)")
            }
        }
    }

    private func dismissNotificationPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["允許"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
    }

    private func todayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    private func monthTitle(offsetMonths: Int) -> String {
        let cal = Calendar(identifier: .gregorian)
        let target = cal.date(byAdding: .month, value: offsetMonths, to: Date())!
        let m = cal.component(.month, from: target)
        let y = cal.component(.year, from: target)
        return "\(m)月, \(y)"
    }

    private func clearAndType(_ element: XCUIElement, text: String) {
        element.tap()
        if let existing = element.value as? String, !existing.isEmpty, existing != "0" {
            let deleteString = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 2)
            element.typeText(deleteString)
        }
        element.typeText(text)
    }

    private func runLifecycleFlow(isIPad: Bool) {
        let prefix = isIPad ? "sub-ipad" : "sub-iphone"

        // Empty state keeps the desk pad visible with one add button.
        let emptyAdd = app.buttons["subscriptions.emptyAdd"]
        XCTAssertTrue(emptyAdd.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["subscriptions.monthTitle"].exists)
        shot("\(prefix)-empty")

        // 1. Add a subscription with a stub icon.
        emptyAdd.tap()
        let nameField = app.textFields["subEditor.nameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 4), app.debugDescription)
        nameField.tap()
        nameField.typeText("音樂串流")

        // Pick stub icon from the icon picker (never hits the network under -DayDoSkipLogin).
        let iconBtn = app.buttons["subEditor.iconButton"]
        XCTAssertTrue(iconBtn.waitForExistence(timeout: 3))
        iconBtn.tap()
        let stubResult = app.buttons["subIconPicker.result.音樂串流"]
        XCTAssertTrue(stubResult.waitForExistence(timeout: 5), app.debugDescription)
        stubResult.tap()
        XCTAssertTrue(stubResult.waitForNonExistence(timeout: 3))

        let amountField = app.textFields["subEditor.amountField"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 3))
        clearAndType(amountField, text: "299")

        let saveBtn = app.buttons["subEditor.save"]
        XCTAssertTrue(saveBtn.isEnabled)
        saveBtn.tap()

        // Appears on the calendar cell, hero total, and upcoming list.
        let row = app.buttons["sub.row.音樂串流"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        let hero = app.descendants(matching: .any)["subscriptions.heroAmount"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 3))
        XCTAssertTrue(hero.label.contains("299"), "Hero total should show 299, got: \(hero.label)")

        let todayCell = app.buttons["sub.day.\(todayString())"]
        XCTAssertTrue(todayCell.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(todayCell.label.contains("音樂串流"), "Calendar cell should show subscription: \(todayCell.label)")
        shot("\(prefix)-added")

        // 2. Edit amount 299 -> 399.
        row.tap()
        XCTAssertTrue(amountField.waitForExistence(timeout: 4), app.debugDescription)
        clearAndType(amountField, text: "399")
        saveBtn.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        let updatedHero = app.descendants(matching: .any)["subscriptions.heroAmount"].firstMatch
        XCTAssertTrue(updatedHero.label.contains("399"), "Hero total should update to 399, got: \(updatedHero.label)")

        // 3. Stop the subscription.
        row.tap()
        let editorScroll = app.scrollViews["subEditor.scroll"]
        let stopBtn = app.buttons["subEditor.stopButton"]
        XCTAssertTrue(editorScroll.waitForExistence(timeout: 4), app.debugDescription)
        for _ in 0..<4 where !stopBtn.isHittable {
            editorScroll.swipeUp()
        }
        XCTAssertTrue(stopBtn.waitForExistence(timeout: 4), app.debugDescription)
        stopBtn.tap()

        let stoppedRow = app.buttons["sub.stopped.音樂串流"]
        for _ in 0..<4 where !stoppedRow.exists || !stoppedRow.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(stoppedRow.waitForExistence(timeout: 5), app.debugDescription)
        shot("\(prefix)-stopped")

        // 4. Resume the subscription (no charge day skipped -> removes UNTIL in place).
        stoppedRow.tap()
        let resumeBtn = app.buttons["subEditor.resumeButton"]
        XCTAssertTrue(editorScroll.waitForExistence(timeout: 4), app.debugDescription)
        for _ in 0..<4 where !resumeBtn.isHittable {
            editorScroll.swipeUp()
        }
        XCTAssertTrue(resumeBtn.waitForExistence(timeout: 4), app.debugDescription)
        resumeBtn.tap()
        XCTAssertTrue(app.buttons["sub.row.音樂串流"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["sub.stopped.音樂串流"].exists)

        // 5. Verify subscription is absent from 今天.
        if isIPad {
            app.buttons["rail.tasks"].tap()
        } else {
            app.buttons["任務"].tap()
        }
        XCTAssertTrue(app.buttons["完成：去全聯買菜"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label CONTAINS '音樂串流'")).firstMatch.exists,
            "Subscription must not appear in 今天"
        )

        // 6. Return to 訂閱 and delete it.
        if isIPad {
            app.buttons["rail.subscriptions"].tap()
        } else {
            app.buttons["開啟清單抽屜"].tap()
            let drawerSub = app.buttons["drawer.subscriptions"]
            XCTAssertTrue(drawerSub.waitForExistence(timeout: 3))
            drawerSub.tap()
        }
        let rowToDelete = app.buttons["sub.row.音樂串流"]
        XCTAssertTrue(rowToDelete.waitForExistence(timeout: 5), app.debugDescription)
        rowToDelete.tap()

        let deleteBtn = app.buttons["subEditor.deleteButton"]
        XCTAssertTrue(editorScroll.waitForExistence(timeout: 4), app.debugDescription)
        for _ in 0..<4 where !deleteBtn.isHittable {
            editorScroll.swipeUp()
        }
        XCTAssertTrue(deleteBtn.waitForExistence(timeout: 4), app.debugDescription)
        deleteBtn.tap()
        let confirmDelete = app.buttons.matching(
            NSPredicate(format: "label == '刪除訂閱' AND identifier != 'subEditor.deleteButton'")
        ).firstMatch
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 3), app.debugDescription)
        confirmDelete.tap()

        XCTAssertTrue(app.buttons["subscriptions.emptyAdd"].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testIPhoneSubscriptionLifecycle() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone only")
        app.launchArguments = ["-DayDoReset", "-DayDoDemo", "-DayDoSkipLogin"]
        app.launch()
        dismissNotificationPrompt()

        // Navigate via drawer on iPhone.
        let drawerBtn = app.buttons["開啟清單抽屜"]
        XCTAssertTrue(drawerBtn.waitForExistence(timeout: 5), app.debugDescription)
        drawerBtn.tap()
        let subRow = app.buttons["drawer.subscriptions"]
        XCTAssertTrue(subRow.waitForExistence(timeout: 3), app.debugDescription)
        subRow.tap()

        runLifecycleFlow(isIPad: false)
    }

    @MainActor
    func testIPhoneSubscriptionPageTurnAndSeeded() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone only")
        app.launchArguments = ["-DayDoReset", "-DayDoSkipLogin", "-DayDoScreen", "subscriptions"]
        app.launch()
        dismissNotificationPrompt()

        let hero = app.descendants(matching: .any)["subscriptions.heroAmount"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 6), app.debugDescription)
        shot("sub-iphone-seeded")

        // Forward page turn.
        let nextBtn = app.buttons["subscriptions.nextMonth"]
        let prevBtn = app.buttons["subscriptions.prevMonth"]
        XCTAssertTrue(nextBtn.waitForExistence(timeout: 3))
        nextBtn.tap()
        Thread.sleep(forTimeInterval: 0.95)
        shot("sub-iphone-next-month")

        // Reverse page turn back to current month.
        prevBtn.tap()
        Thread.sleep(forTimeInterval: 0.95)

        // A held page follows the finger: a short pull falls back, a long one turns the month.
        let title = app.descendants(matching: .any)["subscriptions.monthTitle"].firstMatch
        let current = title.label
        let from = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 230, dy: 150))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -70, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.95)
        XCTAssertEqual(title.label, current)
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -220, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.95)
        XCTAssertNotEqual(title.label, current)
        prevBtn.tap()
        Thread.sleep(forTimeInterval: 0.95)
        XCTAssertEqual(title.label, current)

        // Rapid taps (+3 months) must land cleanly on +3 without queuing long animations.
        nextBtn.tap()
        Thread.sleep(forTimeInterval: 0.12)
        nextBtn.tap()
        Thread.sleep(forTimeInterval: 0.12)
        nextBtn.tap()
        Thread.sleep(forTimeInterval: 1.0)

        let titleLabel = app.descendants(matching: .any)["subscriptions.monthTitle"].firstMatch.label
        let expected = monthTitle(offsetMonths: 3)
        let expectedMonth = expected.components(separatedBy: ",").first ?? expected
        XCTAssertTrue(titleLabel.contains(expectedMonth), "Expected \(expectedMonth), got \(titleLabel)")
        shot("sub-iphone-rapid-taps")

        // Jump back to today and tap today's charge icon to filter & clear.
        let todayBtn = app.buttons["subscriptions.today"]
        XCTAssertTrue(todayBtn.waitForExistence(timeout: 3), app.debugDescription)
        todayBtn.tap()
        Thread.sleep(forTimeInterval: 0.9)

        let todayCell = app.buttons["sub.day.\(todayString())"]
        XCTAssertTrue(todayCell.waitForExistence(timeout: 3))
        todayCell.tap()
        XCTAssertTrue(app.buttons["subscriptions.clearDayFilter"].waitForExistence(timeout: 3))
        shot("sub-iphone-day-filter")
        todayCell.tap()
        XCTAssertTrue(app.buttons["subscriptions.clearDayFilter"].waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testIPadSubscriptionLifecycleAndSeeded() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-DayDoReset", "-DayDoDemo", "-DayDoSkipLogin"]
        app.launch()
        dismissNotificationPrompt()

        let railSub = app.buttons["rail.subscriptions"]
        XCTAssertTrue(railSub.waitForExistence(timeout: 5), app.debugDescription)
        railSub.tap()

        runLifecycleFlow(isIPad: true)

        // Also capture the seeded two-column iPad desk pad with bigger icons and service names.
        app.terminate()
        app.launchArguments = ["-DayDoReset", "-DayDoSkipLogin", "-DayDoScreen", "subscriptions"]
        app.launch()
        dismissNotificationPrompt()
        XCTAssertTrue(app.descendants(matching: .any)["subscriptions.heroAmount"].firstMatch.waitForExistence(timeout: 6))
        shot("sub-ipad-seeded")
    }
}
