import KeyboardCore
import UIKit

/// Runs the Quick Actions side of the keyboard: listening, working out the action, checking it and running it.
@MainActor
final class QuickActionController {
    /// What this needs from the keyboard around it.
    struct Host {
        var hasFullAccess: () -> Bool
        var makeComposerSession: () -> KeyboardSession
        var openApp: (URL) -> Void
        var languageID: () -> String
        var playClick: () -> Void
        var render: () -> Void
        var showNotice: (String) -> Void
    }

    private enum Mic: Equatable {
        case idle
        case starting
        case listening(text: String, level: Float)
        case transcribing
        case failed(String)
    }

    private(set) var flow = QuickActionFlow()
    private(set) var composerSession: KeyboardSession?
    private var composerText = ""
    private var composerMarkedText = ""
    private var settings = QuickActionSettings()
    private var isDictationEnabled = true
    private var mic: Mic = .idle
    private var people: [QuickActionPerson] = []
    private var abandonedAt: TimeInterval = 0
    private var latestSessionID = ""
    private var isAppUnresponsive = false
    private var work: Task<Void, Never>?
    private var micTimeout: Task<Void, Never>?
    private var resultTimeout: Task<Void, Never>?

    private let sharedDefaults: UserDefaults?
    private let host: Host
    private let runner: QuickActionRunner

    let panel = QuickActionPanelView()
    let composerBar = QuickActionComposerView()

    init(sharedDefaults: UserDefaults?, host: Host) {
        self.sharedDefaults = sharedDefaults
        self.host = host
        runner = QuickActionRunner(defaults: sharedDefaults)

        panel.onStop = { [weak self] in self?.stopListening() }
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.onSpeak = { [weak self] in self?.speak() }
        panel.onSelectTile = { [weak self] in self?.selectTile($0) }
        panel.onAddAction = { [weak self] in self?.openSettings() }
        panel.onTypeInstead = { [weak self] in self?.typeInstead() }
        panel.onEditField = { [weak self] in self?.edit($0) }
        panel.onConfirm = { [weak self] in self?.confirm() }
        panel.onSelectOption = { [weak self] in self?.selectOption($0) }
        panel.onOtherOption = { [weak self] in self?.typePerson() }
        panel.onBack = { [weak self] in self?.returnToCard() }
        panel.onPickDue = { [weak self] due in
            self?.updateAndReturn {
                $0.due = due
                $0.unreadDue = nil
            }
        }
        panel.onPickDuration = { [weak self] duration in self?.updateAndReturn { $0.duration = duration } }
        composerBar.onBack = { [weak self] in self?.leaveComposer() }
        composerBar.onClear = { [weak self] in self?.clearComposer() }
    }

    var isEnabled: Bool { settings.isEnabled }
    var isComposing: Bool { composerSession != nil }

    var result: QuickActionFlow.Outcome? {
        if case .result(let outcome) = flow.phase { outcome } else { nil }
    }

    // MARK: - Lifecycle

    func reloadSettings(dictation: DictationSettings) {
        settings = QuickActionStore.load(from: sharedDefaults)
        isDictationEnabled = dictation.isEnabled
    }

    func keyboardWillAppear() {
        guard host.hasFullAccess() else { return }
        Task { await runner.sendWaitingThreads() }
    }

    func keyboardWillDisappear() {
        guard flow.isActive else { return }
        close()
    }

    /// Ends everything and stops the microphone. Nothing typed or said is kept.
    private func close() {
        abandonRecording()
        work?.cancel()
        work = nil
        resultTimeout?.cancel()
        leaveComposerSession()
        people = []
        flow.close()
    }

    func open() {
        host.playClick()
        guard host.hasFullAccess() else {
            host.showNotice("Allow Full Access in Settings for Quick Actions")
            return
        }
        close()
        mic = .idle
        flow.open()
        // Starts at once when the microphone is ready. Otherwise iOS needs the app first, so wait for a tap
        // rather than leave the user's app before they have chosen to speak.
        if canStartInPlace { startListening() }
        host.render()
    }

    private func cancel() {
        host.playClick()
        close()
        host.render()
    }

    func dismissResult() {
        guard result != nil else { return }
        resultTimeout?.cancel()
        flow.close()
        host.render()
    }

    func undoResult() {
        guard let undo = result?.undo else { return }
        host.playClick()
        show(runner.undo(undo))
    }

    private func show(_ outcome: QuickActionFlow.Outcome) {
        flow.show(outcome)
        resultTimeout?.cancel()
        resultTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(outcome.undo == nil ? 4 : 7))
            guard !Task.isCancelled else { return }
            self?.dismissResult()
        }
        host.render()
    }

    // MARK: - Listening

    private var canStartInPlace: Bool {
        guard isDictationEnabled, !isAppUnresponsive else { return false }
        let state = DictationIPC.loadState(from: sharedDefaults).expiringAbandonedSession()
        return state.isReadyForInPlaceDictation() && !state.isBusy
    }

    private func speak() {
        guard flow.phase == .capture else { return }
        host.playClick()
        if canStartInPlace {
            startListening()
            host.render()
        } else if let url = DictationDeepLink.url(languageID: host.languageID(), purpose: .action) {
            // Lets the returning recording open the panel again.
            DictationIPC.setAbandonedSessionID(nil, in: sharedDefaults)
            abandonedAt = 0
            host.openApp(url)
        }
    }

    private func startListening() {
        abandonedAt = 0
        DictationIPC.sendCommand(.start, keyboardLanguageID: host.languageID(), purpose: .action, to: sharedDefaults)
        mic = .starting
        micTimeout?.cancel()
        micTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, mic == .starting else { return }
            // The app was closed without saying so. Speaking now needs it opened again.
            abandonRecording()
            isAppUnresponsive = true
            if let id = flow.selectedActionID, let action = settings.runnableActions.first(where: { $0.id == id }) {
                present(context().manualDraft(for: action, heard: flow.heard))
            }
            host.render()
        }
    }

    private func stopListening() {
        guard case .listening = mic else { return }
        host.playClick()
        DictationIPC.sendCommand(.stop, to: sharedDefaults)
        mic = .transcribing
        host.render()
    }

    private func abandonRecording() {
        micTimeout?.cancel()
        switch mic {
        case .starting, .listening, .transcribing:
            DictationIPC.sendCommand(.cancel, to: sharedDefaults)
            DictationIPC.setAbandonedSessionID(latestSessionID, in: sharedDefaults)
            abandonedAt = Date().timeIntervalSince1970
        case .idle, .failed:
            break
        }
        mic = .idle
    }

    /// Takes in what the app reports about the microphone. Only called for recordings made for an action.
    func recordingDidChange(_ state: DictationIPCState) {
        let now = Date().timeIntervalSince1970
        let isAbandoned = !state.sessionID.isEmpty
            && state.sessionID == DictationIPC.abandonedSessionID(from: sharedDefaults)
        if isAbandoned || now - abandonedAt < 1.5 {
            if state.phase == .ready { DictationIPC.markTranscriptConsumed(state.transcriptID, in: sharedDefaults) }
            return
        }
        latestSessionID = state.sessionID
        isAppUnresponsive = false
        // Coming back from the app, the keyboard may have been rebuilt while the microphone runs.
        if flow.phase == .hidden, state.isBusy, now - state.updatedAt < 10 { flow.open() }

        switch state.phase {
        case .listening:
            guard flow.phase == .capture, now - state.updatedAt < 10 else { return }
            micTimeout?.cancel()
            if mic != .transcribing { mic = .listening(text: state.partialTranscript, level: state.audioLevel) }
        case .transcribing, .cleaningUp:
            if flow.phase == .capture { mic = .transcribing }
        case .ready:
            let isNew = !state.transcriptID.isEmpty
                && DictationIPC.lastConsumedTranscriptID(from: sharedDefaults) != state.transcriptID
            guard isNew else { return }
            DictationIPC.markTranscriptConsumed(state.transcriptID, in: sharedDefaults)
            guard now - state.updatedAt < 120, !state.finalTranscript.isEmpty else { return }
            if flow.phase == .hidden { flow.open() }
            guard flow.phase == .capture else { return }
            mic = .idle
            interpret(state.finalTranscript)
        case .error:
            guard flow.phase == .capture, now - state.updatedAt < 12 else { return }
            micTimeout?.cancel()
            mic = .failed(state.errorMessage ?? "The microphone isn’t available.")
        case .idle:
            guard flow.phase == .capture else { return }
            switch mic {
            case .listening, .transcribing:
                mic = state.errorMessage.map(Mic.failed) ?? .idle
            case .idle, .starting, .failed:
                break
            }
        }
    }

    // MARK: - Working it out

    private func selectTile(_ id: String) {
        host.playClick()
        guard let action = settings.runnableActions.first(where: { $0.id == id }) else { return }
        switch mic {
        case .starting, .listening, .transcribing:
            // Keep listening, now for this action only.
            flow.toggleSelection(id)
        case .idle, .failed:
            present(context().manualDraft(for: action, heard: flow.heard))
        }
        host.render()
    }

    private func context() -> QuickActionContext {
        QuickActionContext(
            actions: settings.runnableActions,
            projects: settings.projects,
            lastProjectID: QuickActionStore.lastProjectID(from: sharedDefaults),
            selectedActionID: flow.selectedActionID
        )
    }

    private func interpret(_ command: String) {
        let context = context()
        guard let token = flow.beginInterpreting(command) else { return }
        leaveComposerSession()
        let interpreter = QuickActionInterpreter(
            prefersCloud: DictationSettings.load(from: sharedDefaults).engine == .cloud,
            openAIKey: QuickActionKeychain.openAIKey
        )
        work?.cancel()
        work = Task { [weak self] in
            guard let result = try? await interpreter.interpret(command, context: context) else { return }
            guard let self, !Task.isCancelled else { return }
            flow.finishInterpreting(result, token: token)
            if flow.phase == .confirm { findPerson(asksWhenUnsure: true) }
            host.render()
        }
        host.render()
    }

    private func present(_ draft: QuickActionDraft) {
        flow.present(draft)
        findPerson(asksWhenUnsure: true)
    }

    /// Looks the spoken name up in Contacts, on this iPhone only.
    private func findPerson(asksWhenUnsure: Bool) {
        people = []
        guard let draft = flow.draft, draft.action.kind == .message, QuickActionRunner.contactAccess == .granted else { return }
        let name = draft[text: .person]
        guard !name.isEmpty else { return }
        Task { [weak self] in
            let found = await QuickActionRunner.people(named: name)
            guard let self, flow.draft?.id == draft.id, flow.draft?[text: .person] == name else { return }
            people = found
            if found.count == 1 {
                flow.update { $0.contact = found[0].contacts.first }
            } else if found.count > 1, asksWhenUnsure {
                flow.choosePerson()
            }
            host.render()
        }
    }

    // MARK: - Checking

    private func edit(_ field: QuickActionField) {
        host.playClick()
        if field == .person, !people.isEmpty {
            flow.choosePerson()
        } else {
            flow.edit(field)
        }
        if case .compose(let field?) = flow.phase { startComposing(text: flow.draft?[text: field] ?? "") }
        host.render()
    }

    private func typePerson() {
        host.playClick()
        flow.typePerson()
        startComposing(text: "")
        host.render()
    }

    private func selectOption(_ id: String) {
        switch flow.phase {
        case .choose(.person):
            guard let index = Int(id), contactOptions.indices.contains(index) else { return }
            let contact = contactOptions[index]
            updateAndReturn { $0.contact = contact }
        case .choose(.project):
            let project = settings.projects.first { $0.id == id }
            updateAndReturn { $0.setProject(project) }
        default:
            break
        }
    }

    private func returnToCard() {
        host.playClick()
        flow.returnToCard()
        host.render()
    }

    private func updateAndReturn(_ change: (inout QuickActionDraft) -> Void) {
        host.playClick()
        flow.update(change)
        flow.returnToCard()
        host.render()
    }

    private func confirm() {
        guard let run = flow.confirm() else { return }
        host.playClick()
        work = Task { [weak self, runner] in
            let result = await runner.run(run.draft)
            guard let self else { return }
            switch result {
            case .finished(let outcome):
                guard flow.token == run.token else { return }
                flow.finishRunning(outcome, token: run.token)
                if let result = self.result { show(result) } else { host.render() }
            case .opens(let url):
                guard flow.token == run.token else { return }
                close()
                host.render()
                host.openApp(url)
            case .needsApp:
                guard flow.token == run.token, let url = QuickActionDeepLink.run(id: run.draft.id).url,
                      QuickActionHandoff.put(run.draft, in: sharedDefaults) else { return }
                close()
                host.render()
                host.openApp(url)
            }
        }
        host.render()
    }

    private func openSettings() {
        host.playClick()
        guard let url = QuickActionDeepLink.settings.url else { return }
        close()
        host.render()
        host.openApp(url)
    }

    // MARK: - Typing

    private func typeInstead() {
        host.playClick()
        let heard = flow.heard
        abandonRecording()
        flow.typeInstead()
        startComposing(text: heard)
        host.render()
    }

    private func startComposing(text: String) {
        composerText = text
        composerMarkedText = ""
        let session = host.makeComposerSession()
        session.contextDidChange(text)
        composerSession = session
    }

    private func leaveComposerSession() {
        composerSession = nil
        composerText = ""
        composerMarkedText = ""
    }

    private func leaveComposer() {
        host.playClick()
        if case .compose(.some) = flow.phase {
            leaveComposerSession()
            flow.returnToCard()
        } else {
            close()
        }
        host.render()
    }

    private func clearComposer() {
        guard let session = composerSession else { return }
        host.playClick()
        _ = session.endComposition(contextBefore: composerText)
        composerText = ""
        composerMarkedText = ""
        session.contextDidChange("")
        host.render()
    }

    /// The text before the cursor, as the composer's keyboard session sees it.
    var composerContext: String { composerText }

    /// Applies edits to the composer only. They never reach the host app.
    func applyComposerEdits(_ edits: [TextEdit]) {
        guard let session = composerSession else { return }
        var submits = false
        for edit in edits {
            switch edit {
            case .insert(let text):
                if text.contains("\n") { submits = true }
                composerText += text.replacingOccurrences(of: "\n", with: "")
                composerMarkedText = ""
            case .deleteBackward:
                if !composerText.isEmpty { composerText.removeLast() }
            case .setMarkedText(let text):
                composerMarkedText = text
            }
        }
        if submits {
            submitComposer()
            return
        }
        // A real text field would report its new contents back.
        for edit in session.contextDidChange(composerText) {
            if case .setMarkedText(let text) = edit { composerMarkedText = text }
        }
        host.render()
    }

    private func submitComposer() {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch flow.phase {
        case .compose(nil):
            guard !text.isEmpty else { return }
            interpret(text)
        case .compose(let field?):
            leaveComposerSession()
            flow.update {
                $0[text: field] = text
                if field == .person { $0.contact = nil }
            }
            flow.returnToCard()
            if field == .person { findPerson(asksWhenUnsure: true) }
            host.render()
        default:
            break
        }
    }

    // MARK: - Display

    func updateViews(isCompactHeight: Bool) {
        panel.isCompactHeight = isCompactHeight
        composerBar.isCompactHeight = isCompactHeight
        if flow.showsPanel { panel.content = panelContent }
        if case .compose(let field) = flow.phase {
            composerBar.model = QuickActionComposerView.Model(
                text: composerText,
                markedText: composerMarkedText,
                placeholder: field == nil ? "What do you want to do?" : "",
                fieldName: field?.displayName
            )
        }
    }

    private var contactOptions: [QuickActionContact] {
        people.count == 1 ? people[0].contacts : people.flatMap(\.contacts)
    }

    private var panelContent: QuickActionPanelView.Content? {
        switch flow.phase {
        case .hidden, .compose, .result:
            return nil
        case .capture:
            return .capture(
                bar: listeningMode,
                tiles: settings.runnableActions.map { .init(id: $0.id, title: $0.name, symbolName: $0.kind.symbolName) },
                selectedID: flow.selectedActionID,
                notice: flow.notice
            )
        case .interpreting:
            return .working(flow.heard)
        case .confirm, .running:
            return flow.draft.map { .card(card(for: $0)) }
        case .choose(.person):
            let selected = flow.draft?.contact
            return .options(
                title: people.count == 1 ? people[0].fullName : "Which \(flow.draft?[text: .person] ?? "person")?",
                options: contactOptions.enumerated().map { index, contact in
                    .init(id: String(index), title: contact.name, detail: contact.phoneLabel, isSelected: contact == selected)
                },
                otherTitle: "Someone Else"
            )
        case .choose(.project):
            return .options(
                title: "Which project?",
                options: settings.projects.map {
                    .init(id: $0.id, title: $0.name, detail: "", isSelected: $0.id == flow.draft?.projectID)
                },
                otherTitle: nil
            )
        case .choose(.duration):
            return .duration(flow.draft?.duration)
        case .choose:
            return .due(flow.draft?.due)
        }
    }

    private var listeningMode: DictationBarView.Mode {
        switch mic {
        case .idle:
            isDictationEnabled
                ? .prompt(message: "Say what you want", buttonTitle: "Speak")
                : .prompt(message: "Pick an action or type", buttonTitle: nil)
        case .starting: .listening(partialText: "", audioLevel: 0)
        case .listening(let text, let level): .listening(partialText: text, audioLevel: level)
        case .transcribing: .processing(status: "Transcribing…")
        case .failed(let message): .prompt(message: message, buttonTitle: "Retry")
        }
    }

    private func card(for draft: QuickActionDraft) -> QuickActionPanelView.Card {
        let isRunning = flow.phase == .running
        return QuickActionPanelView.Card(
            title: draft.action.name,
            symbolName: draft.action.kind.symbolName,
            heard: draft.heard,
            rows: draft.action.kind.fields.map { field in
                var detail: String?
                if field == .person, let contact = draft.contact { detail = contact.phoneLabel }
                return .init(
                    field: field,
                    value: draft.displayValue(for: field),
                    detail: detail,
                    placeholder: placeholder(for: field, in: draft)
                )
            },
            confirmTitle: draft.action.kind.confirmTitle,
            canConfirm: draft.isComplete,
            isRunning: isRunning,
            problem: isRunning ? nil : flow.notice
        )
    }

    private func placeholder(for field: QuickActionField, in draft: QuickActionDraft) -> String {
        switch field {
        case .due: draft.unreadDue.map { "Set a time for “\($0)”" } ?? "No date"
        case .duration: "Set a length"
        case .project: "Pick a project"
        case .label, .input: "Optional"
        case .person: "Add a name"
        case .message, .title, .idea: "Add text"
        }
    }
}
