import Foundation
import Testing
@testable import Notch

// MARK: - Test doubles

private func stubTransport() -> DraftaMCPTransport {
    DraftaMCPTransport(connect: { () async throws -> any DraftaToolSession in
        throw CaptureError.draftaUnavailable
    })
}

private func stubAppleEvents() -> CaptureAppleEvents {
    CaptureAppleEvents(
        runAppleScript: { (_ source: String) async -> CaptureScriptResult in
            .failure(-1, "tests never run Apple Events")
        },
        runningBundleIDs: { () async -> Set<String> in [] }
    )
}

private actor ScriptRecorder {
    private(set) var scripts: [String] = []

    func run(_ source: String) -> CaptureScriptResult {
        scripts.append(source)
        return CaptureScriptResult(text: "")
    }

    func record() -> [String] { scripts }
}

@MainActor
private func tempStorageURL() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "notch-capture-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@MainActor
private func isolatedDefaults() -> (defaults: UserDefaults, suite: String) {
    let suite = "notch-capture-tests-\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

// MARK: - JSON-RPC 2.0 codec

@Test func mcRequestEncodesInitialize() throws {
    let params: JSONValue = .object([
        "protocolVersion": .string("2024-11-05"),
        "capabilities": .object([:]),
        "clientInfo": .object(["name": .string("Notch"), "version": .string("1.0")])
    ])
    let request = MCPCodec.request(id: 1, method: "initialize", params: params)
    guard case .object(let fields) = request else {
        Issue.record("request is not an object")
        return
    }
    #expect(fields["jsonrpc"] == .string("2.0"))
    #expect(fields["id"] == .int(1))
    #expect(fields["method"] == .string("initialize"))
    #expect(fields["params"] == params)

    let decoded = try JSONValue.decodeData(request.encodeData())
    #expect(decoded == request)
}

@Test func mcResponseDecodesResultAndError() {
    let result = JSONValue.object([
        "jsonrpc": .string("2.0"),
        "id": .int(1),
        "result": .object(["content": .array([.object(["type": .string("text"), "text": .string("привет")])])])
    ])
    let parsed = MCPCodec.parse(result)
    #expect(parsed?.id == .int(1))
    #expect(parsed?.result != nil)
    #expect(parsed?.error == nil)
    #expect(MCPResultParsing.joinedText(parsed!.result!) == "привет")

    let error = JSONValue.object([
        "jsonrpc": .string("2.0"),
        "id": .int(2),
        "error": .object(["code": .int(-32600), "message": .string("Invalid Request")])
    ])
    let errorParsed = MCPCodec.parse(error)
    #expect(errorParsed?.result == nil)
    #expect(MCPCodec.errorCode(errorParsed?.error) == -32600)
    #expect(MCPCodec.errorMessage(errorParsed?.error) == "Invalid Request")
}

@Test func mcNotificationsAreNotResponses() throws {
    let note = MCPCodec.notification(method: "notifications/initialized", params: nil)
    guard case .object(let fields) = note else {
        Issue.record("notification is not an object")
        return
    }
    #expect(fields["method"] == .string("notifications/initialized"))
    #expect(fields["id"] == nil)
    #expect(MCPCodec.parse(note) == nil)

    let decoded = try JSONValue.decodeData(note.encodeData())
    #expect(decoded == note)
}

// MARK: - Drafta tool schemas

@Test func toolsCallSearchNotesArguments() {
    let arguments = DraftaToolParams.searchNotes(query: "неделя", notebook: "Работа", tag: "drafta/export", limit: 50)
    let call = DraftaToolParams.toolsCall(name: "search_notes", arguments: arguments)
    guard case .object(let fields) = call else {
        Issue.record("tools/call is not an object")
        return
    }
    #expect(fields["name"] == .string("search_notes"))
    guard case .object(let a)? = fields["arguments"] else {
        Issue.record("arguments is not an object")
        return
    }
    #expect(a["query"] == .string("неделя"))
    #expect(a["notebook"] == .string("Работа"))
    #expect(a["tag"] == .string("drafta/export"))
    #expect(a["limit"] == .int(50))
}

@Test func toolsCallSearchNotesOmitsOptionalFields() {
    let arguments = DraftaToolParams.searchNotes(query: nil, notebook: nil, tag: nil, limit: nil)
    guard case .object(let a) = arguments else {
        Issue.record("arguments is not an object")
        return
    }
    #expect(a.isEmpty)
}

@Test func createNoteStripsAndDeduplicatesTags() {
    let arguments = DraftaToolParams.createNote(
        title: "Т",
        content: "С",
        notebook: "Работа",
        tags: ["#работа", "#drafta/export", "личное", "#работа"]
    )
    guard case .object(let a) = arguments else {
        Issue.record("arguments is not an object")
        return
    }
    #expect(a["title"] == .string("Т"))
    #expect(a["content"] == .string("С"))
    #expect(a["notebook"] == .string("Работа"))
    #expect(a["tags"] == .array([.string("работа"), .string("drafta/export"), .string("личное")]))
}

@Test func basicToolParamsRoundTrip() throws {
    let cases: [(String, JSONValue)] = [
        ("list_notebooks", DraftaToolParams.listNotebooks()),
        ("list_tags", DraftaToolParams.listTags()),
        ("read_note", DraftaToolParams.readNote(note: "uuid-1")),
        ("append_to_note", DraftaToolParams.appendToNote(note: "note", text: "текст"))
    ]
    for (name, params) in cases {
        let request = MCPCodec.request(id: 7, method: "tools/call", params: DraftaToolParams.toolsCall(name: name, arguments: params))
        let decoded = try JSONValue.decodeData(request.encodeData())
        #expect(decoded == request)
    }
    #expect(DraftaToolParams.listNotebooks() == .object([:]))
    #expect(DraftaToolParams.listTags() == .object([:]))
    #expect(DraftaToolParams.readNote(note: "uuid-1") == .object(["note": .string("uuid-1")]))
    #expect(DraftaToolParams.appendToNote(note: "note", text: "текст") == .object(["note": .string("note"), "text": .string("текст")]))
}

// MARK: - Tag normalization

@Test func tagNormalization() {
    #expect(DraftaTag.normalize(["#work", " #personal ", "", "work", "drafta/export", "#drafta/export"])
            == ["work", "personal", "drafta/export"])
    #expect(DraftaTag.normalize("#a, b, #b, drafta/export") == ["a", "b", "drafta/export"])
    #expect(DraftaTag.normalize([]) == [])
}

// MARK: - Local draft persistence and recovery

@MainActor
@Test func draftPersistsAndRecoversAcrossRestart() throws {
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let first = CaptureModel(
        storageDirectory: directory,
        transport: stubTransport(),
        appleEvents: stubAppleEvents(),
        defaults: defaults,
        optInKey: "capture-tests"
    )
    first.draft.title = "Черновик"
    first.draft.body = "Текст заметки"
    first.draft.tagsText = "#работа, drafta/export"
    first.draft.mode = .append
    first.draft.noteID = "note-123"
    first.persistDraft()

    let second = CaptureModel(
        storageDirectory: directory,
        transport: stubTransport(),
        appleEvents: stubAppleEvents(),
        defaults: defaults,
        optInKey: "capture-tests"
    )
    second.start()
    #expect(second.draft.title == "Черновик")
    #expect(second.draft.body == "Текст заметки")
    #expect(second.draft.mode == .append)
    #expect(second.draft.noteID == "note-123")
    #expect(second.hasRecoveredDraft)

    second.clearDraft()

    let third = CaptureModel(
        storageDirectory: directory,
        transport: stubTransport(),
        appleEvents: stubAppleEvents(),
        defaults: defaults,
        optInKey: "capture-tests"
    )
    third.start()
    #expect(third.draft.title.isEmpty)
    #expect(third.draft.body.isEmpty)
    #expect(!third.hasRecoveredDraft)
}

// MARK: - AppleScript escaping

@Test func appleScriptLiteralEscaping() {
    #expect(AppleScriptEscaping.literal(#"say "hi""#) == #"say \"hi\""#)
    #expect(AppleScriptEscaping.literal(#"a\b"#) == #"a\\b"#)
    #expect(AppleScriptEscaping.literal("Привет, мир") == "Привет, мир")
}

@Test func appleScriptMultilineEscaping() {
    let expression = AppleScriptEscaping.multilineExpression("первая \"строка\"\nвторая \\ строка")
    #expect(expression.hasPrefix("\"первая \\\"строка\\\"\""))
    #expect(expression.contains(" & linefeed & "))
    #expect(expression.hasSuffix("\"вторая \\\\ строка\""))
    #expect(AppleScriptEscaping.multilineExpression("") == "\"\"")
}

// MARK: - Mail parser and formatting

@Test func mailUnreadParser() {
    let separator = MailParser.fieldSeparator
    let line = "123" + separator + "Тема" + separator + "Иван Петров" + separator + "12 дек" + separator + "Текст письма"
    let messages = MailParser.parseUnread(line + "\n")
    #expect(messages.count == 1)
    #expect(messages[0].messageID == "123")
    #expect(messages[0].subject == "Тема")
    #expect(messages[0].sender == "Иван Петров")
    #expect(messages[0].dateText == "12 дек")
    #expect(messages[0].snippet == "Текст письма")

    #expect(MailParser.parseUnread("мусорная строка").isEmpty)
    #expect(MailParser.parseUnread("").isEmpty)
}

@Test func mailUnreadParserToleratesMissingSnippet() {
    let separator = MailParser.fieldSeparator
    let line = "7" + separator + "Без сниппета" + separator + "Аноним" + separator + "1 янв"
    let messages = MailParser.parseUnread(line)
    #expect(messages.count == 1)
    #expect(messages[0].snippet.isEmpty)
}

@Test func mailNoteFormatting() {
    let message = MailMessage(messageID: "1", subject: "Тема", sender: "Иван", dateText: "12 дек", snippet: "Содержимое")
    #expect(CaptureModel.mailNoteTitle(message) == "Тема")
    #expect(CaptureModel.mailNoteBody(message) == "От: Иван\n\nДата: 12 дек\n\nСодержимое")

    let blank = MailMessage(messageID: "2", subject: "", sender: "", dateText: "", snippet: "")
    #expect(CaptureModel.mailNoteTitle(blank) == "Письмо")
    #expect(CaptureModel.mailNoteBody(blank) == "")
}

// MARK: - Opt-in / running-app guard

@Test func appleEventsGuardRequiresOptInAndRunningApp() {
    #expect(!CaptureModel.canRunAppleEvents(isOptedIn: false, runningBundleIDs: [CaptureBundleID.mail], requiredBundleID: CaptureBundleID.mail))
    #expect(!CaptureModel.canRunAppleEvents(isOptedIn: true, runningBundleIDs: [], requiredBundleID: CaptureBundleID.mail))
    #expect(CaptureModel.canRunAppleEvents(isOptedIn: true, runningBundleIDs: [CaptureBundleID.mail], requiredBundleID: CaptureBundleID.mail))
    #expect(CaptureModel.canRunAppleEvents(isOptedIn: false, runningBundleIDs: [CaptureBundleID.notes], requiredBundleID: CaptureBundleID.notes) == false)
}

@MainActor
@Test func mailRefreshIsGatedWithoutOptIn() async {
    let recorder = ScriptRecorder()
    let environment = CaptureAppleEvents(
        runAppleScript: { source in await recorder.run(source) },
        runningBundleIDs: { [CaptureBundleID.mail] }
    )
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = CaptureModel(storageDirectory: directory, transport: stubTransport(), appleEvents: environment, defaults: defaults, optInKey: "capture-tests")
    #expect(!model.isMailOptedIn)
    await model.refreshMail()

    let recorded = await recorder.record()
    #expect(recorded.isEmpty)
    #expect(model.mailMessages.isEmpty)
}

@MainActor
@Test func mailRefreshIsGatedWhenMailNotRunning() async {
    let recorder = ScriptRecorder()
    let environment = CaptureAppleEvents(
        runAppleScript: { source in await recorder.run(source) },
        runningBundleIDs: { [] }
    )
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = CaptureModel(storageDirectory: directory, transport: stubTransport(), appleEvents: environment, defaults: defaults, optInKey: "capture-tests")
    model.setMailOptIn(true)
    await model.refreshMail()

    let recorded = await recorder.record()
    #expect(recorded.isEmpty)
}

@MainActor
@Test func mailMessageOpenRunsScriptWhenMailIsRunning() async {
    let recorder = ScriptRecorder()
    let environment = CaptureAppleEvents(
        runAppleScript: { source in await recorder.run(source) },
        runningBundleIDs: { [CaptureBundleID.mail] }
    )
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = CaptureModel(
        storageDirectory: directory,
        transport: stubTransport(),
        appleEvents: environment,
        defaults: defaults,
        optInKey: "capture-tests"
    )
    model.setMailOptIn(true)
    await model.openMailMessage(MailMessage(
        messageID: "42",
        subject: "Тема",
        sender: "Иван",
        dateText: "12 дек",
        snippet: ""
    ))

    let recorded = await recorder.record()
    #expect(recorded.count == 1)
    #expect(recorded.first?.contains("whose id is 42") == true)
}

@MainActor
@Test func appleNotesSaveSkipsWhenNotesNotRunning() async {
    let recorder = ScriptRecorder()
    let environment = CaptureAppleEvents(
        runAppleScript: { source in await recorder.run(source) },
        runningBundleIDs: { [] }
    )
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = CaptureModel(storageDirectory: directory, transport: stubTransport(), appleEvents: environment, defaults: defaults, optInKey: "capture-tests")
    model.draft.title = "Заметка"
    model.draft.body = "Текст"
    await model.saveToAppleNotes()

    let recorded = await recorder.record()
    #expect(recorded.isEmpty)
    #expect(model.draft.title == "Заметка")
}

@MainActor
@Test func appleNotesSaveRunsScriptOnlyWhenRunning() async {
    let recorder = ScriptRecorder()
    let environment = CaptureAppleEvents(
        runAppleScript: { source in await recorder.run(source) },
        runningBundleIDs: { [CaptureBundleID.notes] }
    )
    let directory = tempStorageURL()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = CaptureModel(storageDirectory: directory, transport: stubTransport(), appleEvents: environment, defaults: defaults, optInKey: "capture-tests")
    model.draft.title = "Быстрая заметка"
    model.draft.body = "Текст\nВторая строка"
    await model.saveToAppleNotes()

    let recorded = await recorder.record()
    #expect(recorded.count == 1)
    #expect(recorded.first?.contains("Notes") == true)
    #expect(model.draft.title.isEmpty)
    #expect(model.draft.body.isEmpty)
}
