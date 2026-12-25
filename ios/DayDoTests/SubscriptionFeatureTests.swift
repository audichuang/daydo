import UIKit
import XCTest
@testable import DayDo
import DayDoCore

@MainActor
final class SubscriptionFeatureTests: XCTestCase {
    private func makeModel(isMac: Bool = false) async throws -> (AppModel, DeviceStore) {
        let store = try DeviceStore.inMemory()
        try await store.bootstrap()
        let model = AppModel(
            store: store,
            tokenStore: InMemorySyncTokenStore(),
            syncEnabled: false,
            isMac: isMac
        )
        await model.reloadData()
        model.isSignedIn = true
        model.ready = true
        return (model, store)
    }

    func testSubscriptionRoutingAcrossEntryPointsAndShells() async throws {
        for isMac in [false, true] {
            let (model, store) = try await makeModel(isMac: isMac)
            let subTask = try await store.api.createTask(CreateTaskInput(
                title: "音樂串流",
                schedule: .allDay(model.today),
                repeat: "RRULE:FREQ=MONTHLY",
                subscription: Subscription(amount: "168", currency: "TWD", icon: .emoji("🎵"))
            ))
            let normalTask = try await store.api.createTask(CreateTaskInput(
                title: "一般任務",
                schedule: .allDay(model.today)
            ))
            await model.reloadData()

            XCTAssertTrue(model.isSubscriptionTask(subTask.id))
            XCTAssertFalse(model.isSubscriptionTask(normalTask.id))

            // 1. openTask routes subscriptions to the subscription editor instead of TaskDetailSheet/inline detail.
            model.setInlineTaskDetailSupported(true)
            model.tab = .search
            model.openTask(subTask.id)
            XCTAssertEqual(model.editingSubscription, .edit(taskId: subTask.id))
            XCTAssertNil(model.detailTaskId)
            XCTAssertNil(model.selectedTaskId)
            XCTAssertNil(model.searchInspectorTaskId)
            XCTAssertTrue(model.hasActiveRootSheet)

            // 2. Notification arriving while subscription editor is open queues behind it and flushes on dismiss.
            model.openDetailFromNotification(normalTask.id)
            XCTAssertEqual(model.pendingDetailTaskId, normalTask.id)
            XCTAssertNil(model.detailTaskId)

            model.dismissSubscriptionEditor()
            XCTAssertFalse(model.hasActiveRootSheet)
            model.flushPendingPresentations()
            XCTAssertNil(model.pendingDetailTaskId)
            // Normal task opens through regular task detail routing (search inline or sheet).
            XCTAssertTrue(model.searchInspectorTaskId == normalTask.id || model.detailTaskId == normalTask.id)
            model.dismissDetailSheet()
            model.closeInlineDetail(.search, showing: normalTask.id)

            // 3. openCalendarTask routes subscriptions to the subscription editor instead of calendar inspector.
            model.tab = .calendar
            model.openCalendarTask(subTask.id)
            XCTAssertEqual(model.editingSubscription, .edit(taskId: subTask.id))
            XCTAssertNil(model.calendarInspectorTaskId)
            model.dismissSubscriptionEditor()

            // 4. openDetailFromNotification & widget task deep link route subscriptions to the subscription editor.
            model.openDetailFromNotification(subTask.id)
            XCTAssertEqual(model.editingSubscription, .edit(taskId: subTask.id))
            XCTAssertNil(model.detailTaskId)
            model.dismissSubscriptionEditor()

            model.handleWidgetDeepLink(.task(subTask.id))
            XCTAssertEqual(model.editingSubscription, .edit(taskId: subTask.id))
            XCTAssertNil(model.detailTaskId)
            model.dismissSubscriptionEditor()

            // 5. toggleComplete is a no-op for subscription tasks.
            model.toggleComplete(subTask)
            await model.waitForCompletions()
            let reloaded = try await store.api.getTask(id: subTask.id)
            XCTAssertFalse(reloaded.isCompleted)
        }
    }

    func testTrashedSubscriptionAndColdStartNotificationOpenSubscriptionEditor() async throws {
        let (model, store) = try await makeModel()
        let sub = try await store.api.createTask(CreateTaskInput(
            title: "音樂串流",
            schedule: .allDay(model.today),
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "168", currency: "TWD")
        ))

        // Tapped before launch finished loading: held, then routed by the loaded type.
        model.ready = false
        model.handleNotificationTap(sub.id)
        XCTAssertFalse(model.hasActiveRootSheet)
        await model.reloadData()
        model.ready = true
        model.flushPendingLaunchRequests()
        XCTAssertEqual(model.editingSubscription, .edit(taskId: sub.id))
        model.dismissSubscriptionEditor()

        try await store.api.deleteTask(id: sub.id)
        await model.reloadData()
        let trashed = try await store.api.getTask(id: sub.id)
        XCTAssertNotNil(trashed.deletedAt)
        model.openTask(trashed)
        XCTAssertEqual(model.editingSubscription, .edit(taskId: sub.id))
        XCTAssertNil(model.detailTaskId)
    }

    func testStopAndResumeUseLatestTaskAndKeepDraftEdits() async throws {
        let (model, store) = try await makeModel()
        let today = model.today
        func make(start: LocalDay, rule: String) async throws -> TodoTask {
            try await store.api.createTask(CreateTaskInput(
                title: "音樂串流",
                schedule: .allDay(start),
                repeat: rule,
                subscription: Subscription(amount: "168", currency: "TWD")
            ))
        }

        // Stop saves the draft with it, and keeps the cycle another member set after the editor opened.
        let active = try await make(start: today.adding(days: -3), rule: "RRULE:FREQ=MONTHLY")
        var remote = UpdateTaskInput(taskId: active.id)
        remote.repeat = .set("RRULE:FREQ=YEARLY")
        _ = try await store.api.updateTask(remote)
        var draft = UpdateTaskInput(taskId: active.id)
        draft.content = "家庭方案"
        let didStop = await model.stopSubscription(draft)
        XCTAssertTrue(didStop)
        let stopped = try await store.api.getTask(id: active.id)
        XCTAssertEqual(stopped.content, "家庭方案")
        XCTAssertTrue(SubscriptionSchedule.isStopped(stopped.repeat ?? "", on: today))
        XCTAssertTrue(stopped.repeat?.contains("FREQ=YEARLY") == true)

        let inPlace = await model.resumeSubscription(UpdateTaskInput(taskId: active.id))
        XCTAssertEqual(inPlace, .resumed)
        let resumed = try await store.api.getTask(id: active.id)
        XCTAssertEqual(resumed.repeat, "RRULE:FREQ=YEARLY")

        // Weekly, stopped ten days ago: a charge was skipped, so the old record is left alone.
        let rule = SubscriptionSchedule.stoppedRRule("RRULE:FREQ=WEEKLY", on: today.adding(days: -10))!
        let old = try await make(start: today.adding(days: -30), rule: rule)
        var edits = UpdateTaskInput(taskId: old.id)
        edits.title = "改過的名稱"
        let result = await model.resumeSubscription(edits)
        guard case .needsNew(let prefill) = result else { return XCTFail("expected a new subscription") }
        XCTAssertEqual(prefill.title, "改過的名稱")
        XCTAssertEqual(prefill.firstChargeDay, today)
        let untouched = try await store.api.getTask(id: old.id)
        XCTAssertEqual(untouched.repeat, rule)
        XCTAssertEqual(untouched.title, "音樂串流")
    }

    /// 日曆「月」: the neighbouring month comes in beside this one, as far as the finger has gone.
    func testMonthsSlideWithFingerAndSettle() {
        let slide = MonthSlide()
        slide.width = 400
        let dec = LocalDay(year: 2026, month: 12, day: 1), jan = LocalDay(year: 2027, month: 1, day: 1), feb = LocalDay(year: 2027, month: 2, day: 1)
        let at = MonthSlide.index(dec)
        XCTAssertEqual(MonthSlide.month(at), dec)
        XCTAssertEqual(MonthSlide.month(at + 1), jan)

        slide.drag(by: -20, from: dec)
        XCTAssertEqual(slide.pages, at...(at + 1))
        XCTAssertEqual(slide.position, CGFloat(at), "The points it took to take hold must not jump the page")
        slide.drag(by: -220, from: dec)
        XCTAssertEqual(slide.position, CGFloat(at) + 0.5)
        XCTAssertEqual(slide.heading, 1)
        // Pulling back past the start brings the other neighbour in.
        slide.drag(by: 180, from: dec)
        XCTAssertEqual(slide.heading, -1)
        XCTAssertEqual(slide.pages, (at - 1)...(at + 1))
        slide.drag(by: -220, from: dec)
        slide.release(to: jan, vx: -900)
        XCTAssertEqual(slide.position, CGFloat(at + 1))
        XCTAssertFalse(slide.isDragging)

        // Without a screen a slide ends as it starts, so mid-slide is a step that has not begun to move yet.
        // Caught halfway there and pulled back, it moves from where it is seen, not from where it was heading.
        slide.step(from: dec, to: jan)
        slide.drawn = CGFloat(at) + 0.5
        slide.drag(by: 10, from: jan)
        slide.drag(by: 50, from: jan)
        XCTAssertEqual(slide.position, CGFloat(at) + 0.4, accuracy: 0.0001)
        slide.drag(by: 390, from: jan)
        XCTAssertEqual(slide.position, CGFloat(at), "One swipe goes back one month at most")
        slide.cancel()

        // Months gone by drop out while swipes follow each other.
        slide.step(from: dec, to: feb)
        slide.drawn = CGFloat(at + 1) + 0.5
        slide.drag(by: -10, from: feb)
        XCTAssertEqual(slide.pages, (at + 1)...(at + 3))

        slide.cancel()
        slide.drag(by: -10, from: feb)
        slide.release(to: feb, vx: 0)
        XCTAssertFalse(slide.isMoving, "Nothing left to slide ends at once")
    }

    /// The days ignore taps while a turn runs, so a page already pulled all the way must end it at once.
    func testPageReleasedWithNothingLeftToTurnEndsAtOnce() async throws {
        let dec = LocalDay(year: 2026, month: 12, day: 1), jan = LocalDay(year: 2027, month: 1, day: 1)
        for (pulled, completes) in [(1.0, true), (0.0, false)] {
            let state = MonthPageTurn(duration: Motion.deskPadTurnDuration)
            var landed: [LocalDay] = []
            state.beginDrag(from: dec, to: jan)
            state.drag(pulled)
            state.release(complete: completes, onCommitMonth: { _ in }, onLand: { landed.append($0) })
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertFalse(state.isAnimating)
            XCTAssertEqual(landed, [completes ? jan : dec])
        }
    }

    func testDraggedPageFollowsFingerAndFallsBackOrTurns() {
        let state = MonthPageTurn(duration: Motion.deskPadTurnDuration)
        let dec = LocalDay(year: 2026, month: 12, day: 1), nov = LocalDay(year: 2026, month: 11, day: 1)
        var committed: [LocalDay] = []

        state.beginDrag(from: dec, to: nov)
        XCTAssertEqual(state.progress, 1)
        state.drag(0.25)
        XCTAssertEqual(state.progress, 0.75)
        state.release(complete: false, onCommitMonth: { committed.append($0) }, onLand: { _ in })
        XCTAssertEqual(state.progress, 1)
        XCTAssertEqual(committed, [])

        state.beginDrag(from: nov, to: dec)
        state.drag(0.5)
        XCTAssertEqual(state.progress, 0.5)
        state.release(complete: true, onCommitMonth: { committed.append($0) }, onLand: { _ in })
        XCTAssertEqual(state.progress, 1)
        XCTAssertEqual(committed, [dec])

        // Pulling back past the start turns the other way instead of doing nothing.
        state.drag(by: -20, from: dec, isRegular: false)
        XCTAssertTrue(state.isForward)
        state.drag(by: 140, from: dec, isRegular: false)
        XCTAssertFalse(state.isForward)
        // The 20 points it took to grab the page don't count, so it lifts from flat instead of jumping.
        XCTAssertEqual(state.progress, 1 - 120.0 / 280, accuracy: 0.0001)
        state.release(complete: true, onCommitMonth: { committed.append($0) })
        XCTAssertEqual(committed, [dec, nov])

        state.drag(by: -20, from: dec, isRegular: false)
        XCTAssertEqual(state.progress, 0)
        state.cancel()
        XCTAssertFalse(state.isAnimating)
    }

    func testDeleteProjectConfirmationMentionsSubscriptions() async throws {
        let (model, store) = try await makeModel()
        let work = try await store.api.createProject(CreateProjectInput(name: "工具"))
        await model.reloadData()
        let emptyProject = try XCTUnwrap(model.project(work.id))
        XCTAssertFalse(model.deleteProjectConfirmationMessage(for: emptyProject).contains("訂閱"))

        _ = try await store.api.createTask(CreateTaskInput(
            projectId: work.id,
            title: "筆記工具",
            schedule: .allDay(model.today),
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "10", currency: "USD")
        ))
        await model.reloadData()
        let withSubOnly = try XCTUnwrap(model.project(work.id))
        let msgSubOnly = model.deleteProjectConfirmationMessage(for: withSubOnly)
        XCTAssertTrue(msgSubOnly.contains("1 項訂閱"), msgSubOnly)

        _ = try await store.api.createTask(CreateTaskInput(
            projectId: work.id,
            title: "一般任務"
        ))
        await model.reloadData()
        let withBoth = try XCTUnwrap(model.project(work.id))
        let msgBoth = model.deleteProjectConfirmationMessage(for: withBoth)
        XCTAssertTrue(msgBoth.contains("1 項任務"), msgBoth)
        XCTAssertTrue(msgBoth.contains("1 項訂閱"), msgBoth)
    }

    func testIconEncodingRespectsSizeAndBase64Limit() async throws {
        // Generate a large high-frequency noisy non-square image (640x400) to stress JPEG encoding.
        let size = CGSize(width: 640, height: 400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let noisy = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            var seed: UInt64 = 123456789
            for y in stride(from: 0, to: 400, by: 4) {
                for x in stride(from: 0, to: 640, by: 4) {
                    seed = seed &* 6364136223846793005 &+ 1
                    let r = CGFloat((seed >> 16) & 0xFF) / 255
                    let g = CGFloat((seed >> 24) & 0xFF) / 255
                    let b = CGFloat((seed >> 32) & 0xFF) / 255
                    UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }

        let b64 = try XCTUnwrap(SubscriptionIconCache.encodeSquareJPEG(from: noisy))
        XCTAssertLessThanOrEqual(b64.count, Subscription.maxImageBase64Length)
        XCTAssertTrue(Subscription.isValidBase64Image(b64))

        let maybeDecoded = await SubscriptionIconCache.shared.decodeImage(base64: b64)
        let decoded = try XCTUnwrap(maybeDecoded)
        XCTAssertEqual(decoded.size.width, decoded.size.height)
        XCTAssertLessThanOrEqual(decoded.size.width, CGFloat(SubscriptionIconCache.targetPixelSize))

        // Tiny limit triggers adaptive compression/downscaling and still stays within bound.
        let tight = try XCTUnwrap(SubscriptionIconCache.encodeSquareJPEG(from: noisy, maxBase64Length: 6_000))
        XCTAssertLessThanOrEqual(tight.count, 6_000)
        XCTAssertTrue(Subscription.isValidBase64Image(tight))
    }

    func testAppStoreSearchURLCountryFallbackAndParsing() throws {
        XCTAssertEqual(AppStoreSearchResponse.resolvedCountryCode(locale: Locale(identifier: "zh_TW")), "tw")
        XCTAssertEqual(AppStoreSearchResponse.resolvedCountryCode(locale: Locale(identifier: "ja_JP")), "jp")
        XCTAssertEqual(AppStoreSearchResponse.resolvedCountryCode(locale: Locale(identifier: "en_AQ")), "tw")

        let url = try XCTUnwrap(AppStoreSearchResponse.searchURL(term: "Spotify", country: "tw", limit: 12))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "itunes.apple.com")
        XCTAssertEqual(components.path, "/search")
        let queryMap = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryMap, ["term": "Spotify", "entity": "software", "limit": "12", "country": "tw"])
        XCTAssertNil(AppStoreSearchResponse.searchURL(term: "   ", country: "tw"))

        let sampleJSON = """
        {
          "resultCount": 4,
          "results": [
            {
              "trackId": 324684580,
              "trackName": "Spotify: Music and Podcasts",
              "artworkUrl512": "https://is1-ssl.mzstatic.com/image/512.jpg",
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/100.jpg"
            },
            {
              "trackId": 324684580,
              "trackName": "Spotify Duplicate",
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/dup.jpg"
            },
            {
              "trackId": 1002,
              "trackName": "Insecure App",
              "artworkUrl100": "http://example.com/icon.jpg"
            },
            {
              "trackId": 1003,
              "trackName": "Fallback Artwork App",
              "artworkUrl60": "https://is1-ssl.mzstatic.com/image/60.jpg"
            }
          ]
        }
        """.data(using: .utf8)!

        let parsed = try AppStoreSearchResponse.parse(data: sampleJSON)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].id, 324684580)
        XCTAssertEqual(parsed[0].name, "Spotify: Music and Podcasts")
        XCTAssertEqual(parsed[0].artworkURL.absoluteString, "https://is1-ssl.mzstatic.com/image/512.jpg")
        XCTAssertEqual(parsed[1].id, 1003)
        XCTAssertEqual(parsed[1].artworkURL.absoluteString, "https://is1-ssl.mzstatic.com/image/60.jpg")
    }

    func testStubAppStoreSearchReturnsValidLocalEncodedIcon() async throws {
        let results = try await StubAppStoreIconSearch.shared.search(term: "音樂")
        XCTAssertFalse(results.isEmpty)
        let first = try XCTUnwrap(results.first)
        let b64 = try await StubAppStoreIconSearch.shared.fetchEncodedIcon(for: first)
        XCTAssertTrue(Subscription.isValidBase64Image(b64))
        XCTAssertLessThanOrEqual(b64.count, Subscription.maxImageBase64Length)
    }
}
