import XCTest

final class DayDoIPadTests: XCTestCase {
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
        XCUIDevice.shared.orientation = .portrait
    }

    private func launchDemo(orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments = ["-DayDoReset", "-DayDoDemo", "-DayDoSkipLogin"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["允許"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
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

    private func openSidebar() {
        if app.buttons["taskDetailClose"].exists {
            app.buttons["taskDetailClose"].tap()
            XCTAssertTrue(app.buttons["taskDetailClose"].waitForNonExistence(timeout: 3), app.debugDescription)
        }
        let toggle = app.buttons["pad.sidebarToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(sidebarSmartButton("inbox").waitForExistence(timeout: 3), app.debugDescription)
    }

    private func selectSidebarSmart(_ id: String) {
        if !sidebarSmartButton(id).exists {
            openSidebar()
        }
        let btn = sidebarSmartButton(id)
        XCTAssertTrue(btn.waitForExistence(timeout: 3), app.debugDescription)
        btn.tap()
        XCTAssertTrue(sidebarSmartButton("inbox").waitForNonExistence(timeout: 3), "Choosing a smart list should slide the sidebar out")
    }

    private func openListWorkFromSidebar() {
        if !app.buttons["drawer.list.工作"].exists {
            if !sidebarSmartButton("inbox").exists {
                openSidebar()
            }
            if !app.buttons["drawer.list.工作"].waitForExistence(timeout: 1.5) {
                let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '工作與學習'")).firstMatch
                if folder.waitForExistence(timeout: 3) { folder.tap() }
            }
        }
        let work = app.buttons["drawer.list.工作"]
        XCTAssertTrue(work.waitForExistence(timeout: 3), app.debugDescription)
        work.tap()
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(sidebarSmartButton("inbox").waitForNonExistence(timeout: 3), "Choosing a list should slide the sidebar out")
    }

    private func sidebarSmartButton(_ id: String) -> XCUIElement {
        app.buttons["drawer.smart.\(id)"]
    }

    private func detailScrim() -> XCUIElement {
        app.descendants(matching: .any)["pad.detailScrim"].firstMatch
    }

    private func sidebarScrim() -> XCUIElement {
        app.descendants(matching: .any)["關閉側邊欄"].firstMatch
    }

    @MainActor
    func testIPadSidebarDetailEditAndRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .portrait)

        XCTAssertFalse(sidebarSmartButton("inbox").exists, "iPad sidebar must be hidden by default in portrait")

        let taskBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskBtn.waitForExistence(timeout: 5), app.debugDescription)
        taskBtn.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["展開為全屏"].exists, "Slide-in detail should not show phone full-screen toggle")
        XCTAssertTrue(detailScrim().waitForExistence(timeout: 3), "Slide-in detail should show a dimmed scrim on the left")
        let portraitTitleWidth = titleField.frame.width

        let save = app.buttons["儲存"]
        XCTAssertFalse(save.exists, "Clean iPad inline detail should hide 儲存 pill")
        shot("ipad-portrait-today-detail")

        titleField.tap()
        titleField.typeText("（v2）")
        XCTAssertTrue(save.waitForExistence(timeout: 3), "Dirty iPad inline detail should show 儲存 pill")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let savedPill = app.buttons["已儲存"]
        XCTAssertTrue(savedPill.waitForExistence(timeout: 3))
        XCTAssertTrue(savedPill.waitForNonExistence(timeout: 4), "已儲存 pill should auto-dismiss after ~1.5s on iPad inline detail")

        // Rotate to landscape and verify selection survives and panel narrows from ~560pt to ~420pt.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["rail.calendar"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["taskDetailClose"].exists, "Slide-in detail should expose a visible close button")
        XCTAssertLessThan(titleField.frame.width, portraitTitleWidth, "Landscape slide-in detail (~420pt) should be narrower than portrait (~560pt)")
        let persistedTitle = (titleField.value as? String) ?? ""
        XCTAssertTrue(persistedTitle.contains("（v2）"), "Expected selection and title edit to survive rotation, got: \(persistedTitle)")
        shot("ipad-landscape-today-detail")

        // Navigate via slide-in sidebar to list 工作.
        openListWorkFromSidebar()
        XCTAssertFalse(app.descendants(matching: .any)["macTodayTimeline"].exists, "Unselected iPad tasks list must not show empty detail column")
        XCTAssertFalse(app.staticTexts["已顯示全部"].exists, "iPad task list should not show 已顯示全部 footer")
        shot("ipad-landscape-list-work")

        // Open list 學習 (which has both active and completed timed tasks) and expand 已完成.
        openSidebar()
        let study = app.buttons["drawer.list.學習"]
        XCTAssertTrue(study.waitForExistence(timeout: 3), app.debugDescription)
        study.tap()
        XCTAssertTrue(app.staticTexts["學習"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(sidebarSmartButton("inbox").waitForNonExistence(timeout: 3))
        let completedHeader = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '已完成' AND identifier != 'drawer.smart.completed'")).firstMatch
        XCTAssertTrue(completedHeader.waitForExistence(timeout: 3), app.debugDescription)
        completedHeader.tap()
        let completedTaskCheckbox = app.buttons["取消完成：讀書會"]
        XCTAssertTrue(completedTaskCheckbox.waitForExistence(timeout: 3), app.debugDescription)
        let completedTaskRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '讀書會' AND NOT (label BEGINSWITH '取消完成：')")).firstMatch
        XCTAssertTrue(completedTaskRow.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(completedTaskRow.label.contains("20:00"), "Completed row on iPad should keep its muted date/time: \(completedTaskRow.label)")
        shot("ipad-landscape-list-completed-expanded")

        // Verify completed single all-day task today (預約牙醫洗牙) in 今天 shows muted "今天".
        selectSidebarSmart("today")
        let completedTodayCheckbox = app.buttons["取消完成：預約牙醫洗牙"]
        for _ in 0..<4 where !completedTodayCheckbox.exists {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.75))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.25))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(completedTodayCheckbox.waitForExistence(timeout: 3), app.debugDescription)
        let completedTodayRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '預約牙醫洗牙' AND NOT (label BEGINSWITH '取消完成：')")).firstMatch
        XCTAssertTrue(completedTodayRow.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(completedTodayRow.label.contains("今天"), "Completed single all-day task today on iPad should show 今天: \(completedTodayRow.label)")

        // Return to 工作 and rotate back to portrait to verify list scope stays on 工作.
        openListWorkFromSidebar()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 3))
        shot("ipad-portrait-list-work")

        // Capture a light-mode landscape iPad list + slide-in detail screenshot.
        XCUIDevice.shared.orientation = .landscapeLeft
        app.buttons["rail.settings"].tap()
        let appearanceBtn = app.buttons["外觀"]
        XCTAssertTrue(appearanceBtn.waitForExistence(timeout: 3), app.debugDescription)
        appearanceBtn.tap()
        let lightBtn = app.buttons["淺色"].firstMatch
        XCTAssertTrue(lightBtn.waitForExistence(timeout: 3), app.debugDescription)
        lightBtn.tap()
        app.buttons["rail.tasks"].tap()
        selectSidebarSmart("today")
        let lightBrief = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報' AND NOT (label BEGINSWITH '完成：')")).firstMatch
        XCTAssertTrue(lightBrief.waitForExistence(timeout: 3), app.debugDescription)
        lightBrief.tap()
        XCTAssertTrue(app.descendants(matching: .any)["taskTitleField"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-landscape-today-light")
    }

    @MainActor
    func testIPadShortcutsCalendarSettingsAndShare() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        XCTAssertTrue(app.buttons["完成：去全聯買菜"].waitForExistence(timeout: 5), app.debugDescription)

        // ⌘N opens composer.
        app.typeKey("n", modifierFlags: .command)
        let composer = app.descendants(matching: .any)["composerTitle"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3), "⌘N should open ComposerSheet")
        composer.tap()
        composer.typeText("iPad快捷鍵任務")
        app.buttons["新增"].tap()
        XCTAssertTrue(app.buttons["完成：iPad快捷鍵任務"].waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        _ = composer.waitForNonExistence(timeout: 2)
        if composer.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.08)).tap()
            XCTAssertTrue(composer.waitForNonExistence(timeout: 3))
        }

        // Select newly created task and press Return to focus inline title field.
        let createdRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'iPad快捷鍵任務'")).element(boundBy: 1)
        XCTAssertTrue(createdRow.waitForExistence(timeout: 3), app.debugDescription)
        createdRow.tap()
        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))

        app.typeKey(XCUIKeyboardKey(rawValue: "\n"), modifierFlags: [])
        app.typeText("!")
        XCTAssertEqual(titleField.value as? String, "iPad快捷鍵任務!")
        app.typeKey(XCUIKeyboardKey(rawValue: "\n"), modifierFlags: [])

        // ⌘2 switches to Calendar -> 週 mode.
        app.typeKey("2", modifierFlags: .command)
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3), app.debugDescription)
        modeButton.tap()
        XCTAssertTrue(app.buttons["週"].waitForExistence(timeout: 3))
        app.buttons["週"].tap()
        shot("ipad-landscape-calendar-week")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3))
        shot("ipad-portrait-calendar-week")

        // 月 fills the screen like TickTick: centered single-char weekdays (日 一 二 …) and visible 今天 button.
        modeButton.tap()
        XCTAssertTrue(app.buttons["月"].waitForExistence(timeout: 3))
        app.buttons["月"].tap()
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.staticTexts["週一"].exists, "iPad month must use single-char weekday headers, not Mac 週一")
        XCTAssertTrue(app.buttons["calendarToday"].exists, "iPad calendar header must show a visible 今天 button")
        shot("ipad-portrait-calendar-month")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3))
        shot("ipad-landscape-calendar-month")
        XCUIDevice.shared.orientation = .portrait

        // ⌘4 switches to Settings.
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(app.buttons["外觀"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-portrait-settings")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["外觀"].waitForExistence(timeout: 3))
        shot("ipad-landscape-settings")

        // ⌘F opens Search.
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.textFields["搜尋任務、描述、標籤、子任務"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-landscape-search")

        // ⌘1 switches back to Tasks, navigate to 工作, open Share sheet.
        app.typeKey("1", modifierFlags: .command)
        openListWorkFromSidebar()

        let shareToolbarBtn = app.buttons["共享"]
        XCTAssertTrue(shareToolbarBtn.waitForExistence(timeout: 3), app.debugDescription)
        shareToolbarBtn.tap()
        XCTAssertTrue(app.staticTexts["共享清單"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-landscape-share-sheet")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["共享清單"].waitForExistence(timeout: 3))
        shot("ipad-portrait-share-sheet")
    }

    @MainActor
    func testIPadSignInScreenshots() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-DayDoReset"]
        app.launch()

        XCTAssertTrue(app.buttons["signIn.apple"].waitForExistence(timeout: 5), app.debugDescription)
        shot("ipad-portrait-signin")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["signIn.apple"].waitForExistence(timeout: 3))
        shot("ipad-landscape-signin")
    }

    // MARK: - Regression tests for iPad layout fixes

    @MainActor
    func testTrashScopeDeleteDoesNotPurgeNonDeletedTask() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskRow.waitForExistence(timeout: 5), app.debugDescription)
        taskRow.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))

        // Close detail, switch to 垃圾桶 in sidebar; Return/Delete must NOT act on Today's task.
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))
        selectSidebarSmart("trash")
        XCTAssertTrue(app.staticTexts["刪除的任務可在這裡還原"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(titleField.exists, "Changing scope to 垃圾桶 should clear selectedTaskId")

        app.typeKey(XCUIKeyboardKey(rawValue: "\n"), modifierFlags: [])
        XCTAssertFalse(titleField.exists, "Return should not focus Today's task after scope change")

        // Switch back to 今天 and confirm the task is still there.
        selectSidebarSmart("today")
        let preservedTask = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(preservedTask.waitForExistence(timeout: 3), "Non-deleted task must not be purged by Trash scope")

        // Soft-delete the task via context menu, open 垃圾桶, and verify permanent purge from Trash works.
        preservedTask.press(forDuration: 1.0)
        app.buttons["刪除"].tap()
        XCTAssertTrue(preservedTask.waitForNonExistence(timeout: 3))

        selectSidebarSmart("trash")
        let trashedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(trashedRow.waitForExistence(timeout: 3), app.debugDescription)
        trashedRow.press(forDuration: 1.0)
        app.buttons["永久刪除"].tap()
        XCTAssertTrue(trashedRow.waitForNonExistence(timeout: 3), "Soft-deleted task in 垃圾桶 should purge cleanly")
    }

    @MainActor
    func testInlineDetailAutoSavesOnTaskAndTabSwitch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskA.waitForExistence(timeout: 5), app.debugDescription)
        taskA.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        let contentField = app.descendants(matching: .any)["taskContentField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        titleField.tap()
        titleField.typeText(" [草稿1]")
        contentField.tap()
        contentField.typeText(" [描述草稿]")

        // Dismiss via scrim tap without tapping 儲存, then open another task.
        let scrim = detailScrim()
        XCTAssertTrue(scrim.waitForExistence(timeout: 3), app.debugDescription)
        scrim.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))

        let taskB = app.buttons.matching(NSPredicate(format: "label CONTAINS '去全聯買菜'")).element(boundBy: 1)
        XCTAssertTrue(taskB.waitForExistence(timeout: 3))
        taskB.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))

        // Re-select task A and verify title and description were auto-saved.
        let updatedTaskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報' AND label CONTAINS '[草稿1]'")).element(boundBy: 1)
        XCTAssertTrue(updatedTaskA.waitForExistence(timeout: 3), app.debugDescription)
        updatedTaskA.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        XCTAssertTrue(((titleField.value as? String) ?? "").contains("[草稿1]"))
        XCTAssertTrue(((contentField.value as? String) ?? "").contains("[描述草稿]"))

        // Edit title and description again and switch tab with ⌘2, then return with ⌘1.
        titleField.tap()
        titleField.typeText(" [切頁]")
        contentField.tap()
        contentField.typeText(" [切頁描述]")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.buttons["calendarMode"].waitForExistence(timeout: 3))
        app.typeKey("1", modifierFlags: .command)

        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        XCTAssertTrue(((titleField.value as? String) ?? "").contains("[切頁]"), "Tab switch should auto-save dirty inline title")
        XCTAssertTrue(((contentField.value as? String) ?? "").contains("[切頁描述]"), "Tab switch should auto-save dirty inline description")
    }

    @MainActor
    func testSettingsSubpageDoesNotCoverOtherTabs() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        app.buttons["rail.settings"].tap()
        let appearanceBtn = app.buttons["外觀"]
        XCTAssertTrue(appearanceBtn.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.staticTexts["主題色"].waitForExistence(timeout: 3), "Two-column settings show the 外觀 page beside the groups")
        // A row swaps the right page and keeps the groups column.
        app.buttons["資料"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '匯出所有任務'")).firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.staticTexts["主題色"].exists)
        XCTAssertTrue(appearanceBtn.exists, "Groups column stays beside the 資料 page")
        shot("ipad-landscape-settings-data")
        XCTAssertFalse(sidebarSmartButton("inbox").exists, "Settings tab must not show the task sidebar")
        appearanceBtn.tap()
        XCTAssertTrue(app.staticTexts["主題色"].waitForExistence(timeout: 3), app.debugDescription)

        // Switch to Calendar and Search via the icon rail; AppearanceSettingsView must not cover them.
        app.buttons["rail.calendar"].tap()
        XCTAssertTrue(app.buttons["calendarMode"].waitForExistence(timeout: 3), "Calendar should be visible after Settings sub-page")
        XCTAssertFalse(app.staticTexts["主題色"].exists)
        XCTAssertFalse(sidebarSmartButton("inbox").exists, "Calendar tab must not show the task sidebar")

        app.buttons["rail.search"].tap()
        XCTAssertTrue(app.textFields["搜尋任務、描述、標籤、子任務"].waitForExistence(timeout: 3), "Search should be visible after Settings sub-page")
        XCTAssertFalse(sidebarSmartButton("inbox").exists, "Search tab must not show the task sidebar")

        // Switch back to Settings; should reset to Settings root, not stay on AppearanceSettingsView.
        app.buttons["rail.settings"].tap()
        XCTAssertTrue(appearanceBtn.waitForExistence(timeout: 3), "Settings should reset to root after tab switch")

        // Verify Portrait mode keeps the icon rail visible and Settings/Calendar navigation works.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(appearanceBtn.waitForExistence(timeout: 3), "Portrait keeps the settings groups column")
        appearanceBtn.tap()
        XCTAssertTrue(app.staticTexts["主題色"].waitForExistence(timeout: 3))
        XCTAssertTrue(appearanceBtn.exists, "Portrait shows groups and page side by side")
        XCTAssertTrue(app.buttons["rail.calendar"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["rail.calendar"].tap()
        XCTAssertTrue(app.buttons["calendarMode"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["主題色"].exists)
    }

    @MainActor
    func testIPadSettingsConnectionsListFailOnceAndRevokeAI() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-DayDoReset", "-DayDoDebugStub", "-DayDoDebugRevokeFailOnce", "-DayDoScreen", "settings"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["允許"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }

        let connectionsEntry = app.buttons["settings.connections"]
        XCTAssertTrue(connectionsEntry.waitForExistence(timeout: 5), app.debugDescription)
        connectionsEntry.tap()

        let thisDeviceLabel = app.staticTexts["這台裝置"]
        XCTAssertTrue(thisDeviceLabel.waitForExistence(timeout: 5), app.debugDescription)

        let ipadRow = app.descendants(matching: .any)["connections.row.debug-device-ipad"]
        XCTAssertTrue(ipadRow.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(
            thisDeviceLabel.frame.minY,
            ipadRow.frame.minY,
            "Current device must be listed first in the 裝置 group"
        )
        XCTAssertTrue(app.buttons["connections.revoke.debug-device-ipad"].exists, app.debugDescription)

        let claudeRow = app.descendants(matching: .any)["connections.row.debug-mcp-claude"]
        let chatgptRow = app.descendants(matching: .any)["connections.row.debug-mcp-chatgpt"]
        XCTAssertTrue(claudeRow.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chatgptRow.exists, app.debugDescription)
        // Left column stays visible in two-column settings layout.
        XCTAssertTrue(connectionsEntry.exists, app.debugDescription)
        shot("ipad-settings-connections")

        let revokeClaude = app.buttons["connections.revoke.debug-mcp-claude"]
        XCTAssertTrue(revokeClaude.exists, app.debugDescription)
        revokeClaude.tap()

        let confirmAlertTitle = app.staticTexts["中斷「Claude」？"]
        XCTAssertTrue(confirmAlertTitle.waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-settings-connections-alert")
        app.alerts.buttons["中斷"].tap()

        let errorBanner = app.staticTexts["connections.error"]
        XCTAssertTrue(errorBanner.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(claudeRow.exists, "Failed revoke must keep the row")

        revokeClaude.tap()
        XCTAssertTrue(confirmAlertTitle.waitForExistence(timeout: 3), app.debugDescription)
        app.alerts.buttons["中斷"].tap()

        XCTAssertTrue(claudeRow.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(errorBanner.exists, app.debugDescription)
        XCTAssertTrue(chatgptRow.exists, app.debugDescription)
        shot("ipad-settings-connections-after")
    }

    @MainActor
    func testIPadShellRailSidebarCollapseAndDetailClose() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        // Rail tabs and utility controls are always visible.
        XCTAssertTrue(app.buttons["rail.avatar"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["rail.tasks"].exists)
        XCTAssertTrue(app.buttons["rail.calendar"].exists)
        XCTAssertTrue(app.buttons["rail.search"].exists)
        XCTAssertTrue(app.buttons["rail.sync"].exists)
        XCTAssertTrue(app.buttons["rail.settings"].exists)

        // Tasks unselected: no empty right column, sidebar hidden by default, list spans full width.
        let inboxRow = sidebarSmartButton("inbox")
        XCTAssertFalse(inboxRow.exists, "iPad sidebar must be hidden by default in landscape")
        XCTAssertFalse(app.descendants(matching: .any)["macTodayTimeline"].exists)
        XCTAssertFalse(app.buttons["sidebar.calendar"].exists, "Tabs must not appear in the task sidebar")
        let windowWidth = app.windows.firstMatch.frame.width
        let taskRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertGreaterThan(taskRow.frame.width, windowWidth * 0.75, "Unselected iPad task list must span full width")
        shot("ipad-landscape-tasks-unselected")

        // Open slide-in sidebar via toggle; dismiss by tapping scrim.
        let sidebarToggle = app.buttons["pad.sidebarToggle"]
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 3), app.debugDescription)
        sidebarToggle.tap()
        XCTAssertTrue(inboxRow.waitForExistence(timeout: 3), "Tapping sidebar toggle should slide in the list panel")
        let sScrim = sidebarScrim()
        XCTAssertTrue(sScrim.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(sidebarToggle.waitForNonExistence(timeout: 2), "Task toolbar must be isolated behind the sidebar")
        XCTAssertTrue(taskRow.waitForNonExistence(timeout: 2), "Task rows must be isolated behind the sidebar")
        XCTAssertTrue(app.buttons["rail.calendar"].exists, "Modal workspace must not hide the icon rail")
        shot("ipad-landscape-sidebar-open")
        sScrim.tap()
        XCTAssertTrue(inboxRow.waitForNonExistence(timeout: 3), "Tapping sidebar scrim should slide out the list panel")
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 3) && sidebarToggle.isHittable)
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3) && taskRow.isHittable)

        // Open sidebar and pick a list: sidebar slides out automatically.
        selectSidebarSmart("inbox")
        XCTAssertTrue(app.staticTexts["收件匣"].waitForExistence(timeout: 3), app.debugDescription)
        selectSidebarSmart("today")
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3), app.debugDescription)

        // Select a task: right slide-in detail appears with × and dimmed scrim.
        taskRow.tap()
        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        let closeBtn = app.buttons["taskDetailClose"]
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 3), app.debugDescription)
        let dScrim = detailScrim()
        XCTAssertTrue(dScrim.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertGreaterThan(titleField.frame.minX, windowWidth * 0.5, "Detail panel should sit on the right")
        XCTAssertTrue(sidebarToggle.waitForNonExistence(timeout: 2), "Task toolbar must be isolated behind detail")
        XCTAssertTrue(taskRow.waitForNonExistence(timeout: 2), "Task rows must be isolated behind detail")
        shot("ipad-landscape-task-selected")

        // 1. Close detail with ×.
        closeBtn.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Closing detail with × should dismiss panel")
        XCTAssertFalse(app.descendants(matching: .any)["macTodayTimeline"].exists)

        // 2. Re-open and close detail by tapping the dimmed scrim.
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3))
        taskRow.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        XCTAssertTrue(dScrim.waitForExistence(timeout: 3))
        dScrim.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Tapping scrim should dismiss detail panel")

        // 3. Re-open and close detail by swiping right.
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3))
        taskRow.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        let swipeStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5))
        let swipeEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5))
        swipeStart.press(forDuration: 0.05, thenDragTo: swipeEnd)
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Swiping right should dismiss detail panel")

        // Portrait unselected view: no sidebar by default, full-width list.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["rail.tasks"].waitForExistence(timeout: 3))
        XCTAssertFalse(inboxRow.exists, "iPad sidebar must remain hidden by default in portrait")
        XCTAssertFalse(app.descendants(matching: .any)["macTodayTimeline"].exists)
        shot("ipad-portrait-tasks-unselected")
    }

    @MainActor
    func testRootSheetsInheritIsRegularWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let windowWidth = app.windows.firstMatch.frame.width

        // Open ComposerSheet via ⌘N; with isRegularWindow == true it gets .presentationSizing(.form)
        // (narrower than full window) and "新增並開啟詳細設定" selects inline instead of opening a sheet.
        app.typeKey("n", modifierFlags: .command)
        let composer = app.descendants(matching: .any)["composerTitle"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3))
        composer.tap()
        composer.typeText("表單環境測試")

        app.buttons["composerMore"].tap()
        let openDetail = app.buttons["新增並開啟詳細設定"]
        XCTAssertTrue(openDetail.waitForExistence(timeout: 3))
        openDetail.tap()

        // Inline detail should open (no phone full-screen toggle) and show the newly created task.
        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(app.buttons["展開為全屏"].exists, "ComposerSheet should see isRegularWindow == true and open inline detail")
        XCTAssertEqual(titleField.value as? String, "表單環境測試")
        XCTAssertLessThan(titleField.frame.width, windowWidth * 0.7)
    }

    @MainActor
    func testInlineDetailDatePageIgnoresReturnAndDelete() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskRow.waitForExistence(timeout: 5), app.debugDescription)
        taskRow.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)

        let dateButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '設定日期與時間：'")).firstMatch
        XCTAssertTrue(dateButton.waitForExistence(timeout: 3), app.debugDescription)
        dateButton.tap()

        let confirmBtn = app.buttons["確定"]
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["持續時間"].exists, app.debugDescription)
        XCTAssertFalse(titleField.exists)

        app.typeKey(XCUIKeyboardKey(rawValue: "\n"), modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])

        XCTAssertTrue(confirmBtn.exists, "Return/Delete must not close DatePanel")
        XCTAssertTrue(app.buttons["持續時間"].exists)
        XCTAssertFalse(titleField.exists, "Return must not switch back to detail page")

        app.buttons["取消"].tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3), "Delete on DatePanel must not delete the task")
    }

    @MainActor
    func testTrashScopeCommandNDoesNotOpenComposer() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        selectSidebarSmart("trash")
        XCTAssertTrue(app.staticTexts["刪除的任務可在這裡還原"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["新增任務"].exists)

        let composer = app.descendants(matching: .any)["composerTitle"]
        app.typeKey("n", modifierFlags: .command)
        XCTAssertFalse(composer.waitForExistence(timeout: 1.5), "⌘N must not open composer in 垃圾桶")

        selectSidebarSmart("completed")
        XCTAssertTrue(app.staticTexts["已完成"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["新增任務"].exists)
        app.typeKey("n", modifierFlags: .command)
        XCTAssertFalse(composer.waitForExistence(timeout: 1.5), "⌘N must not open composer in 已完成")

        selectSidebarSmart("today")
        XCTAssertTrue(app.buttons["新增任務"].waitForExistence(timeout: 3))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(composer.waitForExistence(timeout: 3), "⌘N should open composer in 今天")
    }

    @MainActor
    func testIPadShareActionsPresentSystemShareSheet() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)
        openListWorkFromSidebar()

        // 1. Task-list more menu -> 更多 -> 分享
        let moreOptions = app.buttons["更多選項"]
        XCTAssertTrue(moreOptions.waitForExistence(timeout: 3), app.debugDescription)
        moreOptions.tap()
        let moreSubmenu = app.buttons["更多"]
        XCTAssertTrue(moreSubmenu.waitForExistence(timeout: 3), app.debugDescription)
        moreSubmenu.tap()
        let shareMenuItem = app.buttons["分享"]
        XCTAssertTrue(shareMenuItem.waitForExistence(timeout: 3), app.debugDescription)
        shareMenuItem.tap()

        assertSystemShareSheetPresented(context: "iPad task-list share menu")
        dismissSystemShareSheet()

        // 2. ShareListSheet -> 建立邀請連結 -> 分享邀請連結
        let shareToolbarBtn = app.buttons["共享"]
        XCTAssertTrue(shareToolbarBtn.waitForExistence(timeout: 3), app.debugDescription)
        shareToolbarBtn.tap()
        let createInvite = app.buttons["share.createInviteLink"]
        XCTAssertTrue(createInvite.waitForExistence(timeout: 3), app.debugDescription)
        createInvite.tap()
        let shareLinkBtn = app.buttons["share.shareLink"]
        XCTAssertTrue(shareLinkBtn.waitForExistence(timeout: 3), app.debugDescription)
        shareLinkBtn.tap()

        assertSystemShareSheetPresented(context: "iPad ShareListSheet")
    }

    @MainActor
    func testIPadCustomListKanbanView() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)
        openListWorkFromSidebar()

        let moreOptions = app.buttons["更多選項"]
        XCTAssertTrue(moreOptions.waitForExistence(timeout: 3), app.debugDescription)
        moreOptions.tap()
        let viewMenu = app.buttons["視圖"]
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 3), app.debugDescription)
        viewMenu.tap()
        let kanbanItem = app.buttons["看板"]
        XCTAssertTrue(kanbanItem.waitForExistence(timeout: 3), app.debugDescription)
        kanbanItem.tap()

        // Columns and cards from DemoData's 工作 list (已逾期 / 今天 / 明天 / 之後 + fixed 無日期 / 已完成).
        XCTAssertTrue(app.otherElements["kanban.column.overdue"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(app.otherElements["kanban.column.today"].exists, app.debugDescription)
        XCTAssertTrue(app.otherElements["kanban.column.tomorrow"].exists, app.debugDescription)
        XCTAssertTrue(app.otherElements["kanban.column.nodate"].exists, app.debugDescription)
        XCTAssertTrue(app.otherElements["kanban.column.completed"].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["今天"].exists)
        XCTAssertTrue(app.staticTexts["明天"].exists)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(card.waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-landscape-kanban")

        // Tapping a Kanban card opens the slide-in detail panel on regular layout.
        card.tap()
        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["展開為全屏"].exists)
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))

        // Switch back to list view and verify Kanban columns disappear.
        let listMoreOptions = app.buttons["taskList.moreMenu"]
        XCTAssertTrue(listMoreOptions.waitForExistence(timeout: 3), app.debugDescription)
        listMoreOptions.tap()
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 3))
        viewMenu.tap()
        let listItem = app.buttons["列表"]
        XCTAssertTrue(listItem.waitForExistence(timeout: 3))
        listItem.tap()
        XCTAssertTrue(app.otherElements["kanban.column.today"].waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testIPadKanbanInlineDetailCloseButton() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)
        openListWorkFromSidebar()

        let moreOptions = app.buttons["更多選項"]
        XCTAssertTrue(moreOptions.waitForExistence(timeout: 3), app.debugDescription)
        moreOptions.tap()
        let viewMenu = app.buttons["視圖"]
        XCTAssertTrue(viewMenu.waitForExistence(timeout: 3), app.debugDescription)
        viewMenu.tap()
        let kanbanItem = app.buttons["看板"]
        XCTAssertTrue(kanbanItem.waitForExistence(timeout: 3), app.debugDescription)
        kanbanItem.tap()

        let todayCol = app.otherElements["kanban.column.today"]
        XCTAssertTrue(todayCol.waitForExistence(timeout: 4), app.debugDescription)

        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(card.waitForExistence(timeout: 3), app.debugDescription)
        card.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        let closeBtn = app.buttons["taskDetailClose"]
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 3), app.debugDescription)

        closeBtn.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Tapping close should dismiss Kanban inline detail")
        XCTAssertTrue(todayCol.exists, "Closing detail should remain on the same Kanban board")
        XCTAssertTrue(app.staticTexts["工作"].exists, "Closing detail should stay in the 工作 list")
    }

    @MainActor
    func testIPadSearchReturnAndRotationKeepSingleEditor() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskA.waitForExistence(timeout: 5), app.debugDescription)
        taskA.tap()

        let titleFields = app.descendants(matching: .any).matching(identifier: "taskTitleField")
        XCTAssertTrue(titleFields.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(titleFields.count, 1, "Expected exactly one editor after selecting task A")
        XCTAssertFalse(app.buttons["展開為全屏"].exists)

        // Switch to Search, rotate to portrait (narrowing the window), and open the same task A.
        app.buttons["rail.search"].tap()
        let searchField = app.textFields["搜尋任務、描述、標籤、子任務"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), app.debugDescription)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), app.debugDescription)
        searchField.tap()
        searchField.typeText("簡報")

        let searchResultA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(searchResultA.waitForExistence(timeout: 4), app.debugDescription)
        searchResultA.tap()

        // On iPad Search, PadTaskColumns is unmounted so A opens in Search's own right-side pane: one editor.
        XCTAssertTrue(titleFields.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(titleFields.count, 1, "Expected exactly one editor when opening task A from Search")
        XCTAssertTrue(app.buttons["taskDetailClose"].exists, "Search opens the inline pane, not a sheet")

        // Return to Tasks while narrow (Search drops its pane), tap A, then rotate back to landscape: still one editor.
        app.buttons["rail.tasks"].tap()
        XCTAssertTrue(titleFields.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(titleFields.count, 1)
        XCTAssertTrue(app.buttons["taskDetailClose"].exists)
        let listTaskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        if listTaskA.exists { listTaskA.tap() }
        XCTAssertEqual(titleFields.count, 1)
        XCTAssertFalse(app.buttons["展開為全屏"].exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(titleFields.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(titleFields.count, 1, "Widening back to landscape must keep exactly one editor")
        XCTAssertFalse(app.buttons["展開為全屏"].exists)
    }

    @MainActor
    func testIPadSearchEmptyStateAndInlineDetail() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        // Complete a task first so it is the most recently modified one.
        let groceries = app.buttons["完成：去全聯買菜"]
        XCTAssertTrue(groceries.waitForExistence(timeout: 5), app.debugDescription)
        groceries.tap()

        app.buttons["rail.search"].tap()
        let searchField = app.textFields["搜尋任務、描述、標籤、子任務"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), app.debugDescription)
        // Before typing, the page lists recently modified tasks instead of staying blank, and the
        // field waits for a tap so the software keyboard does not cover them.
        XCTAssertTrue(app.staticTexts["最近修改"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Entering iPad search must not raise the keyboard")
        // 「全部」 includes the just-completed task; 「只看未完成」 leaves it out.
        let completedSuggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS '去全聯買菜'")).firstMatch
        XCTAssertTrue(completedSuggestion.waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-landscape-search-empty")
        app.buttons["只看未完成"].tap()
        XCTAssertTrue(completedSuggestion.waitForNonExistence(timeout: 3), "只看未完成 must drop completed tasks from 最近修改")
        app.buttons["全部"].tap()
        XCTAssertTrue(completedSuggestion.waitForExistence(timeout: 3))

        searchField.tap()
        searchField.typeText("簡報")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(result.waitForExistence(timeout: 4), app.debugDescription)
        result.tap()

        let titleFields = app.descendants(matching: .any).matching(identifier: "taskTitleField")
        XCTAssertTrue(titleFields.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(titleFields.count, 1)
        let scrim = detailScrim()
        XCTAssertTrue(scrim.waitForExistence(timeout: 3), "Search detail should open as a right slide-in panel with scrim")
        let windowWidth = app.windows.firstMatch.frame.width
        XCTAssertGreaterThan(titleFields.firstMatch.frame.minX, windowWidth * 0.5, "Search detail panel should sit on the right")
        shot("ipad-landscape-search-detail")

        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleFields.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "Closing detail returns to full-width search results")
        XCTAssertTrue(result.isHittable)
    }

    @MainActor
    func testIPadUnconfirmedDateDraftSurvivesRotationAndSidebarToggle() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskA.waitForExistence(timeout: 5), app.debugDescription)
        taskA.tap()

        let dateButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '設定日期與時間：'")).firstMatch
        XCTAssertTrue(dateButton.waitForExistence(timeout: 3), app.debugDescription)
        dateButton.tap()

        let confirmBtn = app.buttons["確定"]
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3), app.debugDescription)

        // Mutate the date panel draft (repeat -> 每天) without confirming.
        let repeatMenu = app.buttons.matching(NSPredicate(format: "label CONTAINS '重複'")).firstMatch
        XCTAssertTrue(repeatMenu.waitForExistence(timeout: 3), app.debugDescription)
        repeatMenu.tap()
        let dailyOption = app.buttons["每天"]
        XCTAssertTrue(dailyOption.waitForExistence(timeout: 3), app.debugDescription)
        dailyOption.tap()

        let draftDailyRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '重複' AND label CONTAINS '每天'")).firstMatch
        XCTAssertTrue(draftDailyRow.waitForExistence(timeout: 3), app.debugDescription)

        // Rotate to portrait (panel widens from ~420pt to ~560pt): DatePanel and draft must survive.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3), "DatePanel must survive rotating to portrait")
        XCTAssertTrue(draftDailyRow.exists, "Unconfirmed date draft must survive rotating to portrait")

        // Rotate back to landscape: DatePanel and draft still intact, and cancelling closes cleanly.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3))
        XCTAssertTrue(draftDailyRow.exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["taskTitleField"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testIPadUnsavedTitleAndDescriptionSurviveRotationSidebarTabAndClose() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let taskA = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskA.waitForExistence(timeout: 5), app.debugDescription)
        taskA.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        let contentField = app.descendants(matching: .any)["taskContentField"]
        let saveBtn = app.buttons["儲存"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(contentField.waitForExistence(timeout: 3), app.debugDescription)

        // Edit title and description without tapping 儲存.
        titleField.tap()
        titleField.typeText(" [草稿標題]")
        contentField.tap()
        contentField.typeText(" [草稿描述]")
        XCTAssertTrue(saveBtn.waitForExistence(timeout: 3), "Unsaved edits should reveal 儲存 pill")
        XCTAssertTrue(saveBtn.isEnabled, "Unsaved edits should mark detail dirty")

        // Rotate to portrait: same detail instance keeps both unsaved drafts.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(((titleField.value as? String) ?? "").contains("[草稿標題]"))
        XCTAssertTrue(((contentField.value as? String) ?? "").contains("[草稿描述]"))

        // Rotate back to landscape: same detail instance keeps both unsaved drafts.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        XCTAssertTrue(((titleField.value as? String) ?? "").contains("[草稿標題]"))
        XCTAssertTrue(((contentField.value as? String) ?? "").contains("[草稿描述]"))

        // Switch tab to Calendar and return to Tasks: text must be preserved.
        app.buttons["rail.calendar"].tap()
        XCTAssertTrue(app.buttons["calendarMode"].waitForExistence(timeout: 3))
        app.buttons["rail.tasks"].tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(((titleField.value as? String) ?? "").contains("[草稿標題]"))
        XCTAssertTrue(((contentField.value as? String) ?? "").contains("[草稿描述]"))

        // Edit again right before closing with × (without tapping 儲存) and verify persistence.
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
        titleField.typeText(" [關前]")
        contentField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
        contentField.typeText(" [描述2]")
        let closeBtn = app.buttons["taskDetailClose"]
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 3))
        closeBtn.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))

        let savedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報' AND label CONTAINS '[關前]'")).element(boundBy: 1)
        XCTAssertTrue(savedRow.waitForExistence(timeout: 4), app.debugDescription)
        savedRow.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        let persistedTitle = (titleField.value as? String) ?? ""
        let persistedContent = (contentField.value as? String) ?? ""
        XCTAssertTrue(persistedTitle.contains("[草稿標題]"), "Expected saved title to keep initial draft, got: \(persistedTitle)")
        XCTAssertTrue(persistedTitle.contains("[關前]"), "Expected closing with × to auto-save title edit, got: \(persistedTitle)")
        XCTAssertTrue(persistedContent.contains("[草稿描述]"), "Expected saved description to keep initial draft, got: \(persistedContent)")
        XCTAssertTrue(persistedContent.contains("[描述2]"), "Expected closing with × to auto-save description edit, got: \(persistedContent)")
    }

    @MainActor
    func testIPadMonthCalendarLayoutSelectionInspectorAndDenseOverflow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        XCTAssertTrue(app.buttons["完成：去全聯買菜"].waitForExistence(timeout: 5), app.debugDescription)

        // Add 4 extra tasks on today (already has 6 demo tasks) so today is guaranteed
        // to show many bars + "+N" regardless of 5-week vs 6-week month or screen height.
        app.typeKey("n", modifierFlags: .command)
        let composer = app.descendants(matching: .any)["composerTitle"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3), app.debugDescription)
        for idx in 1...4 {
            composer.tap()
            composer.typeText("月曆密集測試 \(idx)")
            app.buttons["新增"].tap()
        }
        app.typeKey(.escape, modifierFlags: [])
        _ = composer.waitForNonExistence(timeout: 2)
        if composer.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.08)).tap()
            XCTAssertTrue(composer.waitForNonExistence(timeout: 3))
        }

        // Switch to Calendar -> 月 mode.
        app.buttons["rail.calendar"].tap()
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3), app.debugDescription)
        modeButton.tap()
        XCTAssertTrue(app.buttons["月"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["月"].tap()

        // Verify iPad month header & single-char centered weekday headers.
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.staticTexts["週一"].exists, "iPad month must not use Mac weekday labels")
        let todayBtn = app.buttons["calendarToday"]
        XCTAssertTrue(todayBtn.exists, "iPad calendar header must show a visible 今天 button")
        XCTAssertTrue(app.buttons["calendarFilterToggle"].exists)
        XCTAssertTrue(app.buttons["calendarTitle"].exists)

        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let year = comps.year!
        let month = comps.month!
        let todayDay = comps.day!
        let todayStr = String(format: "%04d-%02d-%02d", year, month, todayDay)
        let otherDay = todayDay == 15 ? 14 : 15
        let otherDayStr = String(format: "%04d-%02d-%02d", year, month, otherDay)

        // Dense day shows many bars plus inline "+N" overflow pill.
        let overflowBtn = app.buttons["monthOverflow.\(todayStr)"]
        XCTAssertTrue(overflowBtn.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(overflowBtn.label.contains("還有"), "Overflow pill should announce hidden count: \(overflowBtn.label)")
        shot("ipad-landscape-calendar-month-dense")

        // Tapping another day selects it in place and stays in Month view.
        let otherCell = app.buttons["monthDay.\(otherDayStr)"]
        XCTAssertTrue(otherCell.waitForExistence(timeout: 3), app.debugDescription)
        otherCell.tap()
        XCTAssertTrue(app.staticTexts["一"].exists, "Tapping a day cell must stay in Month view")
        XCTAssertTrue(modeButton.label.contains("月"), "Expected Month mode after tapping day, got: \(modeButton.label)")
        XCTAssertTrue(otherCell.isSelected, "Tapped day cell should become selected")
        shot("ipad-landscape-calendar-month-selected")

        // Tapping 今天 moves selection back to today while staying in Month view.
        todayBtn.tap()
        let todayCell = app.buttons["monthDay.\(todayStr)"]
        XCTAssertTrue(todayCell.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(todayCell.isSelected, "Tapping 今天 should re-select today")
        XCTAssertTrue(modeButton.label.contains("月"))

        // Tapping an event bar opens the shared right slide-in detail panel over the full-width Month grid.
        // 花蓮小旅行 is multi-day so LanePacker always places it in lane 0 regardless of single-day density.
        let matchingBars = app.buttons.matching(NSPredicate(format: "label CONTAINS '花蓮小旅行'"))
        XCTAssertTrue(matchingBars.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        let eventBar = matchingBars.count > 1 && matchingBars.element(boundBy: 1).frame.width > matchingBars.element(boundBy: 0).frame.width
            ? matchingBars.element(boundBy: 1)
            : matchingBars.firstMatch
        eventBar.tap()
        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["展開為全屏"].exists, "Calendar event on iPad regular must open slide-in detail, not form sheet")
        let closeBtn = app.buttons["taskDetailClose"]
        XCTAssertTrue(closeBtn.exists, "Calendar slide-in detail must expose a visible close button")
        let windowWidth = app.windows.firstMatch.frame.width
        XCTAssertGreaterThan(titleField.frame.minX, windowWidth * 0.5, "Slide-in detail should open on the right side")
        XCTAssertTrue(detailScrim().waitForExistence(timeout: 3), "Calendar slide-in detail should show dimmed scrim on the left")
        shot("ipad-landscape-calendar-month-inspector")

        closeBtn.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Closing slide-in detail should dismiss panel")
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3))

        // Tapping "+N" opens Day view with a clear way back to Month view.
        XCTAssertTrue(overflowBtn.waitForExistence(timeout: 3), app.debugDescription)
        overflowBtn.tap()
        let backToMonth = app.buttons["calendarBackToMonth"]
        XCTAssertTrue(backToMonth.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(modeButton.label.contains("日"), "Tapping +N should open Day view, got: \(modeButton.label)")
        backToMonth.tap()
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(modeButton.label.contains("月"), "Back button should return to Month view")

        // Portrait dense month check.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["一"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-portrait-calendar-month-dense")
    }

    @MainActor
    func testIPadCollapsedCalendarHidesWeeksAtEitherEndOfMonth() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)
        app.buttons["rail.calendar"].tap()
        let collapse = app.buttons["calendarCollapseToggle"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 4), app.debugDescription)

        let month = Calendar.current.component(.month, from: Date())
        func cell(_ day: Int) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(month) 月 \(day) 日")).firstMatch
        }
        for (selected, hidden) in [(1, 28), (28, 1)] {
            let selectedCell = cell(selected)
            let hiddenCell = cell(hidden)
            XCTAssertTrue(selectedCell.waitForExistence(timeout: 3), app.debugDescription)
            XCTAssertTrue(hiddenCell.exists, app.debugDescription)
            selectedCell.tap()
            collapse.tap()
            XCTAssertTrue(app.buttons["展開整個月份"].waitForExistence(timeout: 3), app.debugDescription)
            XCTAssertTrue(selectedCell.exists)
            XCTAssertTrue(hiddenCell.waitForNonExistence(timeout: 3), "Collapsed week must not contain day \(hidden): \(app.debugDescription)")
            shot("ipad-collapse-selected-\(selected)")
            app.buttons["展開整個月份"].tap()
            XCTAssertTrue(hiddenCell.waitForExistence(timeout: 3), app.debugDescription)
        }
    }

    @MainActor
    func testIPadCalendarListCollapseAndOtherModes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        // Open Calendar (default mode on iPad is 清單: full-width mini-month + flat agenda below).
        app.buttons["rail.calendar"].tap()
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(modeButton.label.contains("清單"), "Expected default list mode on iPad, got: \(modeButton.label)")

        let windowWidth = app.windows.firstMatch.frame.width
        let satHeader = app.staticTexts["六"].firstMatch
        XCTAssertTrue(satHeader.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertGreaterThan(satHeader.frame.minX, windowWidth * 0.7, "Mini-month should span full width, not a 360pt side column")

        let collapseBtn = app.buttons["calendarCollapseToggle"]
        XCTAssertTrue(collapseBtn.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(collapseBtn.label, "收合成單週")
        XCTAssertGreaterThanOrEqual(collapseBtn.frame.height, 43.5, "Collapse control should provide a 44pt hit area")

        let agendaRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報' AND NOT (label BEGINSWITH '完成：')")).firstMatch
        XCTAssertTrue(agendaRow.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertGreaterThan(agendaRow.frame.minY, collapseBtn.frame.maxY - 2, "Agenda should sit below the mini-month, not side-by-side")
        XCTAssertGreaterThan(agendaRow.frame.width, windowWidth * 0.7, "Flat agenda rows should span full width")
        shot("ipad-landscape-calendar-list")

        // Collapse mini-month to the selected week via the visible 44pt control.
        let comps = Calendar.current.dateComponents([.month, .day], from: Date())
        let farDay = comps.day! <= 14 ? 28 : 1
        let farDayPrefix = "\(comps.month!) 月 \(farDay) 日"
        let farDayCell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", farDayPrefix)).firstMatch
        XCTAssertTrue(farDayCell.exists, "Expected day \(farDay) to be visible while month is expanded")

        collapseBtn.tap()
        XCTAssertTrue(app.buttons["展開整個月份"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(farDayCell.exists, "Hidden weeks must be removed from accessibility when collapsed to one week")
        shot("ipad-landscape-calendar-list-collapsed")

        // Portrait collapsed & expanded.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["展開整個月份"].waitForExistence(timeout: 3), app.debugDescription)
        shot("ipad-portrait-calendar-list-collapsed")

        app.buttons["展開整個月份"].tap()
        XCTAssertTrue(app.buttons["收合成單週"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(farDayCell.waitForExistence(timeout: 3), "Expanding month should restore hidden week days")
        shot("ipad-portrait-calendar-list")

        // Landscape other modes: week agenda, 3-day, day, year (time-of-day independent).
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3), app.debugDescription)

        // Week time grid + week agenda 2x4.
        modeButton.tap()
        XCTAssertTrue(app.buttons["週"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["週"].tap()
        let hhmmGutter = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ':00'")).firstMatch
        XCTAssertTrue(hhmmGutter.waitForExistence(timeout: 4), "iPad TimeGrid should display HH:00 gutter labels")

        let weekLayoutToggle = app.buttons["weekLayoutToggle"]
        XCTAssertTrue(weekLayoutToggle.waitForExistence(timeout: 3), app.debugDescription)
        weekLayoutToggle.tap()
        XCTAssertTrue(app.otherElements["weekAgenda"].waitForExistence(timeout: 4), app.debugDescription)

        // Fill Saturday's cell (bottom-right, directly above the iPad FAB) so it overflows
        // and verify its bottom-most +N control stays visible, above the FAB, and tappable.
        let now = Date()
        let cal = Calendar.current
        let daysUntilSat = 7 - cal.component(.weekday, from: now)
        let satDate = cal.date(byAdding: .day, value: daysUntilSat, to: now)!
        let satComps = cal.dateComponents([.year, .month, .day], from: satDate)
        let satStr = String(format: "%04d-%02d-%02d", satComps.year!, satComps.month!, satComps.day!)
        let satMiniBtn = app.buttons["weekAgendaMini-\(satStr)"]
        XCTAssertTrue(satMiniBtn.waitForExistence(timeout: 3), app.debugDescription)
        satMiniBtn.tap()

        let fab = app.buttons["新增任務"]
        XCTAssertTrue(fab.waitForExistence(timeout: 3), app.debugDescription)
        fab.tap()
        let composer = app.descendants(matching: .any)["composerTitle"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3), app.debugDescription)
        for idx in 1...6 {
            composer.tap()
            composer.typeText("週六排程 \(idx)")
            app.buttons["新增"].tap()
        }
        app.typeKey(.escape, modifierFlags: [])
        _ = composer.waitForNonExistence(timeout: 2)
        if composer.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.08)).tap()
            XCTAssertTrue(composer.waitForNonExistence(timeout: 3))
        }

        let satMore = app.buttons["weekAgendaMore-\(satStr)"]
        XCTAssertTrue(satMore.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(satMore.isHittable, "Saturday's +N button must be hittable above the FAB")
        XCTAssertLessThanOrEqual(
            satMore.frame.maxY,
            fab.frame.minY + 1,
            "Saturday's bottom item/overflow (\(satMore.frame.maxY)) must not be covered by FAB (\(fab.frame.minY))"
        )
        shot("ipad-landscape-calendar-week-agenda")

        // Tapping Saturday's +N opens Day view, proving the FAB does not intercept it.
        satMore.tap()
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(modeButton.label.contains("日"), "Tapping Saturday +N should open Day view, got: \(modeButton.label)")

        // Return to Week and toggle back to time grid.
        modeButton.tap()
        XCTAssertTrue(app.buttons["週"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["週"].tap()
        XCTAssertTrue(weekLayoutToggle.waitForExistence(timeout: 3), app.debugDescription)
        weekLayoutToggle.tap()
        XCTAssertTrue(hhmmGutter.waitForExistence(timeout: 4), app.debugDescription)
        app.buttons["calendarToday"].tap()

        // 3-day.
        modeButton.tap()
        XCTAssertTrue(app.buttons["3日"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["3日"].tap()
        XCTAssertTrue(hhmmGutter.waitForExistence(timeout: 4), app.debugDescription)
        shot("ipad-landscape-calendar-3day")

        // Day.
        modeButton.tap()
        XCTAssertTrue(app.buttons["日"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["日"].tap()
        XCTAssertTrue(hhmmGutter.waitForExistence(timeout: 4), app.debugDescription)
        shot("ipad-landscape-calendar-day")

        // Year (4-column mini months with weekday headers on regular width).
        modeButton.tap()
        XCTAssertTrue(app.buttons["年"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["年"].tap()
        let janTitle = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 月'")).firstMatch
        XCTAssertTrue(janTitle.waitForExistence(timeout: 4), app.debugDescription)
        shot("ipad-landscape-calendar-year")

        // Year -> swipe to next year -> switch to collapsed list mode: selected aligns with shownMonth.
        modeButton.tap()
        XCTAssertTrue(app.buttons["清單"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["清單"].tap()
        XCTAssertTrue(collapseBtn.waitForExistence(timeout: 3), app.debugDescription)
        collapseBtn.tap()
        XCTAssertTrue(app.buttons["展開整個月份"].waitForExistence(timeout: 3), app.debugDescription)

        modeButton.tap()
        XCTAssertTrue(app.buttons["年"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["年"].tap()
        XCTAssertTrue(janTitle.waitForExistence(timeout: 4), app.debugDescription)

        let nextYear = cal.component(.year, from: now) + 1
        let startDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let endDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        startDrag.press(forDuration: 0.05, thenDragTo: endDrag)
        let titleBtn = app.buttons["calendarTitle"]
        let nextYearPred = NSPredicate(format: "label CONTAINS %@", "\(nextYear) 年")
        expectation(for: nextYearPred, evaluatedWith: titleBtn)
        waitForExpectations(timeout: 4)

        modeButton.tap()
        XCTAssertTrue(app.buttons["清單"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["清單"].tap()
        XCTAssertTrue(app.buttons["展開整個月份"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(titleBtn.label.contains("\(nextYear) 年"), "List mode should stay on \(nextYear), got: \(titleBtn.label)")
        let firstOfMonthPrefix = "\(comps.month!) 月 1 日"
        let firstOfMonthCell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", firstOfMonthPrefix)).firstMatch
        XCTAssertTrue(firstOfMonthCell.waitForExistence(timeout: 3), "Collapsed list week should contain aligned day 1 of shown month")
        XCTAssertTrue(firstOfMonthCell.isSelected, "Aligned day 1 should be selected in collapsed list mode")
        let alignedAgendaHeading = app.staticTexts["\(comps.month!)月1日"]
        XCTAssertTrue(alignedAgendaHeading.waitForExistence(timeout: 3), "Agenda heading should match aligned day 1, not previous year's day")
    }

    @MainActor
    func testIPadPanelSwipeCoordinateSpaceAndDisabledWhileEditingOrOnSubpages() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        let window = app.windows.firstMatch
        let windowFrame = window.frame
        let gentleVelocity = XCUIGestureVelocity(80)

        // 1. Left slide-in sidebar (280pt): a slow 50pt left drag held at rest (< 35% = 98pt)
        //    stays open; a slow 155pt left drag held at rest (> 35% = 98pt, zero flick velocity)
        //    dismisses cleanly in global coordinates.
        openSidebar()
        let inboxRow = sidebarSmartButton("inbox")
        XCTAssertTrue(inboxRow.waitForExistence(timeout: 3), app.debugDescription)
        let listsHeader = app.staticTexts["清單"].firstMatch
        XCTAssertTrue(listsHeader.waitForExistence(timeout: 3), app.debugDescription)
        let sidebarMidY = listsHeader.frame.midY
        let sidebarStartX = inboxRow.frame.midX + 40

        let sidebarShortStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: sidebarStartX, dy: sidebarMidY))
        let sidebarShortEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: sidebarStartX - 50, dy: sidebarMidY))
        sidebarShortStart.press(forDuration: 0.05, thenDragTo: sidebarShortEnd, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(inboxRow.waitForExistence(timeout: 2), "Short slow drag (< 35%) should snap sidebar back open")

        let sidebarDismissEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: sidebarStartX - 155, dy: sidebarMidY))
        sidebarShortStart.press(forDuration: 0.05, thenDragTo: sidebarDismissEnd, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(inboxRow.waitForNonExistence(timeout: 3), "Slow drag past 35% of 280pt sidebar must dismiss cleanly")

        // 2. Right slide-in detail (420pt in landscape): slow 80pt right drag held at rest
        //    (< 35% = 147pt) stays open; slow 210pt right drag held at rest (> 35% = 147pt)
        //    dismisses cleanly in global coordinates.
        let taskRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(taskRow.waitForExistence(timeout: 4), app.debugDescription)
        taskRow.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        let panelStartX = titleField.frame.minX + 24
        let panelMidY = windowFrame.height * 0.55

        let detailShortStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: panelStartX, dy: panelMidY))
        let detailShortEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: panelStartX + 80, dy: panelMidY))
        detailShortStart.press(forDuration: 0.05, thenDragTo: detailShortEnd, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(titleField.exists, "Short slow drag (< 35% of 420pt) should keep detail panel open")

        let detailDismissEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: panelStartX + 210, dy: panelMidY))
        detailShortStart.press(forDuration: 0.05, thenDragTo: detailDismissEnd, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "Slow drag past 35% of 420pt detail panel must dismiss cleanly")

        // 3. While editing text (focused field), right-swipe dismiss is disabled before recognition.
        XCTAssertTrue(taskRow.waitForExistence(timeout: 3), app.debugDescription)
        taskRow.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        titleField.tap()
        let textDragStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: titleField.frame.minX + 12, dy: titleField.frame.midY))
        let textDragEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: titleField.frame.maxX - 12, dy: titleField.frame.midY))
        textDragStart.press(forDuration: 0.05, thenDragTo: textDragEnd)
        XCTAssertTrue(titleField.exists, "Horizontal drag while title field is focused must not dismiss detail panel")

        // 4. On DatePanel subpage, right-swipe dismiss is disabled before recognition.
        let dateButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '設定日期與時間：'")).firstMatch
        XCTAssertTrue(dateButton.waitForExistence(timeout: 3), app.debugDescription)
        dateButton.tap()
        let confirmBtn = app.buttons["確定"]
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3), app.debugDescription)

        let subpageSwipeStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: windowFrame.width * 0.68, dy: windowFrame.height * 0.5))
        let subpageSwipeEnd = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: windowFrame.width * 0.98, dy: windowFrame.height * 0.5))
        subpageSwipeStart.press(forDuration: 0.05, thenDragTo: subpageSwipeEnd)
        XCTAssertTrue(confirmBtn.exists, "Swiping right on DatePanel must not dismiss detail panel")

        // 5. On TimeBlockEditor subpage, right-swipe is disabled and dragging handles adjusts time cleanly.
        let durationTab = app.buttons["durationTab"]
        XCTAssertTrue(durationTab.waitForExistence(timeout: 3), app.debugDescription)
        durationTab.tap()
        let allDayToggle = app.switches["allDayToggle"]
        if allDayToggle.waitForExistence(timeout: 2), (allDayToggle.value as? String) == "1" {
            allDayToggle.tap()
        }
        let openTimelineBtn = app.buttons["在時間軸上拖曳調整"]
        XCTAssertTrue(openTimelineBtn.waitForExistence(timeout: 3), app.debugDescription)
        openTimelineBtn.tap()

        let endHandle = app.descendants(matching: .any).matching(NSPredicate(format: "label == '拖曳調整結束時間'")).firstMatch
        XCTAssertTrue(endHandle.waitForExistence(timeout: 4), app.debugDescription)
        let beforeEndTime = (endHandle.value as? String) ?? ""
        XCTAssertFalse(beforeEndTime.isEmpty, "Expected TimeBlockEditor end handle to report a time value")

        subpageSwipeStart.press(forDuration: 0.05, thenDragTo: subpageSwipeEnd)
        XCTAssertTrue(endHandle.exists, "Swiping right on TimeBlockEditor must not dismiss detail panel")

        let handleStart = endHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let handleEnd = handleStart.withOffset(CGVector(dx: 0, dy: 60))
        handleStart.press(forDuration: 0.05, thenDragTo: handleEnd)
        let afterEndTime = (endHandle.value as? String) ?? ""
        XCTAssertNotEqual(afterEndTime, beforeEndTime, "Dragging TimeBlockEditor end handle should adjust end time (was \(beforeEndTime))")

        // Return cleanly to detail and close.
        app.buttons["取消"].tap()
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 3))
        app.buttons["取消"].tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testIPadScrimIsolatesSearchAndCalendarAccessibilityAndSearchFocus() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        // 1. Search tab: opening slide-in detail drops search focus, isolates background
        //    controls from VoiceOver/accessibility, and preserves query + results on close.
        app.buttons["rail.search"].tap()
        let searchField = app.textFields["搜尋任務、描述、標籤、子任務"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), app.debugDescription)
        searchField.tap()
        searchField.typeText("簡報")

        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報'")).element(boundBy: 1)
        XCTAssertTrue(result.waitForExistence(timeout: 4), app.debugDescription)
        result.tap()

        let titleField = app.descendants(matching: .any)["taskTitleField"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(detailScrim().waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 2), "Background search field must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["只看未完成"].exists, "Background search filter chip must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["全部"].exists, "Background search filter chip must be hidden from VoiceOver behind scrim")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Opening detail panel must dismiss background search keyboard focus")
        XCTAssertTrue(app.buttons["rail.tasks"].exists, "Icon rail beside the workspace should remain accessible while detail panel is open")

        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "Closing detail restores search field")
        XCTAssertEqual(searchField.value as? String, "簡報", "Closing detail must preserve search query")
        XCTAssertTrue(result.waitForExistence(timeout: 3) && result.isHittable, "Closing detail must preserve search results")

        // 2. Calendar tab (清單 mode with CalendarDateGrid): opening detail hides header and
        //    CalendarDateGrid day cells from VoiceOver behind the scrim.
        app.buttons["rail.calendar"].tap()
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 4), app.debugDescription)
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let todayPrefix = "\(comps.month!) 月 \(comps.day!) 日"
        let todayDateGridCell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", todayPrefix)).firstMatch
        XCTAssertTrue(todayDateGridCell.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["calendarCollapseToggle"].exists)

        let agendaRow = app.buttons.matching(NSPredicate(format: "label CONTAINS '準備週一產品會議簡報' AND NOT (label BEGINSWITH '完成：')")).firstMatch
        XCTAssertTrue(agendaRow.waitForExistence(timeout: 4), app.debugDescription)
        agendaRow.tap()

        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(detailScrim().waitForExistence(timeout: 3))
        XCTAssertTrue(modeButton.waitForNonExistence(timeout: 2), "Calendar mode button must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["calendarToday"].exists, "Calendar today button must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["calendarCollapseToggle"].exists, "Calendar collapse control must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")
        XCTAssertFalse(todayDateGridCell.exists, "CalendarDateGrid day cells must be hidden from VoiceOver behind scrim\n\(app.debugDescription)")

        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))
        XCTAssertTrue(modeButton.waitForExistence(timeout: 3))
        XCTAssertTrue(todayDateGridCell.waitForExistence(timeout: 3))

        // 3. Calendar tab (月 mode): opening detail hides month grid cells behind the scrim too.
        modeButton.tap()
        XCTAssertTrue(app.buttons["月"].waitForExistence(timeout: 3))
        app.buttons["月"].tap()
        let todayStr = String(format: "%04d-%02d-%02d", comps.year!, comps.month!, comps.day!)
        let monthTodayCell = app.buttons["monthDay.\(todayStr)"]
        XCTAssertTrue(monthTodayCell.waitForExistence(timeout: 3), app.debugDescription)

        let matchingBars = app.buttons.matching(NSPredicate(format: "label CONTAINS '花蓮小旅行'"))
        XCTAssertTrue(matchingBars.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
        let eventBar = matchingBars.count > 1 && matchingBars.element(boundBy: 1).frame.width > matchingBars.element(boundBy: 0).frame.width
            ? matchingBars.element(boundBy: 1)
            : matchingBars.firstMatch
        eventBar.tap()

        XCTAssertTrue(titleField.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(modeButton.waitForNonExistence(timeout: 2))
        XCTAssertFalse(monthTodayCell.exists, "Month day cells must be hidden from VoiceOver behind scrim")
        app.buttons["taskDetailClose"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3))
        XCTAssertTrue(monthTodayCell.waitForExistence(timeout: 3))
    }

    @MainActor
    func testIPadCalendarArrangeDragAndPinch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        // Compute a deterministic future month (next month) and its second-week Monday & Tuesday
        // so the test never depends on the current time of day or current week's busyness.
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let todayComps = cal.dateComponents([.year, .month], from: now)
        let firstOfThisMonth = cal.date(from: DateComponents(year: todayComps.year!, month: todayComps.month!, day: 1))!
        let firstOfNextMonth = cal.date(byAdding: .month, value: 1, to: firstOfThisMonth)!
        var targetMonday = cal.date(byAdding: .day, value: 7, to: firstOfNextMonth)!
        while cal.component(.weekday, from: targetMonday) != 2 { // 2 = Monday
            targetMonday = cal.date(byAdding: .day, value: 1, to: targetMonday)!
        }
        let targetTuesday = cal.date(byAdding: .day, value: 1, to: targetMonday)!

        func ymd(_ date: Date) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
        let mondayStr = ymd(targetMonday)
        let tuesdayStr = ymd(targetTuesday)

        // 1. Switch to Calendar -> 月 mode and swipe left once to next month.
        app.buttons["rail.calendar"].tap()
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 4), app.debugDescription)
        modeButton.tap()
        let monthOption = app.buttons["月"]
        XCTAssertTrue(monthOption.waitForExistence(timeout: 3), app.debugDescription)
        monthOption.tap()

        let window = app.windows.firstMatch
        let swipeRight = window.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.55))
        let swipeLeft = window.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.55))
        swipeRight.press(forDuration: 0.05, thenDragTo: swipeLeft)

        let mondayCell = app.buttons["monthDay.\(mondayStr)"].firstMatch
        XCTAssertTrue(mondayCell.waitForExistence(timeout: 4), "Expected next month's Monday cell \(mondayStr)\n\(app.debugDescription)")

        // 2. Open 「安排任務」 panel from iPad calendar top bar.
        let arrangeButton = app.buttons["calendarArrange"]
        XCTAssertTrue(arrangeButton.waitForExistence(timeout: 3), app.debugDescription)
        arrangeButton.tap()

        let arrangePanel = app.otherElements["calendarArrangePanel"]
        XCTAssertTrue(arrangePanel.waitForExistence(timeout: 3), app.debugDescription)
        let coffeeRow = arrangePanel.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '買咖啡豆'")).firstMatch
        let okrRow = arrangePanel.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '整理 Q1 OKR 草稿'")).firstMatch
        XCTAssertTrue(coffeeRow.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(okrRow.waitForExistence(timeout: 3), app.debugDescription)
        shot("t3-ipad-arrange-month-open")

        // 3. Drag 「買咖啡豆」 onto next month's Monday cell -> all-day on that date.
        let coffeeStart = coffeeRow.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        let mondayDrop = mondayCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        coffeeStart.press(forDuration: 0.8, thenDragTo: mondayDrop, withVelocity: .slow, thenHoldForDuration: 0.2)

        XCTAssertTrue(coffeeRow.waitForNonExistence(timeout: 5), "Dropped task should disappear from 安排任務 panel\n\(app.debugDescription)")
        let coffeeOnMonth = app.buttons.matching(NSPredicate(format: "label CONTAINS '買咖啡豆'")).firstMatch
        XCTAssertTrue(coffeeOnMonth.waitForExistence(timeout: 4), "Dropped task should appear on month calendar\n\(app.debugDescription)")
        shot("t3-ipad-arrange-month-after-drop")

        // 4. Close the arrange panel via × and select that future Monday before pinching.
        let closeArrange = app.buttons["calendarArrangeClose"]
        XCTAssertTrue(closeArrange.waitForExistence(timeout: 3), app.debugDescription)
        closeArrange.tap()
        XCTAssertTrue(arrangePanel.waitForNonExistence(timeout: 3), app.debugDescription)

        // Tap the date-number strip: repeat previews (U9) can fill the cell centre and would open a task.
        mondayCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertFalse(app.buttons["taskDetailClose"].exists, "Selecting the day must not open a task\n\(app.debugDescription)")

        // 5. Pinch-out (spread) from Month -> Week (one step per gesture).
        window.pinch(withScale: 1.8, velocity: 1.5)

        let timeGridScroll = app.scrollViews["timeGridScroll"]
        XCTAssertTrue(timeGridScroll.waitForExistence(timeout: 4), "Pinch-out from month must enter week view\n\(app.debugDescription)")
        XCTAssertTrue(modeButton.label.contains("週"), "Expected mode button to reflect 週 after pinch-out, got: \(modeButton.label)")
        shot("t3-ipad-calendar-week-after-pinch")

        // 6. Pinch-out from Week -> Day, then pinch-in from Day -> Week (one step each).
        timeGridScroll.pinch(withScale: 1.8, velocity: 1.5)
        let dayPredicate = NSPredicate(format: "label CONTAINS '日'")
        let dayExpectation = expectation(for: dayPredicate, evaluatedWith: modeButton)
        wait(for: [dayExpectation], timeout: 4)
        XCTAssertTrue(timeGridScroll.waitForExistence(timeout: 3), app.debugDescription)

        timeGridScroll.pinch(withScale: 0.45, velocity: -1.5)
        let weekPredicate = NSPredicate(format: "label CONTAINS '週'")
        let weekExpectation = expectation(for: weekPredicate, evaluatedWith: modeButton)
        wait(for: [weekExpectation], timeout: 4)
        XCTAssertTrue(timeGridScroll.waitForExistence(timeout: 4), app.debugDescription)

        // 7. Re-open 「安排任務」 over Week view and drag 「整理 Q1 OKR 草稿」 onto Tuesday's time grid.
        arrangeButton.tap()
        XCTAssertTrue(arrangePanel.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(okrRow.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(coffeeRow.exists, "Already-scheduled task must stay out of 安排任務 panel")

        let tuesdayCol = app.descendants(matching: .any)["timeGridDay.\(tuesdayStr)"].firstMatch
        XCTAssertTrue(tuesdayCol.waitForExistence(timeout: 4), "Expected time grid column for \(tuesdayStr)\n\(app.debugDescription)")

        let okrStart = okrRow.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        let dropX = tuesdayCol.frame.midX
        let dropY = timeGridScroll.frame.minY + 180
        let slotDrop = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dropX, dy: dropY))
        okrStart.press(forDuration: 0.8, thenDragTo: slotDrop, withVelocity: .slow, thenHoldForDuration: 0.2)

        XCTAssertTrue(okrRow.waitForNonExistence(timeout: 5), "Dropped task should disappear from 安排任務 panel\n\(app.debugDescription)")
        let emptyLabel = app.staticTexts["calendarArrangeEmpty"]
        XCTAssertTrue(emptyLabel.waitForExistence(timeout: 4), "Panel should show empty state once all undated tasks are scheduled\n\(app.debugDescription)")
        let okrTimedBlock = app.buttons.matching(NSPredicate(format: "label CONTAINS '整理 Q1 OKR 草稿' AND label CONTAINS ':'")).firstMatch
        XCTAssertTrue(okrTimedBlock.waitForExistence(timeout: 4), "Dropped task should appear as a timed block on the week time grid\n\(app.debugDescription)")
        shot("t3-ipad-arrange-week-after-drop")

        // 8. Tapping 「安排任務」 button again toggles the panel closed.
        arrangeButton.tap()
        XCTAssertTrue(arrangePanel.waitForNonExistence(timeout: 3), app.debugDescription)

        // 9. Arrange panel uses the same outward swipe mechanics as sidebar/detail.
        //    A short drag returns it to its side-by-side position; a long slow drag closes it.
        arrangeButton.tap()
        XCTAssertTrue(arrangePanel.waitForExistence(timeout: 3))
        XCTAssertTrue(closeArrange.waitForExistence(timeout: 3))
        let arrangeStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: arrangePanel.frame.minX + 20, dy: closeArrange.frame.midY))
        let arrangeShort = arrangeStart.withOffset(CGVector(dx: 60, dy: 0))
        let arrangeLong = arrangeStart.withOffset(CGVector(dx: 150, dy: 0))
        let gentleVelocity = XCUIGestureVelocity(80)
        arrangeStart.press(forDuration: 0.05, thenDragTo: arrangeShort, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(arrangePanel.exists, "Short slow drag should return arrange panel to its original position")
        arrangeStart.press(forDuration: 0.05, thenDragTo: arrangeLong, withVelocity: gentleVelocity, thenHoldForDuration: 0.25)
        XCTAssertTrue(arrangePanel.waitForNonExistence(timeout: 3), "Long slow outward drag must dismiss arrange panel")
        XCTAssertTrue(timeGridScroll.exists, "Closing arrange panel leaves the calendar available")
    }

    /// The arrange panel sits beside the calendar, so Saturday (the rightmost column) stays a
    /// drop target in portrait month and landscape week.
    @MainActor
    func testIPadCalendarArrangeDropsOnRightmostColumn() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .portrait)

        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: Date())
        let firstOfNextMonth = cal.date(byAdding: .month, value: 1, to: cal.date(from: DateComponents(year: comps.year!, month: comps.month!, day: 1))!)!
        var saturday = cal.date(byAdding: .day, value: 7, to: firstOfNextMonth)!
        while cal.component(.weekday, from: saturday) != 7 { // 7 = Saturday
            saturday = cal.date(byAdding: .day, value: 1, to: saturday)!
        }
        let c = cal.dateComponents([.year, .month, .day], from: saturday)
        let saturdayStr = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)

        app.buttons["rail.calendar"].tap()
        let modeButton = app.buttons["calendarMode"]
        XCTAssertTrue(modeButton.waitForExistence(timeout: 4), app.debugDescription)
        modeButton.tap()
        let monthOption = app.buttons["月"]
        XCTAssertTrue(monthOption.waitForExistence(timeout: 3), app.debugDescription)
        monthOption.tap()

        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.55))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.55)))
        let saturdayCell = app.buttons["monthDay.\(saturdayStr)"].firstMatch
        XCTAssertTrue(saturdayCell.waitForExistence(timeout: 4), "Expected next month's Saturday \(saturdayStr)\n\(app.debugDescription)")

        app.buttons["calendarArrange"].tap()
        let arrangePanel = app.otherElements["calendarArrangePanel"]
        XCTAssertTrue(arrangePanel.waitForExistence(timeout: 3), app.debugDescription)
        let coffeeRow = arrangePanel.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '買咖啡豆'")).firstMatch
        let okrRow = arrangePanel.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '整理 Q1 OKR 草稿'")).firstMatch
        XCTAssertTrue(coffeeRow.waitForExistence(timeout: 4), app.debugDescription)
        // Wait out the slide-in before measuring.
        sleep(1)
        XCTAssertLessThanOrEqual(saturdayCell.frame.maxX, arrangePanel.frame.minX + 1, "Saturday cell must sit left of the arrange panel in portrait")
        XCTAssertTrue(saturdayCell.isHittable, app.debugDescription)
        shot("t3-ipad-arrange-portrait-month-open")

        coffeeRow.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).press(
            forDuration: 0.8,
            thenDragTo: saturdayCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )
        XCTAssertTrue(coffeeRow.waitForNonExistence(timeout: 5), "Dropped task should leave the panel\n\(app.debugDescription)")
        let coffeeOnMonth = app.buttons.matching(NSPredicate(format: "label CONTAINS '買咖啡豆'")).firstMatch
        XCTAssertTrue(coffeeOnMonth.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(saturdayCell.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: coffeeOnMonth.frame.midX, y: coffeeOnMonth.frame.midY)),
                      "Dropped task should land on Saturday \(saturdayStr): cell \(saturdayCell.frame), task \(coffeeOnMonth.frame)")
        shot("t3-ipad-arrange-portrait-month-saturday-drop")

        // Landscape week: Saturday's time-grid column must also be beside the panel.
        saturdayCell.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        modeButton.tap()
        let weekOption = app.buttons["週"]
        XCTAssertTrue(weekOption.waitForExistence(timeout: 3), app.debugDescription)
        weekOption.tap()
        let timeGridScroll = app.scrollViews["timeGridScroll"]
        XCTAssertTrue(timeGridScroll.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(arrangePanel.waitForExistence(timeout: 3), "Arrange panel should stay open across rotation and mode change\n\(app.debugDescription)")
        XCTAssertTrue(okrRow.waitForExistence(timeout: 4), app.debugDescription)
        let saturdayCol = app.descendants(matching: .any)["timeGridDay.\(saturdayStr)"].firstMatch
        XCTAssertTrue(saturdayCol.waitForExistence(timeout: 4), app.debugDescription)
        sleep(1)
        XCTAssertLessThanOrEqual(saturdayCol.frame.maxX, arrangePanel.frame.minX + 1, "Saturday column must sit left of the arrange panel in landscape")

        let slotDrop = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: saturdayCol.frame.midX, dy: timeGridScroll.frame.minY + 180))
        okrRow.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: slotDrop, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(okrRow.waitForNonExistence(timeout: 5), "Dropped task should leave the panel\n\(app.debugDescription)")
        let okrBlock = app.buttons.matching(NSPredicate(format: "label CONTAINS '整理 Q1 OKR 草稿' AND label CONTAINS ':'")).firstMatch
        XCTAssertTrue(okrBlock.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertGreaterThanOrEqual(okrBlock.frame.midX, saturdayCol.frame.minX, "Timed block should land in Saturday's column")
        XCTAssertLessThanOrEqual(okrBlock.frame.midX, saturdayCol.frame.maxX, "Timed block should land in Saturday's column")
        shot("t3-ipad-arrange-landscape-week-saturday-drop")
    }

    @MainActor
    func testIPadTaskRowSwipeActions() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        launchDemo(orientation: .landscapeLeft)

        func row(_ title: String) -> XCUIElement {
            app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@ AND NOT (label BEGINSWITH '完成：')", title)
            ).firstMatch
        }

        // 1. Right swipe reveals 完成 and completes the task.
        let groceries = row("去全聯買菜")
        XCTAssertTrue(groceries.waitForExistence(timeout: 5), app.debugDescription)
        let restingMinY = groceries.frame.minY
        let rightStart = groceries.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        rightStart.press(forDuration: 0.05, thenDragTo: rightStart.withOffset(CGVector(dx: 100, dy: 0)))
        let completeBtn = app.buttons["完成"]
        XCTAssertTrue(completeBtn.waitForExistence(timeout: 3), app.debugDescription)
        // Revealing the 46pt action buttons must not grow a single-line row and push it down.
        XCTAssertEqual(groceries.frame.minY, restingMinY, accuracy: 0.5, "Opening a swipe must not change the row height")
        shot("u8-ipad-swipe-complete")
        completeBtn.tap()
        XCTAssertTrue(groceries.waitForNonExistence(timeout: 5), app.debugDescription)

        // 2. Left swipe reveals 日期, 移到清單, 刪除.
        let dinner = row("晚餐：巷口火鍋")
        let gym = row("健身房 — 腿部訓練")
        XCTAssertTrue(dinner.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(gym.waitForExistence(timeout: 4), app.debugDescription)

        let dinnerLeftStart = dinner.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        dinnerLeftStart.press(forDuration: 0.05, thenDragTo: dinnerLeftStart.withOffset(CGVector(dx: -190, dy: 0)))
        XCTAssertTrue(app.buttons["日期"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["移到清單"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["刪除"].exists, app.debugDescription)
        shot("u8-ipad-swipe-actions")

        // 3. Swiping another row closes the first row (one open row at a time).
        let gymLeftStart = gym.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        gymLeftStart.press(forDuration: 0.05, thenDragTo: gymLeftStart.withOffset(CGVector(dx: -190, dy: 0)))
        XCTAssertTrue(app.buttons["日期"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(identifier: "刪除").count, 1, "Only one row may stay swiped open at a time")

        // 4. 日期 opens DatePanel cleanly.
        app.buttons["日期"].tap()
        let confirmDate = app.buttons["確定"]
        XCTAssertTrue(confirmDate.waitForExistence(timeout: 3), "日期 swipe action should open DatePanel")
        app.buttons["取消"].tap()
        XCTAssertTrue(confirmDate.waitForNonExistence(timeout: 3), app.debugDescription)

        // 5. 移到清單 moves task to 工作.
        let gymMoveStart = gym.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        gymMoveStart.press(forDuration: 0.05, thenDragTo: gymMoveStart.withOffset(CGVector(dx: -190, dy: 0)))
        let moveBtn = app.buttons["移到清單"]
        XCTAssertTrue(moveBtn.waitForExistence(timeout: 3), app.debugDescription)
        moveBtn.tap()
        let workChoice = app.buttons["工作"]
        XCTAssertTrue(workChoice.waitForExistence(timeout: 3), app.debugDescription)
        workChoice.tap()
        let movedToWork = NSPredicate(format: "label CONTAINS '工作'")
        let moveExp = XCTNSPredicateExpectation(predicate: movedToWork, object: gym)
        XCTAssertEqual(XCTWaiter.wait(for: [moveExp], timeout: 4), .completed, app.debugDescription)

        // 6. 刪除 with confirmation removes the task to trash.
        let dinnerDelStart = dinner.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        dinnerDelStart.press(forDuration: 0.05, thenDragTo: dinnerDelStart.withOffset(CGVector(dx: -70, dy: 0)))
        let deleteBtn = app.buttons["刪除"]
        XCTAssertTrue(deleteBtn.waitForExistence(timeout: 3), app.debugDescription)
        deleteBtn.tap()
        let confirmDelete = app.buttons["刪除任務"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 3), app.debugDescription)
        confirmDelete.tap()
        XCTAssertTrue(dinner.waitForNonExistence(timeout: 5), app.debugDescription)

        // 7. Trash disables swipe actions.
        openSidebar()
        let trashSidebar = sidebarSmartButton("trash")
        XCTAssertTrue(trashSidebar.waitForExistence(timeout: 3), app.debugDescription)
        trashSidebar.tap()
        let trashedDinner = row("晚餐：巷口火鍋")
        XCTAssertTrue(trashedDinner.waitForExistence(timeout: 4), app.debugDescription)
        let trashSwipeStart = trashedDinner.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        trashSwipeStart.press(forDuration: 0.05, thenDragTo: trashSwipeStart.withOffset(CGVector(dx: -160, dy: 0)))
        XCTAssertFalse(app.buttons["刪除"].waitForExistence(timeout: 1), "Swipe actions must be disabled in trash")
        shot("u8-ipad-swipe-trash-disabled")
    }

    private func assertSystemShareSheetPresented(context: String, file: StaticString = #filePath, line: UInt = #line) {
        let activityList = app.otherElements["ActivityListView"]
        let copyAction = app.buttons.matching(NSPredicate(format: "label == '拷貝' OR label == 'Copy'")).firstMatch
        let closeAction = app.buttons.matching(NSPredicate(format: "label == '關閉' OR label == 'Close'")).firstMatch
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if activityList.exists || copyAction.exists || closeAction.exists {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("Expected system share sheet (UIActivityViewController) for \(context)\n\(app.debugDescription)", file: file, line: line)
    }

    private func dismissSystemShareSheet() {
        let closeAction = app.buttons.matching(NSPredicate(format: "label == '關閉' OR label == 'Close'")).firstMatch
        if closeAction.exists {
            closeAction.tap()
        } else if app.otherElements["PopoverDismissRegion"].exists {
            app.otherElements["PopoverDismissRegion"].tap()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }
        let activityList = app.otherElements["ActivityListView"]
        XCTAssertTrue(activityList.waitForNonExistence(timeout: 4), app.debugDescription)
    }
}
