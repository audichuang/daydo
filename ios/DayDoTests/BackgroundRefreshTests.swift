import SwiftUI
import XCTest
@testable import DayDo
import DayDoCore

private actor BackgroundRefreshMockTransport: SyncTransport {
    private(set) var pushCount = 0
    private(set) var pullCount = 0
    private(set) var pushedOpTitles: [String] = []

    private var remoteTaskToPull: (id: String, projectId: String, title: String)?
    private var hangOnPull = false
    private var pullStartedContinuation: CheckedContinuation<Void, Never>?
    private var pullReleaseContinuation: CheckedContinuation<Void, Never>?
    private var didStartPull = false
    private var hungPullReleaseStatus: Int?

    func queueRemoteTask(id: String, projectId: String, title: String) {
        remoteTaskToPull = (id, projectId, title)
    }

    func setHangOnPull(_ hang: Bool) {
        hangOnPull = hang
        // Only pulls issued after arming count, not ones from sign-in.
        didStartPull = false
    }

    func waitForPullStart() async {
        if didStartPull { return }
        await withCheckedContinuation { cont in
            pullStartedContinuation = cont
        }
    }

    func releaseHungPull(withStatus status: Int? = nil) {
        hangOnPull = false
        hungPullReleaseStatus = status
        let cont = pullReleaseContinuation
        pullReleaseContinuation = nil
        cont?.resume()
    }

    func send(method: String, path: String, headers: [String: String], body: Data?) async throws -> SyncHTTPResponse {
        let nowMs = EpochMillis(Date().timeIntervalSince1970 * 1000)
        let serverHLC = HLC(ms: nowMs, counter: 0, deviceId: "srv").description

        if method == "POST" && path == "/auth/apple" {
            return try jsonResponse(200, [
                "accessToken": "bg-access",
                "refreshToken": "bg-refresh",
                "user": ["id": "bg-user"],
                "isNewAccount": true,
                "hasData": false,
                "meMemberId": NSNull(),
                "inboxProjectId": NSNull(),
            ])
        }

        if method == "POST" && path == "/sync/push" {
            pushCount += 1
            var results: [[String: Any]] = []
            if let body,
               let payload = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let ops = payload["ops"] as? [[String: Any]] {
                for op in ops {
                    if let opId = op["opId"] as? String {
                        results.append(["opId": opId, "status": "applied"])
                    }
                    if let row = op["row"] as? [String: Any],
                       let title = row["title"] as? String {
                        pushedOpTitles.append(title)
                    }
                }
            }
            return try jsonResponse(200, ["results": results, "serverTime": serverHLC])
        }

        if method == "POST" && path == "/sync/pull" {
            pullCount += 1
            didStartPull = true
            let started = pullStartedContinuation
            pullStartedContinuation = nil
            started?.resume()

            if hangOnPull {
                await withCheckedContinuation { cont in
                    pullReleaseContinuation = cont
                }
                if let status = hungPullReleaseStatus {
                    hungPullReleaseStatus = nil
                    return try jsonResponse(status, ["error": "unavailable"])
                }
                throw CancellationError()
            }

            if let remote = remoteTaskToPull {
                remoteTaskToPull = nil
                let futureHLC = HLC(ms: nowMs + 60_000, counter: 0, deviceId: "other-device").description
                return try jsonResponse(200, [
                    "scopes": [[
                        "scope": "u:bg-user",
                        "rows": [[
                            "entity": "task",
                            "row": [
                                "id": remote.id,
                                "projectId": remote.projectId,
                                "title": remote.title,
                                "content": "",
                                "priority": 0,
                                "status": 0,
                                "reminders": [],
                                "tags": [],
                                "sortKey": "n",
                                "createdAt": nowMs,
                                "updatedAt": nowMs + 60_000,
                            ],
                            "clocks": [
                                "id": futureHLC,
                                "projectId": futureHLC,
                                "title": futureHLC,
                                "content": futureHLC,
                                "priority": futureHLC,
                                "status": futureHLC,
                                "reminders": futureHLC,
                                "tags": futureHLC,
                                "sortKey": futureHLC,
                                "createdAt": futureHLC,
                            ],
                            "serverSeq": pullCount,
                        ]],
                        "cursor": pullCount,
                        "hasMore": false,
                    ]],
                    "members": [],
                ])
            }
            return try jsonResponse(200, ["scopes": [], "members": []])
        }

        return try jsonResponse(404, ["error": "Not found"])
    }

    private func jsonResponse(_ status: Int, _ object: Any) throws -> SyncHTTPResponse {
        let data = try JSONSerialization.data(withJSONObject: object)
        return SyncHTTPResponse(status: status, body: data)
    }
}

@MainActor
final class BackgroundRefreshTests: XCTestCase {
    private func makeSignedInModel(
        transport: BackgroundRefreshMockTransport = BackgroundRefreshMockTransport(),
        store: DeviceStore? = nil,
        tokenStore: InMemorySyncTokenStore = InMemorySyncTokenStore()
    ) async throws -> (AppModel, DeviceStore, BackgroundRefreshMockTransport, InMemorySyncTokenStore) {
        let resolvedStore: DeviceStore
        if let store {
            resolvedStore = store
        } else {
            resolvedStore = try DeviceStore.inMemory()
        }
        let model = AppModel(
            store: resolvedStore,
            tokenStore: tokenStore,
            syncEnabled: true,
            transport: transport,
            reduceMotion: { true }
        )
        try await model.signIn(with: .apple(identityToken: "bg-token", nonce: "bg-nonce"))
        model.ready = true
        return (model, resolvedStore, transport, tokenStore)
    }

    // MARK: - Info.plist Configuration

    func testInfoPlistDeclaresBackgroundFetchAndRefreshIdentifier() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        XCTAssertTrue(modes.contains("fetch"), "Info.plist must include fetch in UIBackgroundModes")

        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        XCTAssertTrue(
            permitted.contains(AppLifecycleCoordinator.backgroundRefreshTaskIdentifier),
            "Info.plist must include \(AppLifecycleCoordinator.backgroundRefreshTaskIdentifier) in BGTaskSchedulerPermittedIdentifiers"
        )
    }

    // MARK: - DatabaseSuspensionCoordinator Background-Work API

    func testBeginAndEndBackgroundWorkResumesAndResuspendsWhileKeepingIsBackgrounded() {
        var events: [String] = []
        var expirationHandler: DatabaseSuspensionCoordinator.ExpirationHandler?
        let coordinator = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, handler in
                expirationHandler = handler
                events.append("begin-bg-task")
                return UIBackgroundTaskIdentifier(rawValue: 1)
            },
            endBackgroundTask: { _ in events.append("end-bg-task") },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )

        coordinator.enterBackground()
        expirationHandler?()
        XCTAssertEqual(events, ["begin-bg-task", "suspend", "end-bg-task"])
        XCTAssertTrue(coordinator.isBackgrounded)

        // Background work resumes DB without clearing isBackgrounded.
        let token = coordinator.beginBackgroundWork()
        XCTAssertTrue(coordinator.isBackgrounded)
        XCTAssertEqual(events, ["begin-bg-task", "suspend", "end-bg-task", "resume"])

        // Ending background work re-suspends DB.
        coordinator.endBackgroundWork(token)
        XCTAssertTrue(coordinator.isBackgrounded)
        XCTAssertEqual(events, ["begin-bg-task", "suspend", "end-bg-task", "resume", "suspend"])

        // Duplicate end with the same token is a safe no-op.
        coordinator.endBackgroundWork(token)
        XCTAssertEqual(events, ["begin-bg-task", "suspend", "end-bg-task", "resume", "suspend"])
    }

    func testOverlappingBackgroundWorkResuspendsOnlyAfterLastTokenEnds() {
        var events: [String] = []
        let coordinator = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )

        coordinator.enterBackground()
        XCTAssertEqual(events, ["suspend"])

        let first = coordinator.beginBackgroundWork()
        let second = coordinator.beginBackgroundWork()
        XCTAssertEqual(events, ["suspend", "resume"])

        coordinator.endBackgroundWork(first)
        XCTAssertEqual(events, ["suspend", "resume"], "Must stay open while second work unit is active")

        coordinator.endBackgroundWork(second)
        XCTAssertEqual(events, ["suspend", "resume", "suspend"])
    }

    func testForegroundReturnDuringBackgroundWorkPreventsResuspension() {
        var events: [String] = []
        let coordinator = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )

        coordinator.enterBackground()
        XCTAssertEqual(events, ["suspend"])

        let token = coordinator.beginBackgroundWork()
        XCTAssertEqual(events, ["suspend", "resume"])

        // User brings the app to the foreground before background refresh completes.
        coordinator.leaveBackground()
        XCTAssertFalse(coordinator.isBackgrounded)
        XCTAssertEqual(events, ["suspend", "resume"], "Must not double-resume")

        // Background refresh finishes in foreground: must NOT suspend DB.
        coordinator.endBackgroundWork(token)
        XCTAssertEqual(events, ["suspend", "resume"])
    }

    func testBackgroundTaskExpirationDefersSuspensionUntilActiveBackgroundWorkEnds() {
        var events: [String] = []
        var expirationHandler: DatabaseSuspensionCoordinator.ExpirationHandler?
        let coordinator = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, handler in
                expirationHandler = handler
                return UIBackgroundTaskIdentifier(rawValue: 7)
            },
            endBackgroundTask: { id in events.append("end:\(id.rawValue)") },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )

        coordinator.enterBackground()
        let token = coordinator.beginBackgroundWork()

        // The foreground-transition background task expires while BGAppRefresh is active.
        expirationHandler?()
        XCTAssertEqual(events, ["end:7"], "Must not suspend mid-work")

        // Once background work completes, DB suspends immediately.
        coordinator.endBackgroundWork(token)
        XCTAssertEqual(events, ["end:7", "suspend"])
    }

    func testColdBackgroundLaunchSuspendsOnEndAndResumesOnForeground() {
        var events: [String] = []
        let coordinator = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: true,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )
        XCTAssertTrue(coordinator.isBackgrounded)

        let token = coordinator.beginBackgroundWork()
        XCTAssertEqual(events, [], "Cold launch DB starts open; no redundant resume")

        coordinator.endBackgroundWork(token)
        XCTAssertEqual(events, ["suspend"], "Cold launch must suspend DB before completing background work")

        coordinator.leaveBackground()
        XCTAssertFalse(coordinator.isBackgrounded)
        XCTAssertEqual(events, ["suspend", "resume"])
    }

    // MARK: - Scheduling on Background Entry

    func testEnteringBackgroundSchedulesRefreshOnlyWhenSyncEnabledAndSignedIn() async throws {
        let (signedInModel, _, _, _) = try await makeSignedInModel()
        let center = NotificationCenter()
        var scheduleCount = 0
        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: {},
            resume: {}
        )
        let lifecycle = AppLifecycleCoordinator(
            model: signedInModel,
            suspensionCoordinator: suspension,
            notificationCenter: center,
            scheduleBackgroundRefresh: { scheduleCount += 1 }
        )
        lifecycle.start()
        defer { lifecycle.stop() }

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(scheduleCount, 1)

        // Signed out: entering background must NOT schedule refresh.
        signedInModel.isSignedIn = false
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(scheduleCount, 1)

        // Sync disabled: handleScenePhaseChange must NOT schedule refresh.
        let localStore = try DeviceStore.inMemory()
        try await localStore.bootstrap()
        let localModel = AppModel(store: localStore, tokenStore: InMemorySyncTokenStore(), syncEnabled: false)
        await localModel.launch()
        DayDoApp.handleScenePhaseChange(
            from: .active,
            to: .background,
            model: localModel,
            coordinator: suspension,
            scheduleBackgroundRefresh: { scheduleCount += 1 }
        )
        XCTAssertEqual(scheduleCount, 1)
    }

    // MARK: - Background Refresh Execution & Expiration

    func testPerformBackgroundRefreshResumesSyncsReloadsWidgetsAndResuspends() async throws {
        let (model, store, transport, _) = try await makeSignedInModel()
        let inboxId = try XCTUnwrap(model.inbox?.id)

        // Queue a local change to push and a remote task to pull.
        _ = try await store.api.createTask(CreateTaskInput(
            projectId: inboxId,
            title: "Local offline task",
            start: model.today.description,
            allDay: true
        ))
        let remoteId = UUID().uuidString.lowercased()
        await transport.queueRemoteTask(id: remoteId, projectId: inboxId, title: "Remote synced task")

        var events: [String] = []
        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )
        suspension.enterBackground()
        events.removeAll()

        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: { events.append("schedule") }
        )

        // Verify handleWidgetMutation guard stays active during background refresh.
        await lifecycle.performBackgroundRefresh(reloadWidgets: {
            XCTAssertTrue(suspension.isBackgrounded, "isBackgrounded must remain true during background refresh")
            events.append("reload-widgets")
        })

        XCTAssertEqual(events, ["resume", "reload-widgets", "suspend", "schedule"])
        XCTAssertTrue(suspension.isBackgrounded)

        let pushedTitles = await transport.pushedOpTitles
        XCTAssertTrue(pushedTitles.contains("Local offline task"), "Background refresh must push pending local ops")
        let pulledTask = try await store.api.getTask(id: remoteId)
        XCTAssertEqual(pulledTask.title, "Remote synced task", "Background refresh must pull remote ops")
    }

    func testPerformBackgroundRefreshExpirationCancelsSyncAndImmediatelyResuspends() async throws {
        let (model, _, transport, _) = try await makeSignedInModel()
        await transport.setHangOnPull(true)
        defer {
            Task { await transport.releaseHungPull() }
        }

        var events: [String] = []
        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )
        suspension.enterBackground()
        events.removeAll()

        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: { events.append("schedule") }
        )

        let refreshTask = Task { @MainActor in
            await lifecycle.performBackgroundRefresh(reloadWidgets: {
                events.append("reload-widgets")
            })
        }

        // Wait until SyncEngine is actively blocked in /sync/pull, then expire the task.
        await transport.waitForPullStart()
        refreshTask.cancel()
        await refreshTask.value

        XCTAssertEqual(
            events,
            ["resume", "suspend", "schedule"],
            "Expiration must re-suspend DB promptly without waiting for slow network or reloading widgets"
        )
        await transport.releaseHungPull()
    }

    func testForegroundReturnDuringBackgroundRefreshKeepsRetryAfterRetryableError() async throws {
        let (model, _, transport, _) = try await makeSignedInModel()
        await transport.setHangOnPull(true)

        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: {},
            resume: {}
        )
        suspension.enterBackground()
        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: {}
        )

        let refreshTask = Task { @MainActor in
            await lifecycle.performBackgroundRefresh(reloadWidgets: {})
        }
        await transport.waitForPullStart()

        // User returns to the foreground mid-refresh, then the pull fails with a retryable 503.
        suspension.leaveBackground()
        await transport.releaseHungPull(withStatus: 503)
        await refreshTask.value

        let pullsAfterRefresh = await transport.pullCount
        let deadline = Date().addingTimeInterval(5)
        var pulls = pullsAfterRefresh
        while pulls == pullsAfterRefresh && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
            pulls = await transport.pullCount
        }
        XCTAssertGreaterThan(pulls, pullsAfterRefresh, "Foreground retry scheduled after a retryable error must survive the background refresh ending")
    }

    func testPerformBackgroundRefreshSkipsWithoutWakingDBWhenSignedOutOrSyncDisabled() async throws {
        // Warm signed-out session: DB is already suspended; refresh must not resume it.
        let (model, _, transport, _) = try await makeSignedInModel()
        model.isSignedIn = false

        var events: [String] = []
        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )
        suspension.enterBackground()
        events.removeAll()

        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: { events.append("schedule") }
        )
        let pullsBefore = await transport.pullCount
        await lifecycle.performBackgroundRefresh(reloadWidgets: { events.append("reload-widgets") })

        XCTAssertEqual(events, [])
        let pullsAfter = await transport.pullCount
        XCTAssertEqual(pullsAfter, pullsBefore)

        // Sync disabled: skips without resuming DB.
        let localStore = try DeviceStore.inMemory()
        try await localStore.bootstrap()
        let localModel = AppModel(store: localStore, tokenStore: InMemorySyncTokenStore(), syncEnabled: false)
        await localModel.launch()
        let localLifecycle = AppLifecycleCoordinator(
            model: localModel,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: { events.append("schedule") }
        )
        await localLifecycle.performBackgroundRefresh(reloadWidgets: { events.append("reload-widgets") })
        XCTAssertEqual(events, [])
    }

    func testColdBackgroundLaunchSyncsSuspendsAndThenResumesOnForeground() async throws {
        // Seed a signed-in store and tokenStore, then construct a fresh unlaunched AppModel
        // simulating a cold background launch where `launch()` has not run yet.
        let (_, store, transport, tokenStore) = try await makeSignedInModel()
        let projects = try await store.api.listProjects(includeArchived: false)
        let inboxId = try XCTUnwrap(projects.first(where: \.isInbox)?.id)
        let remoteId = UUID().uuidString.lowercased()
        await transport.queueRemoteTask(id: remoteId, projectId: inboxId, title: "Cold BG task")

        let coldModel = AppModel(
            store: store,
            tokenStore: tokenStore,
            syncEnabled: true,
            transport: transport,
            reduceMotion: { true }
        )
        XCTAssertFalse(coldModel.ready)
        XCTAssertFalse(coldModel.isSignedIn)

        var events: [String] = []
        let center = NotificationCenter()
        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: true,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in },
            suspend: { events.append("suspend") },
            resume: { events.append("resume") }
        )
        let lifecycle = AppLifecycleCoordinator(
            model: coldModel,
            suspensionCoordinator: suspension,
            notificationCenter: center,
            scheduleBackgroundRefresh: { events.append("schedule") }
        )
        lifecycle.start()
        defer { lifecycle.stop() }

        await lifecycle.performBackgroundRefresh(reloadWidgets: { events.append("reload-widgets") })
        XCTAssertEqual(events, ["reload-widgets", "suspend", "schedule"])

        let pulledTask = try await store.api.getTask(id: remoteId)
        XCTAssertEqual(pulledTask.title, "Cold BG task")

        // User later opens the app: willEnterForeground must resume the DB suspended by cold BG refresh.
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertFalse(suspension.isBackgrounded)
        XCTAssertEqual(events, ["reload-widgets", "suspend", "schedule", "resume"])
    }

    func testPerformBackgroundRefreshWithRealFileDatabaseResumesSyncsAndResuspends() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-bg-refresh-\(UUID().uuidString)", isDirectory: true)
        defer {
            DayDoStorage.resumeDatabaseAccess()
            try? FileManager.default.removeItem(at: dir)
        }

        let store = try DayDoStorage.openForApp(in: dir)
        let (model, _, transport, _) = try await makeSignedInModel(store: store)
        let inboxId = try XCTUnwrap(model.inbox?.id)

        let suspension = DatabaseSuspensionCoordinator(
            isInitiallyBackgrounded: false,
            beginBackgroundTask: { _, _ in .invalid },
            endBackgroundTask: { _ in }
        )

        // Enter background -> real SQLite DB is suspended; writes must fail.
        suspension.enterBackground()
        do {
            _ = try await store.api.createTask(CreateTaskInput(title: "Blocked while suspended"))
            XCTFail("Expected write while suspended to throw")
        } catch {
            // expected
        }

        let remoteId = UUID().uuidString.lowercased()
        await transport.queueRemoteTask(id: remoteId, projectId: inboxId, title: "Real DB BG task")

        var reloadedWidgets = 0
        var scheduledNext = 0
        let lifecycle = AppLifecycleCoordinator(
            model: model,
            suspensionCoordinator: suspension,
            scheduleBackgroundRefresh: { scheduledNext += 1 }
        )

        await lifecycle.performBackgroundRefresh(reloadWidgets: { reloadedWidgets += 1 })
        XCTAssertEqual(reloadedWidgets, 1)
        XCTAssertEqual(scheduledNext, 1)

        // After refresh completes, real SQLite DB must be suspended again.
        do {
            _ = try await store.api.createTask(CreateTaskInput(title: "Blocked after refresh"))
            XCTFail("Expected write after background refresh to throw while suspended")
        } catch {
            // expected
        }

        // Foreground return resumes DB and reveals the task pulled during background refresh.
        suspension.leaveBackground()
        let pulled = try await store.api.getTask(id: remoteId)
        XCTAssertEqual(pulled.title, "Real DB BG task")
    }
}
