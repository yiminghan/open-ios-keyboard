import Foundation

public struct QuickActionDue: Codable, Equatable, Hashable, Sendable {
    public var date: Date
    /// Without a time the reminder is due that day.
    public var hasTime: Bool

    public init(date: Date, hasTime: Bool) {
        self.date = date
        self.hasTime = hasTime
    }

    public func displayText(
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let day: String
        let startOfToday = calendar.startOfDay(for: now)
        let distance = calendar.dateComponents([.day], from: startOfToday, to: calendar.startOfDay(for: date)).day ?? 0
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        switch distance {
        case 0: day = "Today"
        case 1: day = "Tomorrow"
        case 2...6: day = date.formatted(style.weekday(.wide))
        default: day = date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
        }
        guard hasTime else { return day }
        style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return "\(day), \(date.formatted(style))"
    }
}

/// A person’s number, found on this iPhone. Never part of a model request.
public struct QuickActionContact: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var phone: String
    public var phoneLabel: String

    public init(name: String, phone: String, phoneLabel: String) {
        self.name = name
        self.phone = phone
        self.phoneLabel = phoneLabel
    }
}

/// One action with its details, waiting for the user to confirm it.
public struct QuickActionDraft: Codable, Equatable, Sendable, Identifiable {
    /// Also the idempotency key, so a retry can never run the action twice.
    public var id: String
    public var action: QuickAction
    public var heard: String
    public private(set) var texts: [String: String]
    public var due: QuickActionDue?
    /// A spoken time that could not be read. Shown so it is not dropped silently.
    public var unreadDue: String?
    public var duration: TimeInterval?
    public var contact: QuickActionContact?
    public var projectID: String?
    public var projectName: String?

    public init(id: String = UUID().uuidString, action: QuickAction, heard: String = "") {
        self.id = id
        self.action = action
        self.heard = heard
        texts = [:]
    }

    public subscript(text field: QuickActionField) -> String {
        get { texts[field.rawValue] ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            texts[field.rawValue] = trimmed.isEmpty ? nil : trimmed
        }
    }

    public mutating func setProject(_ project: T3Project?) {
        projectID = project?.id
        projectName = project?.name
    }

    public func isFilled(_ field: QuickActionField) -> Bool {
        switch field {
        case .due: due != nil
        case .duration: duration.map(QuickActionTimeParser.isValidDuration) ?? false
        case .project: projectID != nil
        case .person: contact != nil || !self[text: .person].isEmpty
        case .message, .title, .label, .idea, .input: !self[text: field].isEmpty
        }
    }

    public var missingFields: [QuickActionField] {
        action.kind.fields.filter { action.kind.requiredFields.contains($0) && !isFilled($0) }
    }

    public var isComplete: Bool { missingFields.isEmpty }

    public func displayValue(for field: QuickActionField, now: Date = Date()) -> String? {
        switch field {
        case .due: due?.displayText(now: now)
        case .duration: duration.map(QuickActionTimeParser.displayText(forDuration:))
        case .project: projectName
        case .person: contact?.name ?? (isFilled(.person) ? self[text: .person] : nil)
        case .message, .title, .label, .idea, .input: isFilled(field) ? self[text: field] : nil
        }
    }
}
