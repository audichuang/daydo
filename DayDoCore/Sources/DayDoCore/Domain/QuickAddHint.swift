import Foundation

/// The one rule behind the quick-add date hint and what a submit saves, shared by the composer sheet
/// and the list quick-add bar. Remembers which matched phrase the user dismissed.
public struct QuickAddHintState: Equatable, Sendable {
    public struct Resolution: Equatable, Sendable {
        /// Never empty: a date-only input such as `明天` keeps the typed text as its title.
        public var title: String
        public var draft: DateDraft
        public var matchedText: String
    }

    public private(set) var dismissedText: String?

    public init() {}

    /// The recognized date for `text`, or nil when none or dismissed. A time-only phrase lands on
    /// `defaultDay` (the list or calendar day being added to), else today.
    public func resolve(_ text: String, today: LocalDay, defaultDay: LocalDay? = nil,
                        timeZone: TimeZone = .current) -> Resolution? {
        let parsed = QuickAddParser.parse(text, today: today, defaultDay: defaultDay, timeZone: timeZone)
        guard let draft = parsed.draft, let range = parsed.match else { return nil }
        let matched = String(text[range])
        guard matched != dismissedText else { return nil }
        let title = parsed.title.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : parsed.title
        return Resolution(title: title, draft: draft, matchedText: matched)
    }

    public mutating func dismiss(_ resolution: Resolution) { dismissedText = resolution.matchedText }

    /// Forget the dismissal once the dismissed phrase is no longer what the text matches.
    public mutating func textChanged(_ text: String, today: LocalDay) {
        guard dismissedText != nil else { return }
        let current = QuickAddParser.parse(text, today: today).match.map { String(text[$0]) }
        if current != dismissedText { dismissedText = nil }
    }

    public mutating func reset() { dismissedText = nil }
}
