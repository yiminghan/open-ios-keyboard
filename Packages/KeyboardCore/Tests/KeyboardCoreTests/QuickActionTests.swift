import Foundation
import Testing
@testable import KeyboardCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

/// Tuesday, December 29, 2026.
private func date(_ day: Int = 29, _ hour: Int = 10, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func temporaryDefaults() -> (UserDefaults, String) {
    let suite = "org.openkeyboard.tests.quickActions.\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

private let projects = [
    T3Project(id: "ok", name: "open-ios-keyboard"),
    T3Project(id: "hz", name: "hanzi"),
]
private let threadAction = QuickAction(id: "default.t3Thread", kind: .t3Thread)
private let water = QuickAction(id: "w", kind: .shortcut, name: "Log Water", whenToUse: "When I say how much I drank.")
private let lights = QuickAction(id: "l", kind: .shortcut, name: "关灯")

private func context(selected: String? = nil, last: String? = nil) -> QuickActionContext {
    QuickActionContext(
        actions: QuickActionSettings.defaultActions + [water, lights],
        projects: projects,
        lastProjectID: last,
        selectedActionID: selected,
        now: date(),
        calendar: calendar
    )
}

// MARK: - Time

@Test(arguments: [
    ("tomorrow at 9am", date(30, 9), true),
    ("tomorrow", date(30, 0), false),
    ("at 5", date(29, 17), true),
    ("at 9", date(29, 21), true),
    ("at nine thirty am", date(30, 9, 30), true),
    ("5:30 pm", date(29, 17, 30), true),
    ("17:00", date(29, 17), true),
    ("tonight", date(29, 20), true),
    ("tonight at 8", date(29, 20), true),
    ("tomorrow at 3", date(30, 15), true),
    ("tomorrow morning", date(30, 9), true),
    ("noon", date(29, 12), true),
    ("at midnight", date(30, 0), true),
    ("on Sunday", date(3, 0, month: 1, year: 2027), false),
    ("Sunday at noon", date(3, 12, month: 1, year: 2027), true),
    ("on Tuesday", date(5, 0, month: 1, year: 2027), false),
    ("next Friday", date(8, 0, month: 1, year: 2027), false),
    ("in 20 minutes", date(29, 10, 20), true),
    ("in half an hour", date(29, 10, 30), true),
    ("in an hour and a half", date(29, 11, 30), true),
    ("in two days", date(31, 0), false),
    ("in 2 days at 5pm", date(31, 17), true),
    ("half past four", date(29, 16, 30), true),
    ("January 5th at 2pm", date(5, 14, month: 1, year: 2027), true),
    ("the 3rd", date(3, 0, month: 1, year: 2027), false),
    ("明天下午三点", date(30, 15), true),
    ("今晚八点半", date(29, 20, 30), true),
    ("后天", date(31, 0), false),
    ("大后天", date(1, 0, month: 1, year: 2027), false),
    ("下周一上午十点", date(4, 10, month: 1, year: 2027), true),
    ("周五", date(1, 0, month: 1, year: 2027), false),
    ("二十分钟后", date(29, 10, 20), true),
    ("一月五号", date(5, 0, month: 1, year: 2027), false),
    ("三天后", date(1, 0, month: 1, year: 2027), false),
])
func readsSpokenTimes(phrase: String, expected: Date, hasTime: Bool) {
    let due = QuickActionTimeParser.due(from: phrase, now: date(), calendar: calendar)
    #expect(due == QuickActionDue(date: expected, hasTime: hasTime), "\(phrase)")
}

@Test(arguments: ["buy milk", "sat on the chair", "the sun is out", "read chapter 12", "call 3 people", "买牛奶", ""])
func doesNotInventTimes(phrase: String) {
    #expect(QuickActionTimeParser.due(from: phrase, now: date(), calendar: calendar) == nil)
}

@Test(arguments: [
    ("20 minutes", 1200.0), ("twenty five minutes", 1500), ("an hour", 3600), ("half an hour", 1800),
    ("an hour and a half", 5400), ("one and a half hours", 5400), ("2.5 hours", 9000), ("1h30m", 5400),
    ("5 minutes and 30 seconds", 330), ("90 seconds", 90), ("1:30", 90), ("a couple of minutes", 120),
    ("二十分钟", 1200), ("半小时", 1800), ("一个半小时", 5400), ("两个小时", 7200), ("一小时三十分钟", 5400),
])
func readsLengths(phrase: String, seconds: TimeInterval) {
    #expect(QuickActionTimeParser.duration(from: phrase) == seconds, "\(phrase)")
}

@Test func describesLengthsAndDays() {
    #expect(QuickActionTimeParser.displayText(forDuration: 5400) == "1 hr 30 min")
    #expect(QuickActionTimeParser.displayText(forDuration: 45) == "45 sec")
    #expect(!QuickActionTimeParser.isValidDuration(0))
    #expect(!QuickActionTimeParser.isValidDuration(25 * 3600))
    let locale = Locale(identifier: "en_US")
    #expect(QuickActionDue(date: date(30), hasTime: false).displayText(now: date(), calendar: calendar, locale: locale) == "Tomorrow")
}

// MARK: - Understanding

@Test func modelDetailsBecomeADraft() throws {
    let heard = "remind me to call the dentist tomorrow at 9am"
    let draft = try #require(context().draft(
        from: QuickActionCall(function: "add_reminder", arguments: ["title": "call the dentist", "due": "tomorrow at 9am"]),
        heard: heard
    ))
    #expect(draft[text: .title] == "Call the dentist")
    #expect(draft.due == QuickActionDue(date: date(30, 9), hasTime: true))
    #expect(draft.isComplete)
}

@Test func madeUpDetailsAreDropped() throws {
    let call = QuickActionCall(function: "add_reminder", arguments: ["title": "Buy milk", "due": "Friday at 6pm"])
    #expect(try #require(context().draft(from: call, heard: "remind me to buy milk")).due == nil)

    let text = QuickActionCall(function: "text_someone", arguments: ["person": "John", "message": "Hello"])
    let draft = try #require(context().draft(from: text, heard: "say hello"))
    #expect(draft[text: .person].isEmpty)
    #expect(draft.missingFields == [.person])
}

@Test func unreadableTimeIsKeptForTheUser() throws {
    let call = QuickActionCall(function: "add_reminder", arguments: ["title": "Water plants", "due": "when I get home"])
    let draft = try #require(context().draft(from: call, heard: "remind me to water plants when I get home"))
    #expect(draft.due == nil)
    #expect(draft.unreadDue == "when I get home")
}

@Test func unknownFunctionIsRefused() {
    #expect(context().draft(from: QuickActionCall(function: "erase_phone", arguments: [:]), heard: "hi") == nil)
    let disabled = QuickActionContext(actions: [QuickAction(kind: .timer)])
    #expect(disabled.draft(from: QuickActionCall(function: "text_someone", arguments: ["person": "Mom"]), heard: "Mom") == nil)
}

@Test func projectComesFromTheCommandOrTheDefault() throws {
    let call = QuickActionCall(function: "start_coding_thread", arguments: ["idea": "fix the crash", "project": "hanzi"])
    let spoken = try #require(context(last: "hz").draft(from: call, heard: "open iOS keyboard, fix the crash"))
    #expect(spoken.projectID == "ok")
    #expect(try #require(context(last: "hz").draft(from: call, heard: "fix the crash")).projectID == "hz")
    #expect(try #require(context().draft(from: call, heard: "fix the crash")).missingFields == [.project])
}

@Test func shortcutsGetTheirOwnFunctions() throws {
    let functions = QuickActionFunction.functions(for: [lights, water], projects: [])
    #expect(functions.map(\.name) == ["run_shortcut", "run_shortcut_2"])
    #expect(functions[0].description.contains("关灯"))
    #expect(functions[1].actionID == "w" && functions[1].description.contains("When I say how much I drank."))

    let call = QuickActionCall(function: "run_shortcut", arguments: ["input": "500 ml"])
    let draft = try #require(context().draft(from: call, heard: "I drank 500 ml"))
    #expect(draft.action.id == "w" && draft[text: .input] == "500 ml" && draft.isComplete)
    let repeated = QuickActionCall(function: "run_shortcut", arguments: ["input": "log water"])
    #expect(try #require(context().draft(from: repeated, heard: "log water"))[text: .input].isEmpty)
}

@Test(arguments: [
    ("log water", "w", ""), ("Run my log water shortcut.", "w", ""), ("run Log Water with 500 ml", "w", "500 ml"),
    ("start shortcut Log Water: two cups", "w", "two cups"), ("关灯", "l", ""), ("运行快捷指令关灯", "l", ""), ("打开关灯客厅", "l", "客厅"),
])
func rulesFindShortcutsByName(command: String, id: String, input: String) throws {
    let draft = try #require(QuickActionRules.interpret(command, context: context()))
    #expect(draft.action.id == id && draft[text: .input] == input, "\(command)")
}

@Test(arguments: ["run Log Waterfall", "log waterfalls", "I like to log water levels", "run"])
func rulesLeaveOtherCommandsAlone(command: String) {
    #expect(QuickActionRules.interpret(command, context: context()) == nil)
}

@Test func shortcutLinksKeepEveryCharacter() throws {
    let url = try #require(ShortcutLink.run(name: "A&B + 关灯", input: "1+1=2 & more"))
    #expect(url.scheme == "shortcuts" && url.host() == "run-shortcut" && !url.absoluteString.contains("+"))
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(items.map(\.name) == ["name", "input", "text"])
    #expect(items.map(\.value) == ["A&B + 关灯", "text", "1+1=2 & more"])
    #expect(ShortcutLink.run(name: "Log Water")?.absoluteString == "shortcuts://run-shortcut?name=Log%20Water")
    #expect(ShortcutLink.run(name: "  ") == nil)
}

@Test func openAIRequestAndReply() throws {
    let body = try QuickActionOpenAI.requestBody(heard: "timer 5 min", context: context(selected: "default.timer"))
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect((json["tools"] as? [Any])?.count == 1)
    #expect(((json["tool_choice"] as? [String: Any])?["function"] as? [String: Any])?["name"] as? String == "start_timer")

    let reply = #"{"choices":[{"message":{"tool_calls":[{"function":{"name":"start_timer","arguments":"{\"duration\":\"5 min\"}"}}]}}]}"#
    #expect(QuickActionOpenAI.reply(from: Data(reply.utf8))
        == .call(QuickActionCall(function: "start_timer", arguments: ["duration": "5 min"])))
    #expect(QuickActionOpenAI.reply(from: Data(#"{"choices":[{"message":{"content":"none"}}]}"#.utf8)) == .noAction)
    #expect(QuickActionOpenAI.reply(from: Data("oops".utf8)) == nil)
}

@Test func modelRequestNeverHoldsContactsOrAddresses() throws {
    let body = try QuickActionOpenAI.requestBody(heard: "text Alex hi", context: context())
    let text = try #require(String(data: body, encoding: .utf8))
    #expect(!text.contains("hooks") && !text.lowercased().contains("phone number"))
}

@Test(arguments: [
    ("set a timer for 20 minutes", "timer"), ("倒计时二十分钟", "timer"),
    ("remind me to buy milk tomorrow", "reminder"), ("提醒我明天下午三点开会", "reminder"),
    ("text Alex I'm running late", "message"), ("给妈妈发短信说我晚点到", "message"),
    ("start a thread in hanzi to add dark mode", "t3Thread"),
])
func rulesCoverPlainCommands(command: String, kind: String) {
    #expect(QuickActionRules.interpret(command, context: context())?.action.kind.rawValue == kind)
}

@Test func rulesSplitNamesFromMessages() throws {
    let draft = try #require(QuickActionRules.interpret("text Alex I'm running late", context: context()))
    #expect(draft[text: .person] == "Alex")
    #expect(draft[text: .message] == "I'm running late")
    let full = try #require(QuickActionRules.interpret("Tell Alex Chen that lunch is ready", context: context()))
    #expect(full[text: .person] == "Alex Chen")
    #expect(full[text: .message] == "Lunch is ready")
    #expect(QuickActionRules.interpret("what's the weather", context: context()) == nil)
}

@Test func pickingByHandKeepsTheWords() {
    let draft = context().manualDraft(for: QuickAction(kind: .reminder), heard: "dentist friday at 2pm")
    #expect(draft[text: .title] == "Dentist")
    #expect(draft.due == QuickActionDue(date: date(1, 14, month: 1, year: 2027), hasTime: true))
    #expect(context().manualDraft(for: threadAction, heard: "").missingFields == [.project, .idea])
}

// MARK: - Contacts

private func person(_ given: String, _ family: String = "", nickname: String = "", phones: Int = 1) -> QuickActionPerson {
    QuickActionPerson(
        id: given + family, fullName: "\(given) \(family)".trimmingCharacters(in: .whitespaces),
        givenName: given, familyName: family, nickname: nickname,
        phones: (0..<phones).map { .init(number: "555-010\($0)", label: $0 == 1 ? "mobile" : "home") }
    )
}

@Test func contactsRankExactNamesFirst() {
    let people = [
        person("Alex", "Rivera"), person("Alex", "Chen"), person("Alexandra", "Diaz"), person("Mom"),
        person("Robert", "Lee", nickname: "Bob"), person("José", "Ruiz"), person("Alan", "Park"),
        QuickActionPerson(id: "lw", fullName: "李伟", givenName: "伟", familyName: "李", phones: [.init(number: "1", label: "手机")]),
        person("Nophone", phones: 0),
    ]
    func names(_ spoken: String) -> [String] {
        QuickActionContactMatcher.bestMatches(for: spoken, in: people).map(\.fullName)
    }
    #expect(names("Alex") == ["Alex Chen", "Alex Rivera"])
    #expect(names("alex chen") == ["Alex Chen"])
    #expect(names("mom") == ["Mom"])
    #expect(names("Bob") == ["Robert Lee"])
    #expect(names("jose") == ["José Ruiz"])
    #expect(names("Allan") == ["Alan Park"])
    #expect(names("李伟") == ["李伟"])
    #expect(names("Li Wei") == ["李伟"])
    #expect(names("Nophone").isEmpty)
    #expect(names("Zed").isEmpty)
    #expect(names("").isEmpty)
}

@Test func mobileNumberComesFirst() {
    #expect(person("Sam", phones: 3).contacts.map(\.phone) == ["555-0101", "555-0100", "555-0102"])
}

// MARK: - T3

private let webhook = "https://relay.example.com/v1/hooks/0123456789abcdef/hook1/secret-token"

@Test func webhookAddressesAreChecked() {
    #expect(T3Webhook.validatedURL(" \(webhook)\n") != nil)
    for bad in ["http://relay.example.com/v1/hooks/a/b/c", "https://relay.example.com/", "https://u:p@relay.example.com/v1/hooks/a/b/c",
                "https://relay.example.com/v1/hooks/a/b", "file:///v1/hooks/a/b/c", "", "hello"] {
        #expect(T3Webhook.validatedURL(bad) == nil, "\(bad)")
    }
}

@Test func webhookRequestAndOutcomes() throws {
    let delivery = T3Delivery(id: "d1", projectID: "hz", projectName: "hanzi", idea: "Add dark mode", createdAt: 0)
    let request = try T3Webhook.request(for: delivery, url: #require(T3Webhook.validatedURL(webhook)))
    let body = try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
    #expect(body["id"] == "d1" && body["idea"] == "Add dark mode" && body["project"] == "hanzi")
    #expect(T3Webhook.outcome(forStatus: 202) == .accepted)
    #expect(T3Webhook.outcome(forStatus: 429) == .retry)
    #expect(T3Webhook.outcome(forStatus: 503) == .retry)
    for status in [302, 400, 401, 403, 404, 409, 413] {
        guard case .rejected = T3Webhook.outcome(forStatus: status) else {
            Issue.record("\(status) should be rejected")
            continue
        }
    }
}

private final class Counter: @unchecked Sendable {
    var ids: [String] = []
}

@Test func offlineIdeasWaitAndKeepTheirID() async throws {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SharedDefaults(defaults)
    let sent = Counter()
    let online = Counter()
    let sender = T3Sender(transport: { request in
        let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
        sent.ids.append(body["id"] ?? "")
        if online.ids.isEmpty { throw URLError(.notConnectedToInternet) }
        return 202
    }, webhookURL: { _ in T3Webhook.validatedURL(webhook) })
    let delivery = T3Delivery(id: "d1", projectID: "hz", projectName: "hanzi", idea: "x")

    #expect(await sender.send(delivery, defaults: store) == .queued)
    #expect(T3Outbox.load(from: defaults).map(\.id) == ["d1"])
    let stored = try #require(defaults.data(forKey: QuickActionStore.Key.outbox).flatMap { String(data: $0, encoding: .utf8) })
    #expect(!stored.contains("secret-token"))

    online.ids = ["yes"]
    #expect(await sender.flush(defaults: store) == 1)
    #expect(T3Outbox.load(from: defaults).isEmpty)
    #expect(sent.ids == ["d1", "d1"])
}

@Test func rejectedAndUnlinkedIdeasAreNotRetried() async {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SharedDefaults(defaults)
    let delivery = T3Delivery(id: "d1", projectID: "hz", projectName: "hanzi", idea: "x")
    let gone = T3Sender(transport: { _ in 404 }, webhookURL: { _ in T3Webhook.validatedURL(webhook) })
    guard case .rejected = await gone.send(delivery, defaults: store) else { Issue.record("expected rejection"); return }
    let unlinked = T3Sender(transport: { _ in 202 }, webhookURL: { _ in nil })
    guard case .rejected = await unlinked.send(delivery, defaults: store) else { Issue.record("expected rejection"); return }
    #expect(T3Outbox.load(from: defaults).isEmpty)
}

@Test func savedIdeaRefusedLaterWaitsForTheProjectToBeLinkedAgain() async {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SharedDefaults(defaults)
    T3Outbox.add(T3Delivery(id: "d1", projectID: "hz", projectName: "hanzi", idea: "x"), to: defaults)
    let refused = T3Sender(transport: { _ in 409 }, webhookURL: { _ in T3Webhook.validatedURL(webhook) })
    #expect(await refused.flush(defaults: store) == 0)
    #expect(T3Outbox.load(from: defaults).map(\.id) == ["d1"])
    let relinked = T3Sender(transport: { _ in 202 }, webhookURL: { _ in T3Webhook.validatedURL(webhook) })
    #expect(await relinked.flush(defaults: store) == 1)
    #expect(T3Outbox.load(from: defaults).isEmpty)
}

@Test func outboxExpiresBeforeDuplicatesArePossible() {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = T3Delivery(id: "d1", projectID: "hz", projectName: "hanzi", idea: "x", createdAt: Date().timeIntervalSince1970)
    T3Outbox.add(old, to: defaults)
    #expect(T3Outbox.load(from: defaults, now: old.createdAt + 6 * 86_400).isEmpty)
}

// MARK: - Links and storage

@Test func deepLinksRoundTrip() throws {
    for link in [QuickActionDeepLink.run(id: "abc"), .linkT3(name: "hanzi", webhook: webhook), .settings] {
        #expect(try QuickActionDeepLink(#require(link.url)) == link)
    }
    #expect(QuickActionDeepLink(URL(string: "openkeyboard://link-t3?name=x&url=http://evil.example")!) == nil)
    #expect(QuickActionDeepLink(URL(string: "openkeyboard://dictate")!) == nil)
    #expect(QuickActionDeepLink(URL(string: "https://run-action?id=1")!) == nil)
}

@Test func confirmedActionIsHandedOverOnce() {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let draft = QuickActionDraft(id: "a", action: QuickAction(kind: .timer))
    QuickActionHandoff.put(draft, in: defaults)
    #expect(QuickActionHandoff.take(id: "guess", from: defaults) == nil)
    #expect(QuickActionHandoff.take(id: "a", from: defaults) == draft)
    #expect(QuickActionHandoff.take(id: "a", from: defaults) == nil)
    QuickActionHandoff.put(draft, in: defaults, now: 0)
    #expect(QuickActionHandoff.take(id: "a", from: defaults) == nil)
}

@Test func settingsPersistAndHideUnlinkedT3() {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(QuickActionStore.load(from: defaults).runnableActions.map(\.kind) == [.message, .reminder, .timer])
    var settings = QuickActionSettings()
    let project = settings.linkProject(named: "hanzi")
    let relinked = settings.linkProject(named: "Hanzi")
    #expect(relinked.id == project.id)
    #expect(settings.runnableActions.contains { $0.kind == .t3Thread })
    settings.upsert(water)
    settings.setEnabled(false, for: .reminder)
    QuickActionStore.save(settings, to: defaults)
    #expect(QuickActionStore.load(from: defaults) == settings)
    settings.removeProject(id: project.id)
    #expect(!settings.runnableActions.contains { $0.kind == .t3Thread })
    settings.isEnabled = false
    #expect(settings.runnableActions.isEmpty)
}

@Test func olderSettingsGainEveryBuiltInAction() throws {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = #"{"isEnabled":true,"projects":[{"id":"hz","name":"hanzi"}],"actions":[{"id":"x","kind":"timer","name":"Tea","whenToUse":"tea","isEnabled":false,"hints":{"label":"y"}},{"id":"y","kind":"reminder","name":"Groceries","whenToUse":"food","isEnabled":true,"hints":{},"reminderListID":"z"}]}"#
    defaults.set(Data(old.utf8), forKey: QuickActionStore.Key.settings)
    let settings = QuickActionStore.load(from: defaults)
    #expect(settings.projects.map(\.id) == ["hz"])
    #expect(settings.actions.map(\.name) == ["Text Someone", "Reminder", "Timer", "Start T3 Thread"])
    #expect(settings.actions.map(\.isEnabled) == [true, true, false, true])
}

@Test func dictationPurposeSurvivesOldAndNewData() throws {
    let (defaults, suite) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let state = DictationIPCState(phase: .ready, finalTranscript: "text Mom", purpose: .action)
    DictationIPC.saveState(state, to: defaults, notify: false)
    #expect(DictationIPC.loadState(from: defaults).purpose == .action)

    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
    json["storedPurpose"] = nil
    let old = try JSONDecoder().decode(DictationIPCState.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.purpose == .dictation && old.finalTranscript == "text Mom")

    let url = try #require(DictationDeepLink.url(languageID: "en", purpose: .action))
    #expect(DictationDeepLink.parse(url).purpose == .action)
    #expect(DictationDeepLink.parse(try #require(DictationDeepLink.url(languageID: "en"))).purpose == .dictation)
}

// MARK: - Flow

private func confirmableFlow() -> QuickActionFlow {
    var flow = QuickActionFlow()
    flow.open()
    var draft = QuickActionDraft(action: QuickAction(kind: .timer))
    draft.duration = 60
    flow.present(draft)
    return flow
}

@Test func doubleTapRunsOnce() {
    var flow = confirmableFlow()
    let first = flow.confirm(), second = flow.confirm()
    #expect(first != nil && second == nil)
}

@Test func incompleteDraftCannotRun() {
    var flow = confirmableFlow()
    flow.update { $0.duration = nil }
    let run = flow.confirm()
    #expect(run == nil && flow.phase == .confirm)
}

@Test func lateAnswersAreIgnored() throws {
    var flow = QuickActionFlow()
    flow.open()
    let tokenValue = flow.beginInterpreting("timer 5 min")
    let token = try #require(tokenValue)
    flow.close()
    flow.finishInterpreting(.noAction, token: token)
    #expect(flow.phase == .hidden)

    flow.open()
    let secondValue = flow.beginInterpreting("timer 5 min")
    let second = try #require(secondValue)
    flow.finishInterpreting(.noAction, token: token)
    #expect(flow.phase == .interpreting)
    flow.finishInterpreting(.noAction, token: second)
    #expect(flow.phase == .capture && flow.heard == "timer 5 min" && flow.notice != nil)

    var running = confirmableFlow()
    let runValue = running.confirm()
    let run = try #require(runValue)
    running.close()
    running.finishRunning(.init(message: "Done"), token: run.token)
    #expect(running.phase == .hidden)
}

@Test func failureKeepsTheCard() throws {
    var flow = confirmableFlow()
    let id = flow.draft?.id
    let runValue = flow.confirm()
    let run = try #require(runValue)
    flow.finishRunning(.init(message: "No", isError: true), token: run.token)
    #expect(flow.phase == .confirm && flow.draft?.id == id && flow.notice == "No")
    let retry = flow.confirm()
    #expect(retry != nil)
}

@Test func editingGoesToTheRightPlaceAndBack() {
    var flow = confirmableFlow()
    flow.edit(.duration)
    #expect(flow.phase == .choose(.duration))
    flow.returnToCard()
    flow.edit(.label)
    #expect(flow.phase == .compose(.label) && !flow.showsPanel)
    flow.returnToCard()
    flow.edit(.title)
    #expect(flow.phase == .confirm)
}

@Test(arguments: [
    ("tea timer three minutes", "Tea"), ("set a pasta timer for 9 minutes", "Pasta"), ("Start the laundry timer 1 hour", "Laundry"),
    ("set a timer for 20 minutes", nil), ("20 minute timer", nil), ("start a new timer 5 min", nil), ("timer 5 min", nil),
] as [(String, String?)])
func timerNameIsReadFromTheCommand(command: String, name: String?) throws {
    #expect(QuickActionRules.timerLabel(in: command) == name)
    let context = QuickActionContext(actions: [QuickAction(id: "default.timer", kind: .timer)])
    let function = try #require(context.functions.first)
    let draft = context.draft(from: QuickActionCall(function: function.name, arguments: ["duration": "5 min"]), heard: command)
    #expect(draft?[text: .label] == name ?? "")
}

@Test func abandonedRecordingIsRemembered() throws {
    let suite = "abandoned-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    DictationIPC.setAbandonedSessionID("a", in: defaults)
    #expect(DictationIPC.abandonedSessionID(from: defaults) == "a")
    DictationIPC.setAbandonedSessionID(nil, in: defaults)
    #expect(DictationIPC.abandonedSessionID(from: defaults) == nil)
}
