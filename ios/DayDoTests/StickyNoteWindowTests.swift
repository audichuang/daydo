import UIKit
import XCTest
@testable import DayDo
import DayDoCore

@MainActor
final class StickyNoteWindowTests: XCTestCase {
    // MARK: - StickyNoteWindowRouter

    func testOpenStickyNoteOpensWindowWithStickyNoteIDAndTaskValueOnMac() {
        let router = StickyNoteWindowRouter()

        let action = router.actionForOpeningStickyNote(
            taskId: "task-1",
            isMac: true,
            isSignedIn: true
        )

        XCTAssertEqual(action, .openWindow(id: DayDoWindowID.stickyNote, value: "task-1"))
    }

    func testOpenStickyNoteIgnoredOffMacOrSignedOutOrEmptyTaskId() {
        let router = StickyNoteWindowRouter()

        XCTAssertEqual(
            router.actionForOpeningStickyNote(taskId: "task-1", isMac: false, isSignedIn: true),
            .ignore
        )
        XCTAssertEqual(
            router.actionForOpeningStickyNote(taskId: "task-1", isMac: true, isSignedIn: false),
            .ignore
        )
        XCTAssertEqual(
            router.actionForOpeningStickyNote(taskId: "", isMac: true, isSignedIn: true),
            .ignore
        )
    }

    func testOpenStickyNoteDeduplicatesWhenSceneAlreadyOpen() {
        var router = StickyNoteWindowRouter()
        router.registerStickyNote(taskId: "task-1", sessionID: "scene-sticky-1")

        let duplicate = router.actionForOpeningStickyNote(
            taskId: "task-1",
            isMac: true,
            isSignedIn: true,
            connectedSessionIDs: ["scene-main", "scene-sticky-1"]
        )
        XCTAssertEqual(duplicate, .activateScene(sessionID: "scene-sticky-1"))

        let differentTask = router.actionForOpeningStickyNote(
            taskId: "task-2",
            isMac: true,
            isSignedIn: true,
            connectedSessionIDs: ["scene-main", "scene-sticky-1"]
        )
        XCTAssertEqual(differentTask, .openWindow(id: DayDoWindowID.stickyNote, value: "task-2"))
    }

    func testOpenStickyNoteReopensAfterSceneDisconnected() {
        var router = StickyNoteWindowRouter()
        router.registerStickyNote(taskId: "task-1", sessionID: "scene-sticky-1")

        // Stale session no longer connected: opens a fresh sticky note window.
        let whenDisconnected = router.actionForOpeningStickyNote(
            taskId: "task-1",
            isMac: true,
            isSignedIn: true,
            connectedSessionIDs: ["scene-main"]
        )
        XCTAssertEqual(whenDisconnected, .openWindow(id: DayDoWindowID.stickyNote, value: "task-1"))

        router.unregisterScene("scene-sticky-1")
        XCTAssertFalse(router.isStickyNoteScene("scene-sticky-1"))
        XCTAssertEqual(
            router.actionForOpeningStickyNote(taskId: "task-1", isMac: true, isSignedIn: true),
            .openWindow(id: DayDoWindowID.stickyNote, value: "task-1")
        )
    }

    func testSinglePrimaryMainWindowConstraintRejectsDuplicateMainScene() {
        var router = StickyNoteWindowRouter()
        XCTAssertEqual(
            router.registerMainScene("scene-main-1", connectedSessionIDs: ["scene-main-1"]),
            .accepted
        )
        XCTAssertEqual(router.primaryMainSceneID, "scene-main-1")

        // Re-registering the same primary scene stays accepted.
        XCTAssertEqual(
            router.registerMainScene("scene-main-1", connectedSessionIDs: ["scene-main-1"]),
            .accepted
        )

        // Registering a second live main scene is rejected as duplicate so two RootViews never coexist.
        XCTAssertEqual(
            router.registerMainScene("scene-main-2", connectedSessionIDs: ["scene-main-1", "scene-main-2"]),
            .duplicate(existingPrimaryID: "scene-main-1")
        )
        XCTAssertEqual(router.primaryMainSceneID, "scene-main-1")

        // Once the first main scene is gone, a new main scene is accepted.
        XCTAssertEqual(
            router.registerMainScene("scene-main-2", connectedSessionIDs: ["scene-main-2"]),
            .accepted
        )
        XCTAssertEqual(router.primaryMainSceneID, "scene-main-2")
    }

    func testBringMainWindowActivatesExistingSceneOrReopensWhenClosed() {
        var router = StickyNoteWindowRouter()
        XCTAssertEqual(router.registerMainScene("scene-main"), .accepted)
        router.registerStickyNote(taskId: "task-1", sessionID: "scene-sticky-1")

        XCTAssertTrue(router.isStickyNoteScene("scene-sticky-1"))
        XCTAssertFalse(router.isStickyNoteScene("scene-main"))

        XCTAssertEqual(
            router.actionForBringingMainWindowToFront(
                isMac: true,
                connectedSessionIDs: ["scene-main", "scene-sticky-1"]
            ),
            .activateScene(sessionID: "scene-main")
        )

        // When main window was closed while sticky note stays open, reopen main window by ID.
        router.unregisterMainScene("scene-main")
        XCTAssertEqual(
            router.actionForBringingMainWindowToFront(
                isMac: true,
                connectedSessionIDs: ["scene-sticky-1"]
            ),
            .openWindow(id: DayDoWindowID.main, value: nil)
        )

        // While the main window is already opening asynchronously, suppress duplicate openWindow calls.
        router.markMainWindowOpening(true)
        XCTAssertEqual(
            router.actionForBringingMainWindowToFront(
                isMac: true,
                connectedSessionIDs: ["scene-sticky-1"]
            ),
            .ignore
        )

        // Once the reopened main scene registers, subsequent reveals activate it directly.
        XCTAssertEqual(router.registerMainScene("scene-main-2"), .accepted)
        XCTAssertFalse(router.isOpeningMainWindow)
        XCTAssertEqual(
            router.actionForBringingMainWindowToFront(
                isMac: true,
                connectedSessionIDs: ["scene-main-2", "scene-sticky-1"]
            ),
            .activateScene(sessionID: "scene-main-2")
        )

        // Non-Mac never dispatches multi-window activation.
        XCTAssertEqual(
            router.actionForBringingMainWindowToFront(isMac: false),
            .ignore
        )
    }

    // MARK: - AppLifecycleCoordinator

    func testAppLifecycleCoordinatorHandlesBackgroundForegroundAndTimeChangeWithoutMainWindow() async throws {
        let (model, _) = try await makeMacModel()
        let center = NotificationCenter()
        var events: [String] = []
        var nextID = 0
        let suspension = DatabaseSuspensionCoordinator(
            beginBackgroundTask: { _, _ in
                nextID += 1
                events.append("begin:\(nextID)")
                return UIBackgroundTaskIdentifier(rawValue: nextID)
            },
            endBackgroundTask: { id in
                events.append("end:\(id.rawValue)")
            },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )

        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            notificationCenter: center
        )
        lifecycle.start()
        defer { lifecycle.stop() }

        // Background entry begins a background task without any mounted RootView.
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(events, ["begin:1"])

        // Foreground + active ends the background task and refreshes data.
        let revBeforeActive = model.revision
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(events, ["begin:1", "end:1"])
        for _ in 0..<40 where model.revision == revBeforeActive {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertGreaterThan(model.revision, revBeforeActive)

        // Significant time / midnight change refreshes data for sticky-note-only sessions.
        let revBeforeTimeChange = model.revision
        center.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        for _ in 0..<40 where model.revision == revBeforeTimeChange {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertGreaterThan(model.revision, revBeforeTimeChange)
    }

    // MARK: - AppModel Sticky Note Transitions, Checklist Occurrence & Sign-Out Lock

    private func makeMacModel(
        clock: any Swift.Clock<Duration> = ContinuousClock()
    ) async throws -> (AppModel, DeviceStore) {
        let store = try DeviceStore.inMemory()
        try await store.bootstrap()
        let model = AppModel(
            store: store,
            tokenStore: InMemorySyncTokenStore(),
            syncEnabled: false,
            clock: clock,
            reduceMotion: { true },
            isMac: true
        )
        model.isSignedIn = true
        model.ready = true
        await model.reloadData()
        return (model, store)
    }

    func testOpenTaskFromStickyNoteUsesSingleEditorTransitions() async throws {
        let (model, _) = try await makeMacModel()
        let task = try await model.api.createTask(CreateTaskInput(title: "整理帳單"))
        let other = try await model.api.createTask(CreateTaskInput(title: "買咖啡"))
        await model.reloadData()

        var revealCount = 0
        model.onRevealMainWindow = { revealCount += 1 }

        // On Tasks tab: opens in right-side inline detail.
        model.tab = .tasks
        model.openTaskFromStickyNote(task.id)
        XCTAssertEqual(revealCount, 1)
        XCTAssertEqual(model.inlineTaskId, task.id)
        XCTAssertNil(model.detailTaskId)

        // On Calendar tab with no active calendar inspector: opens in right-side calendar inspector.
        model.tab = .calendar
        model.openTaskFromStickyNote(task.id)
        XCTAssertEqual(revealCount, 2)
        XCTAssertEqual(model.inlineCalendarTaskId, task.id)
        XCTAssertNil(model.detailTaskId)

        // On Calendar tab with another task already open: falls back to sheet (preserves active draft).
        model.openTaskFromStickyNote(other.id)
        XCTAssertEqual(revealCount, 3)
        XCTAssertEqual(model.inlineCalendarTaskId, task.id)
        XCTAssertEqual(model.detailTaskId, other.id)

        // Dismiss sheet, switch to Settings: returns to Tasks tab and opens inline detail.
        model.dismissDetailSheet()
        model.tab = .settings
        model.openTaskFromStickyNote(other.id)
        XCTAssertEqual(revealCount, 4)
        XCTAssertEqual(model.tab, .tasks)
        XCTAssertEqual(model.inlineTaskId, other.id)
        XCTAssertNil(model.detailTaskId)
    }

    func testToggleChecklistItemReReadsLatestStateAndIgnoresDeletedTask() async throws {
        let (model, _) = try await makeMacModel()
        let created = try await model.api.createTask(CreateTaskInput(title: "採買清單"))
        let item = try await model.api.addChecklistItem(taskId: created.id, title: "牛奶")
        let snapshot = try await model.api.getTask(id: created.id)
        await model.reloadData()

        // Normal toggle sets optimistic state immediately and persists to DB.
        model.toggleChecklistItem(item, in: snapshot)
        XCTAssertTrue(model.displaysChecklistItemDone(item, in: snapshot))
        await model.waitForChecklistToggles()

        let afterFirst = try await model.api.getTask(id: created.id)
        XCTAssertEqual(afterFirst.items.first?.isDone, true)

        // If another editor already set the item to done and we pass a stale `isDone == false`
        // snapshot, re-reading latest state avoids writing a redundant or inverted update.
        let revBeforeStale = model.revision
        model.toggleChecklistItem(item, in: snapshot)
        await model.waitForChecklistToggles()
        XCTAssertEqual(model.revision, revBeforeStale)
        let afterStale = try await model.api.getTask(id: created.id)
        XCTAssertEqual(afterStale.items.first?.isDone, true)

        // Deleted task: toggle is ignored after fresh read.
        let latestItem = try XCTUnwrap(afterStale.items.first)
        _ = await model.deleteTask(id: created.id)
        let revAfterDelete = model.revision
        model.toggleChecklistItem(latestItem, in: afterStale)
        await model.waitForChecklistToggles()
        XCTAssertEqual(model.revision, revAfterDelete)
    }

    func testToggleChecklistItemOnStaleRepeatingOccurrenceDoesNotMutateNextOccurrence() async throws {
        let (model, _) = try await makeMacModel()
        let startDay = model.today
        let created = try await model.api.createTask(CreateTaskInput(
            title: "每週檢查",
            schedule: .allDay(startDay),
            repeat: "RRULE:FREQ=WEEKLY",
            subtasks: ["檢查備份"]
        ))
        let oldOccurrence = try await model.api.getTask(id: created.id)
        let oldItem = try XCTUnwrap(oldOccurrence.items.first)
        XCTAssertFalse(oldItem.isDone)

        // Complete the repeating task elsewhere: task ID and checklist item ID stay the same,
        // schedule advances to the next week, and checklist item resets to unchecked.
        _ = try await model.api.completeTask(id: created.id)
        let nextOccurrence = try await model.api.getTask(id: created.id)
        let nextItem = try XCTUnwrap(nextOccurrence.items.first)
        XCTAssertEqual(nextOccurrence.id, oldOccurrence.id)
        XCTAssertEqual(nextItem.id, oldItem.id)
        XCTAssertNotEqual(nextOccurrence.schedule?.startDay, oldOccurrence.schedule?.startDay)
        XCTAssertFalse(nextItem.isDone)

        // Toggling from a stale sticky-note snapshot of the previous occurrence must NOT check off
        // the next occurrence's reset checklist item, nor leak optimistic state into the next occurrence.
        let revBefore = model.revision
        model.toggleChecklistItem(oldItem, in: oldOccurrence)
        XCTAssertTrue(model.displaysChecklistItemDone(oldItem, in: oldOccurrence))
        XCTAssertFalse(model.displaysChecklistItemDone(nextItem, in: nextOccurrence))
        await model.waitForChecklistToggles()

        XCTAssertEqual(model.revision, revBefore)
        let refreshedNext = try await model.api.getTask(id: created.id)
        XCTAssertEqual(refreshedNext.items.first?.isDone, false)

        // Toggling on the current (next) occurrence works normally.
        model.toggleChecklistItem(nextItem, in: nextOccurrence)
        XCTAssertTrue(model.displaysChecklistItemDone(nextItem, in: nextOccurrence))
        await model.waitForChecklistToggles()
        let toggledNext = try await model.api.getTask(id: created.id)
        XCTAssertEqual(toggledNext.items.first?.isDone, true)
    }

    func testSignOutConfirmationBlocksStickyNoteWritesAndCancelsPendingDelayedCompletion() async throws {
        let testClock = TestClock()
        let (model, _) = try await makeMacModel(clock: testClock)
        let created = try await model.api.createTask(CreateTaskInput(
            title: "登出前待辦",
            subtasks: ["子項 A"]
        ))
        let task = try await model.api.getTask(id: created.id)
        let item = try XCTUnwrap(task.items.first)
        await model.reloadData()

        // Start a delayed completion (still sleeping in completionCommitDelay), then enter sign-out confirmation.
        model.toggleComplete(task)
        XCTAssertTrue(model.displaysCompleted(task))
        let unsyncedBeforeConfirm = await model.unsyncedChangeCount()

        let confirmedUnsynced = await model.prepareSignOutConfirmation()
        XCTAssertTrue(model.isConfirmingSignOut)
        XCTAssertTrue(model.isSignOutLocked)
        // Pending delayed completion was cancelled cleanly without writing after confirmation started.
        XCTAssertFalse(model.displaysCompleted(task))
        XCTAssertEqual(confirmedUnsynced, unsyncedBeforeConfirm)
        let afterConfirm = try await model.api.getTask(id: task.id)
        XCTAssertFalse(afterConfirm.isCompleted)

        // While sign-out confirmation is open, new sticky-note completion & checklist writes are blocked.
        let revDuringConfirm = model.revision
        model.toggleComplete(afterConfirm)
        model.toggleChecklistItem(item, in: afterConfirm)
        XCTAssertFalse(model.displaysCompleted(afterConfirm))
        XCTAssertFalse(model.displaysChecklistItemDone(item, in: afterConfirm))
        await model.waitForCompletions()
        await model.waitForChecklistToggles()
        XCTAssertEqual(model.revision, revDuringConfirm)

        let stillUntouched = try await model.api.getTask(id: task.id)
        XCTAssertFalse(stillUntouched.isCompleted)
        XCTAssertEqual(stillUntouched.items.first?.isDone, false)

        // Cancelling sign-out confirmation lifts the write lock.
        model.cancelSignOutConfirmation()
        XCTAssertFalse(model.isSignOutLocked)
        model.toggleChecklistItem(item, in: stillUntouched)
        await model.waitForChecklistToggles()
        let afterCancel = try await model.api.getTask(id: task.id)
        XCTAssertEqual(afterCancel.items.first?.isDone, true)
    }
}
