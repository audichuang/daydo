import Foundation

/// Arbitrary JSON value preserving integer vs boolean types for wire serialization.
public enum SyncJSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([SyncJSONValue])
    case object([String: SyncJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([SyncJSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: SyncJSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(b): try container.encode(b)
        case let .int(i): try container.encode(i)
        case let .double(d): try container.encode(d)
        case let .string(s): try container.encode(s)
        case let .array(a): try container.encode(a)
        case let .object(o): try container.encode(o)
        }
    }

    var stringValue: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    var int64Value: Int64? {
        if case let .int(i) = self { return i }
        return nil
    }

    var boolValue: Bool? {
        if case let .bool(b) = self { return b }
        return nil
    }
}

// MARK: - Push Wire Types

struct SyncPushRequest: Encodable, Sendable {
    let deviceId: String
    let ops: [SyncPushOp]
}

struct SyncPushOp: Encodable, Sendable {
    let opId: String
    let hlc: String
    let entity: String
    let entityId: String
    let op: String
    let fields: [String]
    let row: [String: SyncJSONValue]
}

struct SyncPushResponse: Decodable, Sendable {
    let results: [SyncPushOpResult]
    let serverTime: String
}

struct SyncPushOpResult: Decodable, Sendable {
    let opId: String
    let status: String
    let reason: String?
    let row: [String: SyncJSONValue]?
    let clocks: [String: String]?
    let gone: Bool?
}

// MARK: - Pull Wire Types

struct SyncPullRequest: Encodable, Sendable {
    let cursors: [String: Int64]
    let limit: Int
    let backfill: [String]?

    init(cursors: [String: Int64], limit: Int, backfill: [String]? = nil) {
        self.cursors = cursors
        self.limit = limit
        self.backfill = backfill
    }
}

struct SyncPullResponse: Decodable, Sendable {
    let scopes: [SyncPullScope]
    let memberships: [SyncPullMembership]?
    let members: [[String: SyncJSONValue]]?
}

struct SyncPullScope: Decodable, Sendable {
    let scope: String
    let rows: [SyncPullRow]
    let cursor: Int64
    let hasMore: Bool
}

struct SyncPullRow: Decodable, Sendable {
    let entity: String
    let entityId: String?
    let row: [String: SyncJSONValue]?
    let clocks: [String: String]?
    let gone: Bool?
    let serverSeq: Int64
}

struct SyncPullMembership: Decodable, Sendable {
    let projectId: String
    let scope: String
    let role: String
}

// MARK: - Auth Wire Types

struct AuthRefreshRequest: Encodable, Sendable {
    let refreshToken: String
    let deviceName: String?

    init(refreshToken: String, deviceName: String? = nil) {
        self.refreshToken = refreshToken
        self.deviceName = deviceName
    }
}

struct AuthLogoutRequest: Encodable, Sendable {
    let refreshToken: String
}

struct AuthRefreshResponse: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    let hasData: Bool?
    let meMemberId: String?
    let inboxProjectId: String?
    let avatarUrl: String?
}

struct UpdateMeAvatarRequest: Encodable, Sendable {
    let avatarUrl: String
}

struct UpdateMeAvatarResponse: Decodable, Sendable {
    let avatarUrl: String
}

public enum SyncAuthCredential: Sendable, Equatable {
    case google(idToken: String)
    case apple(identityToken: String, nonce: String)
    case email(email: String, code: String)
}

public struct AuthGoogleRequest: Codable, Sendable {
    public let idToken: String
    public let deviceId: String
    public let deviceName: String?

    public init(idToken: String, deviceId: String, deviceName: String? = nil) {
        self.idToken = idToken
        self.deviceId = deviceId
        self.deviceName = deviceName
    }
}

public struct AuthAppleRequest: Codable, Sendable {
    public let identityToken: String
    public let nonce: String
    public let deviceId: String
    public let deviceName: String?

    public init(identityToken: String, nonce: String, deviceId: String, deviceName: String? = nil) {
        self.identityToken = identityToken
        self.nonce = nonce
        self.deviceId = deviceId
        self.deviceName = deviceName
    }
}

public struct AuthEmailStartRequest: Codable, Sendable {
    public let email: String
    public let deviceId: String

    public init(email: String, deviceId: String) {
        self.email = email
        self.deviceId = deviceId
    }
}

public struct AuthEmailVerifyRequest: Codable, Sendable {
    public let email: String
    public let code: String
    public let deviceId: String
    public let deviceName: String?

    public init(email: String, code: String, deviceId: String, deviceName: String? = nil) {
        self.email = email
        self.code = code
        self.deviceId = deviceId
        self.deviceName = deviceName
    }
}

public enum AuthProvider: String, Codable, Sendable, CaseIterable, Hashable {
    case apple
    case google
    case email
}

public struct LinkedIdentity: Codable, Sendable, Equatable, Identifiable {
    public let provider: AuthProvider
    public let email: String?
    public let createdAt: EpochMillis

    public var id: String { "\(provider.rawValue):\(email ?? ""):\(createdAt)" }

    public init(provider: AuthProvider, email: String? = nil, createdAt: EpochMillis) {
        self.provider = provider
        self.email = email
        self.createdAt = createdAt
    }
}

public enum AccountConnectionKind: String, Codable, Sendable, Equatable, Hashable {
    case device
    case mcp
}

public struct AccountConnection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: AccountConnectionKind
    public let name: String?
    public let lastUsedAt: EpochMillis
    public let isCurrentDevice: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case name
        case lastUsedAt
    }

    public init(
        id: String,
        kind: AccountConnectionKind,
        name: String? = nil,
        lastUsedAt: EpochMillis,
        isCurrentDevice: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.lastUsedAt = lastUsedAt
        self.isCurrentDevice = isCurrentDevice
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.kind = try container.decode(AccountConnectionKind.self, forKey: .kind)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.lastUsedAt = try container.decode(EpochMillis.self, forKey: .lastUsedAt)
        self.isCurrentDevice = false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encode(lastUsedAt, forKey: .lastUsedAt)
    }
}

/// Decodes one element of `GET /me/connections`, skipping unknown `kind` values
/// from a newer server without failing the rest of the list.
struct DecodableAccountConnectionEntry: Decodable {
    let connection: AccountConnection?

    private enum KindKey: String, CodingKey {
        case kind
    }

    init(from decoder: Decoder) throws {
        let kindContainer = try decoder.container(keyedBy: KindKey.self)
        let rawKind = try kindContainer.decode(String.self, forKey: .kind)
        guard AccountConnectionKind(rawValue: rawKind) != nil else {
            self.connection = nil
            return
        }
        self.connection = try AccountConnection(from: decoder)
    }
}

struct AuthLinkAppleRequest: Encodable, Sendable {
    let provider = "apple"
    let identityToken: String
    let nonce: String
}

struct AuthLinkGoogleRequest: Encodable, Sendable {
    let provider = "google"
    let idToken: String
}

struct AuthLinkEmailRequest: Encodable, Sendable {
    let provider = "email"
    let email: String
    let code: String
}

struct AuthErrorBody: Decodable, Sendable {
    let error: String?
}

public struct AuthLoginUser: Codable, Sendable, Equatable {
    public let id: String

    public init(id: String) {
        self.id = id
    }
}

public struct AuthLoginResponse: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String
    public let user: AuthLoginUser
    public let isNewAccount: Bool
    public let hasData: Bool
    public let meMemberId: String?
    public let inboxProjectId: String?
    public let avatarUrl: String?
}

// MARK: - Sharing Wire Types

struct CreateInviteRequest: Encodable, Sendable {
    let projectId: String
    let role: String
    let email: String?
}

struct ChangeMemberRoleRequest: Encodable, Sendable {
    let role: String
}

public struct CreatedInvite: Codable, Sendable, Equatable {
    public let code: String
    public let url: String
    public let expiresAt: EpochMillis

    public init(code: String, url: String, expiresAt: EpochMillis) {
        self.code = code
        self.url = url
        self.expiresAt = expiresAt
    }
}

public struct InviteInfo: Codable, Sendable, Equatable {
    public let projectName: String
    public let inviterName: String
    public let role: String
    public let expiresAt: EpochMillis

    public init(projectName: String, inviterName: String, role: String, expiresAt: EpochMillis) {
        self.projectName = projectName
        self.inviterName = inviterName
        self.role = role
        self.expiresAt = expiresAt
    }
}

public struct AcceptedInvite: Codable, Sendable, Equatable {
    public let projectId: String
    public let scope: String
    public let role: String

    public init(projectId: String, scope: String, role: String) {
        self.projectId = projectId
        self.scope = scope
        self.role = role
    }
}
