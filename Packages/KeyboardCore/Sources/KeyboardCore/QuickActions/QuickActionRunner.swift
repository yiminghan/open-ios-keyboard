#if os(iOS) && !targetEnvironment(macCatalyst)
import AlarmKit
import Contacts
import EventKit
import Foundation
import SwiftUI

/// Runs confirmed actions with the system frameworks. Works in the app, and in the keyboard once access is granted.
@available(iOS 26.0, *)
public struct QuickActionRunner: Sendable {
    public enum Result: Equatable, Sendable {
        case finished(QuickActionFlow.Outcome)
        /// Only the app can ask for permission or show the message sheet.
        case needsApp
        /// Finishes in another app.
        case opens(URL)
    }

    public enum Access: Equatable, Sendable {
        case granted
        case notAsked
        case denied
    }

    private let shared: SharedDefaults
    private var defaults: UserDefaults? { shared.value }

    public init(defaults: UserDefaults?) {
        shared = SharedDefaults(defaults)
    }

    /// - Parameter accessConfirmed: Pass `true` right after the user allowed access. The system can keep reporting
    ///   the old status for a moment after its prompt closes.
    public func run(_ draft: QuickActionDraft, accessConfirmed: Bool = false) async -> Result {
        switch draft.action.kind {
        case .message:
            return .needsApp
        case .reminder:
            guard accessConfirmed || Self.reminderAccess == .granted else { return .needsApp }
            return addReminder(draft)
        case .timer:
            // AlarmKit reports "not asked" in extensions even when the app is allowed, so only the app starts timers.
            return .needsApp
        case .t3Thread:
            return .finished(await startThread(draft))
        case .shortcut:
            guard let url = ShortcutLink.run(name: draft.action.name, input: draft[text: .input]) else {
                return .finished(.init(message: "Couldn’t open this shortcut.", isError: true))
            }
            return .opens(url)
        }
    }

    public func undo(_ undo: QuickActionUndo) -> QuickActionFlow.Outcome {
        switch undo {
        case .reminder(let id):
            let store = EKEventStore()
            guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
                  (try? store.remove(reminder, commit: true)) != nil else {
                return .init(message: "Couldn’t undo. Check Reminders.", isError: true)
            }
            return .init(message: "Reminder removed")
        case .timer(let id):
            guard (try? AlarmManager.shared.cancel(id: id)) != nil else {
                return .init(message: "Couldn’t stop the timer", isError: true)
            }
            return .init(message: "Timer cancelled")
        case .queuedThread(let id):
            let wasWaiting = T3Outbox.load(from: defaults).contains { $0.id == id }
            T3Outbox.remove(id: id, from: defaults)
            return wasWaiting
                ? .init(message: "Idea not sent")
                : .init(message: "Already sent to T3", isError: true)
        }
    }

    // MARK: - Reminders

    public static var reminderAccess: Access {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    public static func requestReminderAccess() async -> Access {
        let isAllowed = (try? await EKEventStore().requestFullAccessToReminders()) ?? false
        return isAllowed ? .granted : .denied
    }

    private func addReminder(_ draft: QuickActionDraft) -> Result {
        let store = EKEventStore()
        guard let list = store.defaultCalendarForNewReminders() else {
            return .finished(.init(message: "Reminders has no list to add to.", isError: true))
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = draft[text: .title]
        reminder.calendar = list
        if let due = draft.due {
            let units: Set<Calendar.Component> = due.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
            reminder.dueDateComponents = Calendar.current.dateComponents(units, from: due.date)
            if due.hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due.date)) }
        }
        do {
            try store.save(reminder, commit: true)
        } catch {
            return .finished(.init(message: "Couldn’t add the reminder.", isError: true))
        }
        return .finished(.init(message: "Reminder added", undo: .reminder(id: reminder.calendarItemIdentifier)))
    }

    // MARK: - Timers

    public static var timerAccess: Access {
        switch AlarmManager.shared.authorizationState {
        case .authorized: .granted
        case .notDetermined: .notAsked
        case .denied: .denied
        @unknown default: .denied
        }
    }

    public static func requestTimerAccess() async -> Access {
        let state = try? await AlarmManager.shared.requestAuthorization()
        return state == .authorized ? .granted : .denied
    }

    // MARK: - T3

    private func startThread(_ draft: QuickActionDraft) async -> QuickActionFlow.Outcome {
        guard let projectID = draft.projectID, let projectName = draft.projectName else {
            return .init(message: "Pick a project first.", isError: true)
        }
        QuickActionStore.setLastProjectID(projectID, in: defaults)
        let delivery = T3Delivery(id: draft.id, projectID: projectID, projectName: projectName, idea: draft[text: .idea])
        let result = await Self.keepingProcessAlive {
            await T3Sender.shared.send(delivery, defaults: shared)
        }
        return switch result {
        case .sent: .init(message: "Sent to \(projectName)")
        case .queued: .init(message: "Saved. Will send when online.", undo: .queuedThread(id: draft.id))
        case .rejected(let message): .init(message: message, isError: true)
        }
    }

    /// Retries ideas that could not be sent earlier.
    public func sendWaitingThreads() async {
        guard !T3Outbox.load(from: defaults).isEmpty else { return }
        await T3Sender.shared.flush(defaults: shared)
    }

    /// Asks for time to finish if the keyboard is dismissed while sending.
    private static func keepingProcessAlive<Value: Sendable>(_ work: () async -> Value) async -> Value {
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Sending to T3") { expired in
            if !expired { _ = finished.wait(timeout: .now() + 20) }
        }
        let value = await work()
        finished.signal()
        return value
    }

    // MARK: - Contacts

    public static var contactAccess: Access {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    public static func requestContactAccess() async -> Access {
        let isAllowed = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        return isAllowed ? .granted : .denied
    }

    /// Searched here on the iPhone. Nothing about a contact leaves it.
    @concurrent
    public static func people(named name: String, accessConfirmed: Bool = false) async -> [QuickActionPerson] {
        guard accessConfirmed || contactAccess == .granted else { return [] }
        let keys: [any CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactNicknameKey as NSString,
            CNContactPhoneNumbersKey as NSString,
        ]
        var people: [QuickActionPerson] = []
        let request = CNContactFetchRequest(keysToFetch: keys)
        try? CNContactStore().enumerateContacts(with: request) { contact, _ in
            guard !contact.phoneNumbers.isEmpty else { return }
            people.append(QuickActionPerson(
                id: contact.identifier,
                fullName: CNContactFormatter.string(from: contact, style: .fullName) ?? contact.nickname,
                givenName: contact.givenName,
                familyName: contact.familyName,
                nickname: contact.nickname,
                phones: contact.phoneNumbers.map { phone in
                    let label = phone.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) } ?? "phone"
                    return .init(number: phone.value.stringValue, label: label)
                }
            ))
        }
        return QuickActionContactMatcher.bestMatches(for: name, in: people)
    }
}
#endif
