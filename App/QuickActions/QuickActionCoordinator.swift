import KeyboardCore
import SwiftUI

/// Finishes actions the keyboard could not run by itself, and handles links that add a T3 project.
@Observable
@MainActor
final class QuickActionCoordinator {
    static let shared = QuickActionCoordinator()

    struct Run: Identifiable {
        enum Step {
            case working
            case choosing([QuickActionContact])
            case composing(recipient: String?)
            case finished(QuickActionFlow.Outcome)
            case needsPermission(String)
        }

        var draft: QuickActionDraft
        var step: Step = .working
        var id: String { draft.id }
    }

    struct PendingLink: Identifiable {
        let id = UUID()
        let name: String
        let url: URL
        var host: String { url.host() ?? "" }
    }

    var run: Run?
    var pendingLink: PendingLink?
    var isShowingSettings = false

    private let defaults = KeyboardSettings.sharedDefaults()
    private var runner: QuickActionRunner { QuickActionRunner(defaults: defaults) }

    private init() {}

    func appDidBecomeActive() {
        DictationKeychain.rememberBundledKeys()
        QuickActionKeychain.openAIKey = DictationKeychain.load(.openAIAPIKey)
        Task { await runner.sendWaitingThreads() }
    }

    /// A finished action has nothing left to say once the user has gone back to what they were doing.
    func appDidEnterBackground() {
        if case .finished = run?.step { run = nil }
    }

    /// Returns whether the link was for Quick Actions.
    func handle(_ url: URL) -> Bool {
        guard let link = QuickActionDeepLink(url) else { return false }
        switch link {
        case .run(let id):
            guard let draft = QuickActionHandoff.take(id: id, from: defaults) else { return true }
            run = Run(draft: draft)
            Task { await start(draft) }
        case .linkT3(let name, let webhook):
            guard let url = T3Webhook.validatedURL(webhook) else { return true }
            pendingLink = PendingLink(name: name, url: url)
        case .settings:
            isShowingSettings = true
        }
        return true
    }

    // MARK: - Running

    private func start(_ draft: QuickActionDraft) async {
        switch draft.action.kind {
        case .message:
            await startMessage(draft)
        case .reminder:
            var access = QuickActionRunner.reminderAccess
            if access == .notAsked { access = await QuickActionRunner.requestReminderAccess() }
            guard access == .granted else { return show(.needsPermission("Allow Reminders to add this."), for: draft) }
            await runHere(draft)
        case .timer:
            var access = QuickActionRunner.timerAccess
            if access == .notAsked { access = await QuickActionRunner.requestTimerAccess() }
            guard access == .granted else { return show(.needsPermission("Allow Alarms to start this timer."), for: draft) }
            show(.finished(await TimerStarter.start(draft)), for: draft)
        case .t3Thread, .shortcut:
            await runHere(draft)
        }
    }

    private func runHere(_ draft: QuickActionDraft) async {
        switch await runner.run(draft, accessConfirmed: true) {
        case .finished(let outcome): show(.finished(outcome), for: draft)
        case .opens(let url):
            run = nil
            await UIApplication.shared.open(url)
        case .needsApp: show(.finished(.init(message: "Couldn’t finish this action.", isError: true)), for: draft)
        }
    }

    private func startMessage(_ draft: QuickActionDraft) async {
        guard MessageComposer.canSend else {
            return show(.finished(.init(message: "This device can’t send texts.", isError: true)), for: draft)
        }
        if let contact = draft.contact { return show(.composing(recipient: contact.phone), for: draft) }
        var access = QuickActionRunner.contactAccess
        if access == .notAsked { access = await QuickActionRunner.requestContactAccess() }
        let people = await QuickActionRunner.people(named: draft[text: .person], accessConfirmed: access == .granted)
        switch people.count {
        // With nobody found, the message still opens so the user can pick someone there.
        case 0: show(.composing(recipient: nil), for: draft)
        case 1: show(.composing(recipient: people[0].preferredPhone?.number), for: draft)
        default: show(.choosing(people.compactMap(\.contacts.first)), for: draft)
        }
    }

    func choose(_ contact: QuickActionContact) {
        guard let draft = run?.draft else { return }
        show(.composing(recipient: contact.phone), for: draft)
    }

    func undo(_ undo: QuickActionUndo) {
        guard let draft = run?.draft else { return }
        show(.finished(runner.undo(undo)), for: draft)
    }

    private func show(_ step: Run.Step, for draft: QuickActionDraft) {
        // The user may have closed the sheet while a permission prompt was up.
        guard run?.id == draft.id else { return }
        run?.step = step
    }

    // MARK: - Projects

    func confirmPendingLink(_ link: PendingLink) {
        _ = linkProject(named: link.name, url: link.url)
        isShowingSettings = true
    }

    func linkProject(named name: String, url: URL) -> Bool {
        var settings = QuickActionStore.load(from: defaults)
        let project = settings.linkProject(named: name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard QuickActionKeychain.saveWebhookURL(url, forProject: project.id) else { return false }
        save(settings)
        return true
    }

    func removeProject(id: String) {
        QuickActionKeychain.removeWebhookURL(forProject: id)
        var settings = QuickActionStore.load(from: defaults)
        settings.removeProject(id: id)
        save(settings)
    }

    func isLinked(_ name: String) -> Bool {
        QuickActionStore.load(from: defaults).projects.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func loadSettings() -> QuickActionSettings {
        QuickActionStore.load(from: defaults)
    }

    func save(_ settings: QuickActionSettings) {
        QuickActionStore.save(settings, to: defaults)
        DictationIPC.postDarwinNotification(KeyboardSettings.didChangeNotificationName)
    }
}
