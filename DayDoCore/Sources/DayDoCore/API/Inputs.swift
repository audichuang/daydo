import Foundation

/// Three-state field for partial updates: key absent (leave alone), JSON
/// `null` (clear), or a value (set).
public enum Patch<Value: Codable & Sendable & Hashable>: Hashable, Sendable {
    case unset
    case clear
    case set(Value)

    public var isUnset: Bool { if case .unset = self { return true } else { return false } }
    public var value: Value? { if case let .set(v) = self { return v } else { return nil } }
}

extension Patch: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self = c.decodeNil() ? .clear : .set(try c.decode(Value.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .unset, .clear: try c.encodeNil()
        case let .set(v): try c.encode(v)
        }
    }
}

extension KeyedDecodingContainer {
    public func decode<V>(_ type: Patch<V>.Type, forKey key: Key) throws -> Patch<V> {
        guard contains(key) else { return .unset }
        return try decodeNil(forKey: key) ? .clear : .set(try decode(V.self, forKey: key))
    }
}

extension KeyedEncodingContainer {
    public mutating func encode<V>(_ value: Patch<V>, forKey key: Key) throws {
        switch value {
        case .unset: break
        case .clear: try encodeNil(forKey: key)
        case let .set(v): try encode(v, forKey: key)
        }
    }
}

public struct CreateTaskInput: Codable, Hashable, Sendable {
    /// Defaults to the inbox.
    public var projectId: String?
    public var title: String
    public var content: String?
    public var priority: Priority?
    /// TickTick-style schedule: ISO 8601 date-times (with or without offset)
    /// or plain dates for all-day; `due` is the end (inclusive day for all-day).
    public var start: String?
    public var due: String?
    public var allDay: Bool?
    public var timeZone: String?
    /// Precise alternative to start/due used by the app UI; wins if present.
    public var schedule: Schedule?
    /// Trigger strings, e.g. ["TRIGGER:-PT15M"]. `reminder` accepts the
    /// comma-separated form used by ticktick-mcp.
    public var reminders: [String]?
    public var reminder: String?
    public var `repeat`: String?
    public var repeatFrom: String?
    public var subtasks: [String]?
    public var tags: [String]?
    public var assigneeId: String?
    public var countdown: Bool?
    public var subscription: Subscription?
    public var sourceRaw: String?
    public var importNote: String?

    /// JSON uses `timezone` like ticktick-mcp.
    enum CodingKeys: String, CodingKey {
        case projectId, title, content, priority, start, due, allDay, schedule, reminders, reminder, `repeat`, repeatFrom
        case subtasks, tags, assigneeId, countdown, subscription, sourceRaw, importNote
        case timeZone = "timezone"
    }

    public init(projectId: String? = nil, title: String, content: String? = nil, priority: Priority? = nil,
                start: String? = nil, due: String? = nil, allDay: Bool? = nil, timeZone: String? = nil,
                schedule: Schedule? = nil, reminders: [String]? = nil, reminder: String? = nil, repeat: String? = nil,
                repeatFrom: String? = nil,
                subtasks: [String]? = nil, tags: [String]? = nil, assigneeId: String? = nil,
                countdown: Bool? = nil, subscription: Subscription? = nil,
                sourceRaw: String? = nil, importNote: String? = nil) {
        self.projectId = projectId; self.title = title; self.content = content; self.priority = priority
        self.start = start; self.due = due; self.allDay = allDay; self.timeZone = timeZone; self.schedule = schedule
        self.reminders = reminders; self.reminder = reminder; self.repeat = `repeat`; self.repeatFrom = repeatFrom; self.subtasks = subtasks
        self.tags = tags; self.assigneeId = assigneeId; self.countdown = countdown; self.subscription = subscription
        self.sourceRaw = sourceRaw; self.importNote = importNote
    }
}

extension CreateTaskInput {
    /// Copy of an existing task for "duplicate task". The stored rule may predate strict
    /// write validation (COUNT, ordinal BYDAY), so it is re-emitted through the lenient parser.
    public init(duplicating task: TodoTask) {
        let normalizedRepeat = task.repeat.flatMap(Recurrence.init(rrule:))?.rrule
        self.init(projectId: task.projectId, title: task.title, content: task.content, priority: task.priority,
                  schedule: task.schedule, reminders: task.reminders, repeat: normalizedRepeat,
                  repeatFrom: normalizedRepeat != nil ? task.repeatFrom : nil,
                  subtasks: task.items.map(\.title), tags: task.tags, countdown: task.countdown,
                  subscription: task.subscription)
    }
}

public struct UpdateTaskInput: Codable, Hashable, Sendable {
    public var taskId: String
    public var projectId: String?
    public var title: String?
    public var content: String?
    public var priority: Priority?
    /// Setting `start` rebuilds the schedule from start/due/all_day/time_zone;
    /// `null` or "" clears the date. `due` alone only moves the end.
    public var start: Patch<String> = .unset
    public var due: Patch<String> = .unset
    public var allDay: Bool?
    public var timeZone: String?
    /// Precise alternative used by the UI; wins over start/due.
    public var schedule: Patch<Schedule> = .unset
    public var reminders: [String]?
    public var reminder: String?
    /// RRULE; null or "" clears.
    public var `repeat`: Patch<String> = .unset
    /// "completion" or null/"" (resets to scheduled due date).
    public var repeatFrom: Patch<String> = .unset
    /// Replaces the whole checklist when present.
    public var subtasks: [String]?
    public var tags: [String]?
    public var assigneeId: Patch<String> = .unset
    public var countdown: Bool?
    public var subscription: Patch<Subscription> = .unset

    public init(taskId: String) { self.taskId = taskId }

    enum CodingKeys: String, CodingKey {
        case taskId, projectId, title, content, priority, start, due, allDay, schedule
        case timeZone = "timezone"
        case reminders, reminder, `repeat`, repeatFrom, subtasks, tags, assigneeId, countdown, subscription
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskId = try c.decode(String.self, forKey: .taskId)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        content = try c.decodeIfPresent(String.self, forKey: .content)
        priority = try c.decodeIfPresent(Priority.self, forKey: .priority)
        start = try c.decode(Patch<String>.self, forKey: .start)
        due = try c.decode(Patch<String>.self, forKey: .due)
        allDay = try c.decodeIfPresent(Bool.self, forKey: .allDay)
        timeZone = try c.decodeIfPresent(String.self, forKey: .timeZone)
        schedule = try c.decode(Patch<Schedule>.self, forKey: .schedule)
        reminders = try c.decodeIfPresent([String].self, forKey: .reminders)
        reminder = try c.decodeIfPresent(String.self, forKey: .reminder)
        `repeat` = try c.decode(Patch<String>.self, forKey: .repeat)
        repeatFrom = try c.decode(Patch<String>.self, forKey: .repeatFrom)
        subtasks = try c.decodeIfPresent([String].self, forKey: .subtasks)
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        assigneeId = try c.decode(Patch<String>.self, forKey: .assigneeId)
        countdown = try c.decodeIfPresent(Bool.self, forKey: .countdown)
        subscription = try c.decode(Patch<Subscription>.self, forKey: .subscription)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taskId, forKey: .taskId)
        try c.encodeIfPresent(projectId, forKey: .projectId)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(content, forKey: .content)
        try c.encodeIfPresent(priority, forKey: .priority)
        try c.encode(start, forKey: .start)
        try c.encode(due, forKey: .due)
        try c.encodeIfPresent(allDay, forKey: .allDay)
        try c.encodeIfPresent(timeZone, forKey: .timeZone)
        try c.encode(schedule, forKey: .schedule)
        try c.encodeIfPresent(reminders, forKey: .reminders)
        try c.encodeIfPresent(reminder, forKey: .reminder)
        try c.encode(`repeat`, forKey: .repeat)
        try c.encode(repeatFrom, forKey: .repeatFrom)
        try c.encodeIfPresent(subtasks, forKey: .subtasks)
        try c.encodeIfPresent(tags, forKey: .tags)
        try c.encode(assigneeId, forKey: .assigneeId)
        try c.encodeIfPresent(countdown, forKey: .countdown)
        try c.encode(subscription, forKey: .subscription)
    }
}

public struct CreateProjectInput: Codable, Hashable, Sendable {
    public var name: String
    public var color: String?
    public var icon: String?
    public var folderId: String?
    public var viewMode: String?
    public var kind: String?
    public var showInSmart: String?

    public init(name: String, color: String? = nil, icon: String? = nil, folderId: String? = nil, viewMode: String? = nil, kind: String? = nil, showInSmart: String? = nil) {
        self.name = name; self.color = color; self.icon = icon; self.folderId = folderId; self.viewMode = viewMode; self.kind = kind
        self.showInSmart = showInSmart
    }
}

public struct UpdateProjectInput: Codable, Hashable, Sendable {
    public var projectId: String
    public var name: String?
    public var color: Patch<String> = .unset
    public var icon: Patch<String> = .unset
    public var folderId: Patch<String> = .unset
    public var viewMode: String?
    public var kind: String?
    public var showInSmart: String?
    public var notifyMode: String?
    public var archived: Bool?

    public init(projectId: String) { self.projectId = projectId }

    /// Only the fields that differ from `baseline`: sending a whole draft overwrites another device's newer edits.
    public func changes(from baseline: UpdateProjectInput) -> UpdateProjectInput {
        var u = self
        if name == baseline.name { u.name = nil }
        if color == baseline.color { u.color = .unset }
        if icon == baseline.icon { u.icon = .unset }
        if folderId == baseline.folderId { u.folderId = .unset }
        if viewMode == baseline.viewMode { u.viewMode = nil }
        if kind == baseline.kind { u.kind = nil }
        if showInSmart == baseline.showInSmart { u.showInSmart = nil }
        if notifyMode == baseline.notifyMode { u.notifyMode = nil }
        if archived == baseline.archived { u.archived = nil }
        return u
    }

    enum CodingKeys: String, CodingKey { case projectId, name, color, icon, folderId, viewMode, kind, showInSmart, notifyMode, archived }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = try c.decode(String.self, forKey: .projectId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        color = try c.decode(Patch<String>.self, forKey: .color)
        icon = try c.decode(Patch<String>.self, forKey: .icon)
        folderId = try c.decode(Patch<String>.self, forKey: .folderId)
        viewMode = try c.decodeIfPresent(String.self, forKey: .viewMode)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        showInSmart = try c.decodeIfPresent(String.self, forKey: .showInSmart)
        notifyMode = try c.decodeIfPresent(String.self, forKey: .notifyMode)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projectId, forKey: .projectId)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(color, forKey: .color)
        try c.encode(icon, forKey: .icon)
        try c.encode(folderId, forKey: .folderId)
        try c.encodeIfPresent(viewMode, forKey: .viewMode)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(showInSmart, forKey: .showInSmart)
        try c.encodeIfPresent(notifyMode, forKey: .notifyMode)
        try c.encodeIfPresent(archived, forKey: .archived)
    }
}

public struct TaskQuery: Codable, Hashable, Sendable {
    public var projectId: String?
    public var tag: String?
    /// Inclusive day range; tasks whose schedule overlaps it.
    public var from: LocalDay?
    public var to: LocalDay?
    public var includeCompleted: Bool
    /// Only tasks belonging to this member (assignee, or list owner when unassigned).
    public var memberId: String?

    public init(projectId: String? = nil, tag: String? = nil, from: LocalDay? = nil, to: LocalDay? = nil, includeCompleted: Bool = false, memberId: String? = nil) {
        self.projectId = projectId; self.tag = tag; self.from = from; self.to = to
        self.includeCompleted = includeCompleted; self.memberId = memberId
    }
}
