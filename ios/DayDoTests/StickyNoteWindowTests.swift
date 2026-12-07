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

    func testBringMainWindowActivatesExistingSceneOrReopensWhenClosed() {
        var router = StickyNoteWindowRouter()
        router.registerMainScene("scene-main")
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
        router.registerMainScene("scene-main-2")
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

    // MARK: - AppModel Sticky Note Transitions & Checklist Toggle

    private func makeMacModel() async throws -> (AppModel, DeviceStore) {
        let store = try DeviceStore.inMemory()
        try await store.bootstrap()
        let model = AppModel(
            store: store,
            tokenStore: InMemorySyncTokenStore(),
            syncEnabled: false,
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
        await model.reloadData()

        // Normal toggle sets optimistic state immediately and persists to DB.
        model.toggleChecklistItem(taskId: created.id, item: item, inProject: created.projectId)
        XCTAssertTrue(model.displaysChecklistItemDone(item))
        await model.waitForChecklistToggles()

        let afterFirst = try await model.api.getTask(id: created.id)
        XCTAssertEqual(afterFirst.items.first?.isDone, true)

        // If another editor already set the item to done and we pass a stale `isDone == false`
        // snapshot, re-reading latest state avoids writing a redundant or inverted update.
        let revBeforeStale = model.revision
        model.toggleChecklistItem(taskId: created.id, item: item, inProject: created.projectId)
        await model.waitForChecklistToggles()
        XCTAssertEqual(model.revision, revBeforeStale)
        let afterStale = try await model.api.getTask(id: created.id)
        XCTAssertEqual(afterStale.items.first?.isDone, true)

        // Deleted task: toggle is ignored after fresh read.
        let latestItem = try XCTUnwrap(afterStale.items.first)
        _ = await model.deleteTask(id: created.id)
        let revAfterDelete = model.revision
        model.toggleChecklistItem(taskId: created.id, item: latestItem, inProject: created.projectId)
        await model.waitForChecklistToggles()
        XCTAssertEqual(model.revision, revAfterDelete)
    }
}
