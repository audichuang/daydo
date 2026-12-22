import Foundation
import Testing
@testable import DayDoCore

private actor RecordingAuthTransport: SyncTransport {
    struct RecordedRequest: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let bodyJSON: [String: SyncJSONValue]?
    }

    var requests: [RecordedRequest] = []
    private let handler: @Sendable (RecordedRequest) async throws -> SyncHTTPResponse

    init(handler: @escaping @Sendable (RecordedRequest) async throws -> SyncHTTPResponse) {
        self.handler = handler
    }

    func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async throws -> SyncHTTPResponse {
        let bodyJSON = body.flatMap { try? JSONDecoder().decode([String: SyncJSONValue].self, from: $0) }
        let req = RecordedRequest(method: method, path: path, headers: headers, bodyJSON: bodyJSON)
        requests.append(req)
        return try await handler(req)
    }

    func allRequests() -> [RecordedRequest] {
        requests
    }
}

private func jsonHTTP(_ status: Int, _ object: Any) -> SyncHTTPResponse {
    let data = try! JSONSerialization.data(withJSONObject: object)
    return SyncHTTPResponse(status: status, body: data)
}

@Suite struct AuthAccountLinkTests {
    private func makeEngine(
        tokenStore: InMemorySyncTokenStore = InMemorySyncTokenStore(accessToken: "acc-1", refreshToken: "ref-1"),
        deviceName: String? = nil,
        handler: @escaping @Sendable (RecordingAuthTransport.RecordedRequest) async throws -> SyncHTTPResponse
    ) throws -> (SyncEngine, RecordingAuthTransport, InMemorySyncTokenStore) {
        let db = try AppDatabase.inMemory()
        let transport = RecordingAuthTransport(handler: handler)
        let engine = SyncEngine(database: db, transport: transport, tokenStore: tokenStore, deviceName: deviceName)
        return (engine, transport, tokenStore)
    }

    @Test func startEmailSignInAndEmailVerifySignIn() async throws {
        let (engine, transport, tokens) = try makeEngine(
            tokenStore: InMemorySyncTokenStore()
        ) { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/email/start"):
                if req.bodyJSON?["email"]?.stringValue == "bad" {
                    return jsonHTTP(400, ["error": "A valid email and deviceId are required"])
                }
                return jsonHTTP(202, ["sent": true])
            case ("POST", "/auth/email/verify"):
                if req.bodyJSON?["code"]?.stringValue != "123456" {
                    return jsonHTTP(401, ["error": "Invalid or expired code"])
                }
                return jsonHTTP(200, [
                    "accessToken": "email-acc",
                    "refreshToken": "email-ref",
                    "user": ["id": "u-email-1"],
                    "isNewAccount": true,
                    "hasData": false,
                    "meMemberId": NSNull(),
                    "inboxProjectId": NSNull(),
                    "avatarUrl": NSNull(),
                ])
            case ("POST", "/sync/push"):
                var results: [[String: Any]] = []
                if case let .array(ops) = req.bodyJSON?["ops"] {
                    for op in ops {
                        if case let .object(dict) = op, let opId = dict["opId"]?.stringValue {
                            results.append(["opId": opId, "status": "applied"])
                        }
                    }
                }
                return jsonHTTP(200, ["results": results, "serverTime": "0000000001000:0000:srv"])
            case ("POST", "/sync/pull"):
                return jsonHTTP(200, ["scopes": [], "members": []])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        await #expect(throws: AuthError.badRequest("A valid email and deviceId are required")) {
            try await engine.startEmailSignIn(email: "bad")
        }

        try await engine.startEmailSignIn(email: "family@example.com")

        await #expect(throws: AuthError.invalidCode) {
            try await engine.signIn(with: .email(email: "family@example.com", code: "000000"))
        }

        _ = try await engine.signIn(with: .email(email: "family@example.com", code: "123456"))
        #expect(try await engine.signedInUserId == "u-email-1")
        #expect(tokens.accessToken == "email-acc")
        #expect(tokens.refreshToken == "email-ref")

        let reqs = await transport.allRequests()
        let startReq = try #require(reqs.first { $0.path == "/auth/email/start" && $0.bodyJSON?["email"]?.stringValue == "family@example.com" })
        #expect(startReq.bodyJSON?["deviceId"]?.stringValue?.isEmpty == false)
    }

    @Test func listIdentitiesAndLinkIdentitySuccessAndConflict() async throws {
        let (engine, transport, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("GET", "/me/identities"):
                return jsonHTTP(200, [
                    ["provider": "apple", "email": "relay@privaterelay.appleid.com", "createdAt": 1000],
                ])
            case ("POST", "/auth/link"):
                let provider = req.bodyJSON?["provider"]?.stringValue
                if provider == "google", req.bodyJSON?["idToken"]?.stringValue == "taken-token" {
                    return jsonHTTP(409, ["error": "identity_in_use"])
                }
                return jsonHTTP(200, [
                    ["provider": "apple", "email": "relay@privaterelay.appleid.com", "createdAt": 1000],
                    ["provider": provider ?? "google", "email": "linked@example.com", "createdAt": 2000],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        let initial = try await engine.listIdentities()
        #expect(initial == [
            LinkedIdentity(provider: .apple, email: "relay@privaterelay.appleid.com", createdAt: 1000),
        ])

        await #expect(throws: AuthError.identityInUse) {
            try await engine.linkIdentity(with: .google(idToken: "taken-token"))
        }
        #expect(AuthError.identityInUse.errorDescription == "這個登入方式已經屬於另一個 DayDo 帳號")

        let afterGoogle = try await engine.linkIdentity(with: .google(idToken: "good-google"))
        #expect(afterGoogle.map(\.provider) == [.apple, .google])

        let afterEmail = try await engine.linkIdentity(with: .email(email: "linked@example.com", code: "654321"))
        #expect(afterEmail.map(\.provider) == [.apple, .email])

        let afterApple = try await engine.linkIdentity(with: .apple(identityToken: "id-tok", nonce: "raw-nonce"))
        #expect(afterApple.count == 2)

        let linkReqs = await transport.allRequests().filter { $0.path == "/auth/link" }
        #expect(linkReqs.count == 4)
        #expect(linkReqs[1].bodyJSON?["provider"]?.stringValue == "google")
        #expect(linkReqs[1].bodyJSON?["idToken"]?.stringValue == "good-google")
        #expect(linkReqs[2].bodyJSON?["provider"]?.stringValue == "email")
        #expect(linkReqs[2].bodyJSON?["email"]?.stringValue == "linked@example.com")
        #expect(linkReqs[2].bodyJSON?["code"]?.stringValue == "654321")
        #expect(linkReqs[3].bodyJSON?["provider"]?.stringValue == "apple")
        #expect(linkReqs[3].bodyJSON?["identityToken"]?.stringValue == "id-tok")
        #expect(linkReqs[3].bodyJSON?["nonce"]?.stringValue == "raw-nonce")
    }

    @Test func linkInvalidEmailCode401DoesNotRefreshOrSignOut() async throws {
        let (engine, transport, tokens) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                return jsonHTTP(401, ["error": "Invalid or expired code"])
            default:
                return jsonHTTP(500, ["error": "unexpected \(req.path)"])
            }
        }

        await #expect(throws: AuthError.invalidCode) {
            try await engine.linkIdentity(with: .email(email: "a@example.com", code: "000000"))
        }

        // Must NOT have called /auth/refresh, must NOT have retried /auth/link, and must keep tokens!
        let reqs = await transport.allRequests()
        #expect(reqs.map(\.path) == ["/auth/link"])
        #expect(tokens.accessToken == "acc-1")
        #expect(tokens.refreshToken == "ref-1")
    }

    @Test func linkExpiredAccessToken401RefreshesAndRetries() async throws {
        let (engine, transport, tokens) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                if req.headers["Authorization"] == "Bearer acc-1" {
                    return jsonHTTP(401, ["error": "Unauthorized"])
                }
                return jsonHTTP(200, [
                    ["provider": "apple", "createdAt": 1000],
                    ["provider": "email", "email": "a@example.com", "createdAt": 2000],
                ])
            case ("POST", "/auth/refresh"):
                return jsonHTTP(200, [
                    "accessToken": "acc-2",
                    "refreshToken": "ref-2",
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        let linked = try await engine.linkIdentity(with: .email(email: "a@example.com", code: "123456"))
        #expect(linked.map(\.provider) == [.apple, .email])
        #expect(tokens.accessToken == "acc-2")
        #expect(tokens.refreshToken == "ref-2")
        #expect(await transport.allRequests().map(\.path) == ["/auth/link", "/auth/refresh", "/auth/link"])
    }

    @Test func emailAccountSwitchSendsVerifyOnceAndCancelPreservesLocalData() async throws {
        let db = try AppDatabase.inMemory()
        let api = LocalDayDoAPI(database: db, attachmentsDirectory: FileManager.default.temporaryDirectory)
        let tokens = InMemorySyncTokenStore()

        actor SingleUseEmailServer {
            var verifyCalls = 0
            var refreshCalls = 0
            var failRefresh = false
            var refreshHasData = false

            func setRefreshBehavior(fail: Bool, hasData: Bool) {
                failRefresh = fail
                refreshHasData = hasData
            }

            func handle(_ req: RecordingAuthTransport.RecordedRequest) -> SyncHTTPResponse {
                switch (req.method, req.path) {
                case ("POST", "/auth/apple"):
                    return jsonHTTP(200, [
                        "accessToken": "acc-a",
                        "refreshToken": "ref-a",
                        "user": ["id": "user-a"],
                        "isNewAccount": true,
                        "hasData": false,
                        "meMemberId": NSNull(),
                        "inboxProjectId": NSNull(),
                        "avatarUrl": NSNull(),
                    ])
                case ("POST", "/auth/email/verify"):
                    verifyCalls += 1
                    // Server consumes the one-time 6-digit code on the first verify call.
                    guard verifyCalls == 1 else {
                        return jsonHTTP(401, ["error": "Invalid or expired code"])
                    }
                    return jsonHTTP(200, [
                        "accessToken": "acc-b",
                        "refreshToken": "ref-b",
                        "user": ["id": "user-b"],
                        "isNewAccount": true,
                        "hasData": false,
                        "meMemberId": NSNull(),
                        "inboxProjectId": NSNull(),
                        "avatarUrl": NSNull(),
                    ])
                case ("POST", "/auth/refresh"):
                    refreshCalls += 1
                    if failRefresh {
                        return jsonHTTP(500, ["error": "Temporary refresh failure"])
                    }
                    return jsonHTTP(200, [
                        "accessToken": "acc-b-fresh",
                        "refreshToken": "ref-b-fresh",
                        "hasData": refreshHasData,
                        "meMemberId": refreshHasData ? "srv-me-b" : NSNull(),
                        "inboxProjectId": refreshHasData ? "srv-inbox-b" : NSNull(),
                        "avatarUrl": NSNull(),
                    ])
                case ("POST", "/sync/push"):
                    var results: [[String: Any]] = []
                    if case let .array(ops) = req.bodyJSON?["ops"] {
                        for op in ops {
                            if case let .object(dict) = op, let opId = dict["opId"]?.stringValue {
                                results.append(["opId": opId, "status": "applied"])
                            }
                        }
                    }
                    return jsonHTTP(200, ["results": results, "serverTime": "0000000001000:0000:srv"])
                case ("POST", "/sync/pull"):
                    return jsonHTTP(200, ["scopes": [], "members": []])
                default:
                    return jsonHTTP(404, ["error": "Not found"])
                }
            }
        }

        let server = SingleUseEmailServer()
        let transport = RecordingAuthTransport { req in
            await server.handle(req)
        }
        let engine = SyncEngine(database: db, transport: transport, tokenStore: tokens)

        // User A signs in and creates a local task, then loses tokens (forced sign-out state).
        _ = try await engine.signIn(with: .apple(identityToken: "a-tok", nonce: "a-nonce"))
        let savedTask = try await api.createTask(CreateTaskInput(title: "帳號 A 的本地任務"))
        tokens.accessToken = nil
        tokens.refreshToken = nil
        #expect(try await engine.signedInUserId == "user-a")

        // Signing in with User B's one-time email code consumes the code once and surfaces AuthError.differentAccount.
        var capturedAuth: AuthLoginResponse?
        do {
            _ = try await engine.signIn(with: .email(email: "b@example.com", code: "123456"))
            Issue.record("Expected AuthError.differentAccount")
        } catch let AuthError.differentAccount(auth) {
            capturedAuth = auth
        }
        let authB = try #require(capturedAuth)
        #expect(authB.user.id == "user-b")
        #expect(authB.hasData == false)
        #expect(await server.verifyCalls == 1)

        // Cancel branch: User A's local data and signedInUserId remain intact.
        #expect(try await engine.signedInUserId == "user-a")
        let tasksBeforeConfirm = try await api.listTasks(TaskQuery(includeCompleted: true))
        #expect(tasksBeforeConfirm.contains { $0.id == savedTask.id })

        // Confirm branch when /auth/refresh fails: must NOT wipe User A's local data.
        await server.setRefreshBehavior(fail: true, hasData: false)
        var refreshFailed = false
        do {
            _ = try await engine.completeSignIn(with: authB)
            Issue.record("Expected refresh failure")
        } catch SyncError.retryable {
            refreshFailed = true
        }
        #expect(refreshFailed)
        #expect(try await engine.signedInUserId == "user-a")
        #expect((try await api.listTasks(TaskQuery(includeCompleted: true))).contains { $0.id == savedTask.id })

        // Confirm branch when another device finished initial sync in the meantime (`hasData` flipped to true):
        // completeSignIn refreshes via /auth/refresh first, wipes User A, does NOT bootstrap duplicate default lists,
        // and does NOT re-send /auth/email/verify.
        await server.setRefreshBehavior(fail: false, hasData: true)
        _ = try await engine.completeSignIn(with: authB)
        #expect(try await engine.signedInUserId == "user-b")
        #expect(tokens.accessToken == "acc-b-fresh")
        #expect(tokens.refreshToken == "ref-b-fresh")
        #expect(await server.verifyCalls == 1)
        #expect(await server.refreshCalls == 2)
        // Because fresh `hasData` was true and local DB was wiped, no default inbox/lists were bootstrapped locally.
        #expect(try await api.listProjects(includeArchived: true).isEmpty)
        let tasksAfterConfirm = try await api.listTasks(TaskQuery(includeCompleted: true))
        #expect(!tasksAfterConfirm.contains { $0.id == savedTask.id })
    }

    @Test func link5xxOrLostResponseConfirmsViaIdentitiesEndpoint() async throws {
        // 1. Email POST /auth/link fails with 500, GET /me/identities has the exact email -> succeeds.
        let (engineEmailOk, transportEmailOk, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                return jsonHTTP(500, ["error": "D1 timeout"])
            case ("GET", "/me/identities"):
                return jsonHTTP(200, [
                    ["provider": "apple", "createdAt": 1000],
                    ["provider": "email", "email": "me@example.com", "createdAt": 2000],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        let confirmed = try await engineEmailOk.linkIdentity(with: .email(email: "Me@Example.com ", code: "123456"))
        #expect(confirmed.map(\.provider) == [.apple, .email])
        #expect(await transportEmailOk.allRequests().map(\.path) == ["/auth/link", "/me/identities"])

        // 2. Email POST /auth/link fails with 500, GET /me/identities has a DIFFERENT email -> unconfirmed (NOT success).
        let otherEmailList = [
            LinkedIdentity(provider: .apple, email: nil, createdAt: 1000),
            LinkedIdentity(provider: .email, email: "other@example.com", createdAt: 2000),
        ]
        let (engineOtherEmail, _, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                return jsonHTTP(500, ["error": "D1 timeout"])
            case ("GET", "/me/identities"):
                return jsonHTTP(200, [
                    ["provider": "apple", "createdAt": 1000],
                    ["provider": "email", "email": "other@example.com", "createdAt": 2000],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }
        await #expect(throws: AuthError.linkUnconfirmed(otherEmailList)) {
            try await engineOtherEmail.linkIdentity(with: .email(email: "me@example.com", code: "123456"))
        }

        // 3. Google POST /auth/link fails with 500, GET /me/identities already contains a Google identity
        // (which could be a different Google account linked on another device) -> unconfirmed (NOT success).
        let googleList = [
            LinkedIdentity(provider: .apple, email: nil, createdAt: 1000),
            LinkedIdentity(provider: .google, email: "someone-else@gmail.com", createdAt: 1500),
        ]
        let (engineGoogle, _, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                return jsonHTTP(500, ["error": "D1 timeout"])
            case ("GET", "/me/identities"):
                return jsonHTTP(200, [
                    ["provider": "apple", "createdAt": 1000],
                    ["provider": "google", "email": "someone-else@gmail.com", "createdAt": 1500],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }
        await #expect(throws: AuthError.linkUnconfirmed(googleList)) {
            try await engineGoogle.linkIdentity(with: .google(idToken: "my-google-token"))
        }

        // 4. Apple POST /auth/link drops connection, GET /me/identities contains an Apple identity -> unconfirmed.
        let appleList = [
            LinkedIdentity(provider: .google, email: "me@gmail.com", createdAt: 1000),
            LinkedIdentity(provider: .apple, email: "other@privaterelay.appleid.com", createdAt: 1500),
        ]
        let (engineApple, _, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                throw URLError(.networkConnectionLost)
            case ("GET", "/me/identities"):
                return jsonHTTP(200, [
                    ["provider": "google", "email": "me@gmail.com", "createdAt": 1000],
                    ["provider": "apple", "email": "other@privaterelay.appleid.com", "createdAt": 1500],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }
        await #expect(throws: AuthError.linkUnconfirmed(appleList)) {
            try await engineApple.linkIdentity(with: .apple(identityToken: "tok", nonce: "n"))
        }

        // 5. Both POST /auth/link and fallback GET /me/identities fail -> surfaces retryable error.
        let (engineBothLost, transportBothLost, _) = try makeEngine { req in
            switch (req.method, req.path) {
            case ("POST", "/auth/link"):
                throw URLError(.networkConnectionLost)
            case ("GET", "/me/identities"):
                throw URLError(.notConnectedToInternet)
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        var caughtRetryable = false
        do {
            _ = try await engineBothLost.linkIdentity(with: .email(email: "me@example.com", code: "123456"))
            Issue.record("Expected retryable error when both link and identities check fail")
        } catch SyncError.retryable {
            caughtRetryable = true
        }
        #expect(caughtRetryable)
        #expect(await transportBothLost.allRequests().map(\.path) == ["/auth/link", "/me/identities"])
    }

    @Test func credentialErrorsUseFixedLocalizedChineseMessage() {
        #expect(AuthError.invalidCredentials("Nonce mismatch").errorDescription == "驗證失敗，請再試一次")
        #expect(AuthError.badRequest("Invalid JSON body").errorDescription == "驗證失敗，請再試一次")
        #expect(AuthError.invalidCode.errorDescription == "驗證碼錯誤或已過期，請再試一次")
        #expect(AuthError.identityInUse.errorDescription == "這個登入方式已經屬於另一個 DayDo 帳號")
        #expect(AuthError.linkUnconfirmed([]).errorDescription == "無法確認是否已連結，請看上方清單")
        #expect(AuthError.registrationClosed.errorDescription == "目前不開放新帳號，請用原本的登入方式登入")
    }

    @Test func authAndRefreshRequestsCarryDeviceNameWhenSetAndOmitWhenNil() async throws {
        func makeHandler() -> @Sendable (RecordingAuthTransport.RecordedRequest) async throws -> SyncHTTPResponse {
            return { req in
                switch (req.method, req.path) {
                case ("POST", "/auth/google"), ("POST", "/auth/apple"), ("POST", "/auth/email/verify"):
                    return jsonHTTP(200, [
                        "accessToken": "acc-1",
                        "refreshToken": "ref-1",
                        "user": ["id": "u-1"],
                        "isNewAccount": true,
                        "hasData": false,
                        "meMemberId": NSNull(),
                        "inboxProjectId": NSNull(),
                        "avatarUrl": NSNull(),
                    ])
                case ("POST", "/auth/refresh"):
                    return jsonHTTP(200, [
                        "accessToken": "acc-2",
                        "refreshToken": "ref-2",
                        "hasData": false,
                        "meMemberId": NSNull(),
                        "inboxProjectId": NSNull(),
                        "avatarUrl": NSNull(),
                    ])
                case ("POST", "/sync/push"):
                    var results: [[String: Any]] = []
                    if case let .array(ops) = req.bodyJSON?["ops"] {
                        for op in ops {
                            if case let .object(dict) = op, let opId = dict["opId"]?.stringValue {
                                results.append(["opId": opId, "status": "applied"])
                            }
                        }
                    }
                    return jsonHTTP(200, ["results": results, "serverTime": "0000000001000:0000:srv"])
                case ("POST", "/sync/pull"):
                    return jsonHTTP(200, ["scopes": [], "members": []])
                case ("GET", "/me/identities"):
                    if req.headers["Authorization"] == "Bearer acc-1" {
                        return jsonHTTP(401, ["error": "Unauthorized"])
                    }
                    return jsonHTTP(200, [])
                default:
                    return jsonHTTP(204, [:])
                }
            }
        }

        // 1. With deviceName set via DeviceStore.makeSyncEngine
        let storeNamed = try DeviceStore.inMemory()
        let transportNamed = RecordingAuthTransport(handler: makeHandler())
        let engineNamed = storeNamed.makeSyncEngine(
            transport: transportNamed,
            tokenStore: InMemorySyncTokenStore(),
            attachToAPI: false,
            deviceName: "Mac"
        )
        _ = try await engineNamed.signIn(with: .google(idToken: "g-1"))
        _ = try await engineNamed.signIn(with: .apple(identityToken: "a-1", nonce: "n-1"))
        _ = try await engineNamed.signIn(with: .email(email: "a@example.com", code: "123456"))
        // Refresh path #1: performTokenRefresh (triggered by 401 on authorized request)
        _ = try await engineNamed.listIdentities()
        // Refresh path #2: refreshLoginState
        _ = try await engineNamed.refreshLoginState(for: AuthLoginResponse(
            accessToken: "acc-p",
            refreshToken: "ref-p",
            user: AuthLoginUser(id: "u-2"),
            isNewAccount: false,
            hasData: false,
            meMemberId: nil,
            inboxProjectId: nil,
            avatarUrl: nil
        ))

        let namedReqs = await transportNamed.allRequests()
        for path in ["/auth/google", "/auth/apple", "/auth/email/verify"] {
            let req = try #require(namedReqs.first { $0.path == path })
            #expect(req.bodyJSON?["deviceName"]?.stringValue == "Mac")
        }
        let namedRefreshes = namedReqs.filter { $0.path == "/auth/refresh" }
        #expect(namedRefreshes.count == 2)
        for req in namedRefreshes {
            #expect(req.bodyJSON?["deviceName"]?.stringValue == "Mac")
        }

        // 2. With deviceName nil -> key must be omitted from JSON
        let storeNil = try DeviceStore.inMemory()
        let transportNil = RecordingAuthTransport(handler: makeHandler())
        let engineNil = storeNil.makeSyncEngine(
            transport: transportNil,
            tokenStore: InMemorySyncTokenStore(),
            attachToAPI: false
        )
        _ = try await engineNil.signIn(with: .google(idToken: "g-1"))
        _ = try await engineNil.listIdentities()
        _ = try await engineNil.refreshLoginState(for: AuthLoginResponse(
            accessToken: "acc-p",
            refreshToken: "ref-p",
            user: AuthLoginUser(id: "u-2"),
            isNewAccount: false,
            hasData: false,
            meMemberId: nil,
            inboxProjectId: nil,
            avatarUrl: nil
        ))

        let nilReqs = await transportNil.allRequests()
        let googleNil = try #require(nilReqs.first { $0.path == "/auth/google" })
        #expect(googleNil.bodyJSON?["deviceName"] == nil)
        let nilRefreshes = nilReqs.filter { $0.path == "/auth/refresh" }
        #expect(nilRefreshes.count == 2)
        for req in nilRefreshes {
            #expect(req.bodyJSON?["deviceName"] == nil)
        }
    }

    @Test func listConnectionsDecodesSkipsUnknownKindAndMarksCurrentDeviceLocally() async throws {
        let db = try AppDatabase.inMemory()
        let localDeviceId = try await db.writer.write { db in
            try HLC.ensureDeviceId(in: db)
        }
        let transport = RecordingAuthTransport { req in
            switch (req.method, req.path) {
            case ("GET", "/me/connections"):
                return jsonHTTP(200, [
                    [
                        "id": "other-ipad",
                        "kind": "device",
                        "name": "iPad",
                        "lastUsedAt": 5000,
                        // Must be ignored (client computes isCurrentDevice from localDeviceId)
                        "isCurrentDevice": true,
                    ],
                    [
                        "id": localDeviceId.uppercased(),
                        "kind": "device",
                        "name": NSNull(),
                        "lastUsedAt": 4000,
                        "isCurrentDevice": false,
                    ],
                    [
                        "id": "future-1",
                        "kind": "webhook_v2",
                        "extraField": 123,
                    ],
                    [
                        "id": "mcp-claude",
                        "kind": "mcp",
                        "name": "Claude",
                        "lastUsedAt": 3000,
                    ],
                    [
                        "id": localDeviceId,
                        "kind": "mcp",
                        "name": NSNull(),
                        "lastUsedAt": 2000,
                    ],
                ])
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }
        let engine = SyncEngine(
            database: db,
            transport: transport,
            tokenStore: InMemorySyncTokenStore(accessToken: "acc-1", refreshToken: "ref-1")
        )

        let list = try await engine.listConnections()
        #expect(list == [
            AccountConnection(id: "other-ipad", kind: .device, name: "iPad", lastUsedAt: 5000, isCurrentDevice: false),
            AccountConnection(id: localDeviceId.uppercased(), kind: .device, name: nil, lastUsedAt: 4000, isCurrentDevice: true),
            AccountConnection(id: "mcp-claude", kind: .mcp, name: "Claude", lastUsedAt: 3000, isCurrentDevice: false),
            AccountConnection(id: localDeviceId, kind: .mcp, name: nil, lastUsedAt: 2000, isCurrentDevice: false),
        ])
    }

    @Test func revokeConnectionPercentEncodesPathComponent() async throws {
        let (engine, transport, _) = try makeEngine { req in
            switch req.method {
            case "DELETE":
                return SyncHTTPResponse(status: 204, body: Data())
            default:
                return jsonHTTP(404, ["error": "Not found"])
            }
        }

        try await engine.revokeConnection(id: "client/a b?c#d+e")
        let reqs = await transport.allRequests()
        #expect(reqs.count == 1)
        #expect(reqs[0].method == "DELETE")
        #expect(reqs[0].path == "/me/connections/client%2Fa%20b%3Fc%23d%2Be")
        #expect(reqs[0].headers["Authorization"] == "Bearer acc-1")
    }

    @Test func signOutSendsLogoutWithCapturedRefreshTokenEvenWhenTransportHangs() async throws {
        actor LogoutGate {
            private var receivedBody: [String: SyncJSONValue]?
            private var receivedHeaders: [String: String]?
            private var arrivalWaiter: CheckedContinuation<Void, Never>?
            private var hangContinuation: CheckedContinuation<Void, Never>?

            func recordAndHang(headers: [String: String], body: [String: SyncJSONValue]?) async {
                receivedHeaders = headers
                receivedBody = body
                arrivalWaiter?.resume()
                arrivalWaiter = nil
                await withCheckedContinuation { cont in
                    hangContinuation = cont
                }
            }

            func waitForArrival() async {
                if receivedBody != nil { return }
                await withCheckedContinuation { cont in
                    arrivalWaiter = cont
                }
            }

            func release() {
                hangContinuation?.resume()
                hangContinuation = nil
            }

            func snapshot() -> ([String: String]?, [String: SyncJSONValue]?) {
                (receivedHeaders, receivedBody)
            }
        }

        let gate = LogoutGate()
        let (engine, _, tokens) = try makeEngine(
            tokenStore: InMemorySyncTokenStore(accessToken: "acc-old", refreshToken: "ref-old")
        ) { req in
            if req.method == "POST" && req.path == "/auth/logout" {
                await gate.recordAndHang(headers: req.headers, body: req.bodyJSON)
                return SyncHTTPResponse(status: 204, body: Data())
            }
            return jsonHTTP(404, ["error": "Not found"])
        }

        // Must return promptly even while POST /auth/logout is hanging indefinitely.
        try await engine.signOut()
        #expect(tokens.accessToken == nil)
        #expect(tokens.refreshToken == nil)

        await gate.waitForArrival()
        let (headers, body) = await gate.snapshot()
        #expect(headers?["Authorization"] == nil)
        #expect(body?["refreshToken"]?.stringValue == "ref-old")

        await gate.release()
    }

    @Test func discardingADeclinedSignInLogsOutOnlyThatSession() async throws {
        let (engine, transport, tokens) = try makeEngine { _ in SyncHTTPResponse(status: 204, body: Data()) }
        let declined = try JSONDecoder().decode(AuthLoginResponse.self, from: jsonHTTP(200, [
            "accessToken": "acc-b", "refreshToken": "ref-b", "user": ["id": "user-b"],
            "isNewAccount": false, "hasData": true,
        ]).body)

        engine.discardPendingSignIn(declined)
        for _ in 0 ..< 100 where await transport.allRequests().isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }

        let requests = await transport.allRequests()
        #expect(requests.map(\.path) == ["/auth/logout"])
        #expect(requests.first?.bodyJSON?["refreshToken"]?.stringValue == "ref-b")
        #expect(tokens.refreshToken == "ref-1")
    }

    @Test func registrationClosedMaps403OnlyForRegistrationClosedError() async throws {
        let (engineClosed, _, _) = try makeEngine(tokenStore: InMemorySyncTokenStore()) { _ in
            jsonHTTP(403, ["error": "registration_closed"])
        }

        await #expect(throws: AuthError.registrationClosed) {
            try await engineClosed.signIn(with: .google(idToken: "new-user-google"))
        }
        await #expect(throws: AuthError.registrationClosed) {
            try await engineClosed.signIn(with: .apple(identityToken: "new-user-apple", nonce: "n"))
        }
        await #expect(throws: AuthError.registrationClosed) {
            try await engineClosed.signIn(with: .email(email: "new@example.com", code: "123456"))
        }

        let (engineOther403, _, _) = try makeEngine(tokenStore: InMemorySyncTokenStore()) { _ in
            jsonHTTP(403, ["error": "account_suspended"])
        }

        var caughtProtocolError = false
        do {
            _ = try await engineOther403.signIn(with: .google(idToken: "suspended"))
            Issue.record("Expected SyncError.protocolError for non-registration_closed 403")
        } catch SyncError.protocolError {
            caughtProtocolError = true
        }
        #expect(caughtProtocolError)
    }
}
