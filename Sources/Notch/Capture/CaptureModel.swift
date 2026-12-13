import Foundation
import Observation

// MARK: - Draft

enum DraftTargetMode: String, Codable, Sendable, Equatable {
    case create
    case append
}

/// Persisted quick-capture draft. Restored on `start()` so typed notes are
/// never lost when the panel closes or Notch restarts.
struct CaptureDraft: Codable, Equatable, Sendable {
    var title = ""
    var body = ""
    var notebook: String?
    var tagsText = ""
    var mode: DraftTargetMode = .create
    var noteID: String?
}

enum MailSaveTarget: Sendable, Equatable {
    case drafta
    case appleNotes
}

// MARK: - Model

/// Capture lane: Drafta quick capture and search plus Apple Notes/Mail.
/// Owned by `Hub`; UI gets the instance from `hub.capture`.
@MainActor @Observable final class CaptureModel {
    static let mailOptInDefaultsKey = "capture.mailAppleEventsEnabled"

    var feedback: Feedback = { _, _, _ in }

    // Quick-capture draft (bindable from the view).
    var draft = CaptureDraft()
    private(set) var saving = false
    var hasRecoveredDraft = false
    var appendTargetTitle = ""

    // Drafta state.
    private(set) var draftaAvailable = false
    private(set) var notebooks: [String] = []
    private(set) var tags: [String] = []
    var statusMessage: String?

    // Drafta search state.
    var searchQuery = ""
    var searchNotebook: String?
    var searchTag: String?
    private(set) var searchResults: [DraftaNote] = []
    private(set) var previewNote: DraftaNote?
    private(set) var previewText = ""
    private(set) var isSearching = false

    // Mail state.
    private(set) var isMailOptedIn: Bool
    private(set) var mailMessages: [MailMessage] = []
    var mailError: String?
    private(set) var isMailRefreshing = false

    @ObservationIgnored private let draftURL: URL
    @ObservationIgnored private let transport: DraftaMCPTransport
    @ObservationIgnored private let appleEvents: CaptureAppleEvents
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let optInKey: String
    @ObservationIgnored private var mcp: (any DraftaToolSession)?
    @ObservationIgnored private var started = false

    /// `nil` keeps the real Application Support location; tests inject a
    /// disposable directory and mock transports.
    init(
        storageDirectory: URL? = nil,
        transport: DraftaMCPTransport = .live,
        appleEvents: CaptureAppleEvents = .live,
        defaults: UserDefaults = .standard,
        optInKey: String = CaptureModel.mailOptInDefaultsKey
    ) {
        let base = storageDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appending(path: "Notch/Capture", directoryHint: .isDirectory)
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appending(path: "Library/Application Support/Notch/Capture", directoryHint: .isDirectory)
        draftURL = base.standardizedFileURL.appending(path: "draft.json", directoryHint: .notDirectory)
        self.transport = transport
        self.appleEvents = appleEvents
        self.defaults = defaults
        self.optInKey = optInKey
        self.isMailOptedIn = defaults.bool(forKey: optInKey)
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        restoreDraft()
    }

    func stop() {
        guard started else { return }
        started = false
        persistDraft()
        let client = mcp
        mcp = nil
        Task { await client?.close() }
    }

    // MARK: - Drafta connection

    /// Connects to Drafta once and loads notebooks/tags. Calm Russian status
    /// when the binary is missing; never crashes.
    @discardableResult
    func refreshDrafta() async -> Bool {
        do {
            let client = try await transport.connect()
            let old = mcp
            mcp = client
            Task { await old?.close() }
            draftaAvailable = true
            statusMessage = nil
            notebooks = MCPResultParsing.stringList(
                try await client.callTool("list_notebooks", arguments: DraftaToolParams.listNotebooks())
            )
            tags = MCPResultParsing.stringList(
                try await client.callTool("list_tags", arguments: DraftaToolParams.listTags())
            )
            return true
        } catch {
            await mcp?.close()
            mcp = nil
            draftaAvailable = false
            statusMessage = "Drafta не найден. Установите Drafta или drafta-mcp в PATH."
            return false
        }
    }

    func prepareDrafta() async {
        if mcp == nil {
            await refreshDrafta()
        }
    }

    private func client() async -> (any DraftaToolSession)? {
        if let mcp { return mcp }
        await refreshDrafta()
        return mcp
    }

    // MARK: - Draft persistence

    func persistDraft() {
        ensureDraftDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(draft).write(to: draftURL, options: .atomic)
        } catch { feedback("exclamationmark.triangle", "Не удалось сохранить черновик", error.localizedDescription) }
    }

    private func restoreDraft() {
        guard let data = try? Data(contentsOf: draftURL),
              let decoded = try? JSONDecoder().decode(CaptureDraft.self, from: data) else { return }
        draft = decoded
        hasRecoveredDraft = !(decoded.title.isEmpty && decoded.body.isEmpty)
        if decoded.mode == .append, let noteID = decoded.noteID, !noteID.isEmpty {
            appendTargetTitle = noteID
        }
    }

    func clearDraft(announce: Bool = true) {
        draft = CaptureDraft()
        hasRecoveredDraft = false
        appendTargetTitle = ""
        persistDraft()
        if announce { feedback("trash.slash", "Черновик очищен", "") }
    }

    private func ensureDraftDirectory() {
        try? FileManager.default.createDirectory(
            at: draftURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    // MARK: - Drafta quick capture

    func saveToDrafta() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let draft = self.draft
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = draft.body
        guard !title.isEmpty || !body.isEmpty else {
            feedback("square.and.pencil", "Пустая заметка", "Введите заголовок или текст")
            return
        }
        guard let client = await self.client() else {
            feedback("exclamationmark.triangle", "Drafta недоступен", statusMessage ?? "Установите Drafta")
            return
        }
        do {
            let scriptedTitle = title.isEmpty ? "Быстрая заметка" : title
            if draft.mode == .append, let noteID = draft.noteID, !noteID.isEmpty {
                let arguments = DraftaToolParams.appendToNote(note: noteID, text: body.isEmpty ? title : body)
                _ = try await client.callTool("append_to_note", arguments: arguments)
                feedback("text.append", "Дописано в Drafta", noteID)
            } else {
                let arguments = DraftaToolParams.createNote(
                    title: scriptedTitle,
                    content: body.isEmpty ? title : body,
                    notebook: draft.notebook,
                    tags: DraftaTag.normalize(draft.tagsText)
                )
                let result = try await client.callTool("create_note", arguments: arguments)
                let created = MCPResultParsing.joinedText(result).trimmingCharacters(in: .whitespacesAndNewlines)
                feedback("note.text", "Сохранено в Drafta", created.isEmpty ? scriptedTitle : created)
            }
            if self.draft == draft { clearDraft(announce: false) }
        } catch {
            feedback("exclamationmark.triangle", "Не удалось сохранить", Self.russianMCPError(error))
        }
    }

    // MARK: - Drafta search

    func searchDrafta() async {
        guard let client = await self.client() else {
            feedback("magnifyingglass", "Drafta недоступен", statusMessage ?? "Установите Drafta")
            return
        }
        isSearching = true
        defer { isSearching = false }
        let arguments = DraftaToolParams.searchNotes(
            query: emptyToNil(searchQuery),
            notebook: emptyToNil(searchNotebook),
            tag: emptyToNil(searchTag),
            limit: 50
        )
        do {
            let result = try await client.callTool("search_notes", arguments: arguments)
            searchResults = MCPResultParsing.notes(result)
            previewNote = nil
            previewText = ""
            feedback("magnifyingglass", "Поиск завершён", "Найдено: \(searchResults.count)")
        } catch {
            searchResults = []
            feedback("exclamationmark.triangle", "Поиск не удался", Self.russianMCPError(error))
        }
    }

    func previewNote(_ note: DraftaNote) async {
        guard let client = mcp else {
            feedback("doc.text", "Drafta недоступен", statusMessage ?? "Установите Drafta")
            return
        }
        do {
            let result = try await client.callTool("read_note", arguments: DraftaToolParams.readNote(note: note.id))
            previewNote = note
            previewText = MCPResultParsing.joinedText(result)
        } catch {
            previewText = ""
            feedback("exclamationmark.triangle", "Не удалось прочитать", Self.russianMCPError(error))
        }
    }

    func selectAsAppendTarget(_ note: DraftaNote) {
        draft.mode = .append
        draft.noteID = note.id
        appendTargetTitle = note.title
        persistDraft()
        feedback("text.append", "Цель выбрана", note.title)
    }

    func switchToCreateMode() {
        draft.mode = .create
        draft.noteID = nil
        appendTargetTitle = ""
        persistDraft()
    }

    // MARK: - Apple Notes

    func saveToAppleNotes() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let draft = self.draft
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = draft.body
        guard !title.isEmpty || !body.isEmpty else {
            feedback("square.and.pencil", "Пустая заметка", "Введите заголовок или текст")
            return
        }
        let bundleIDs = await appleEvents.runningBundleIDs()
        guard bundleIDs.contains(CaptureBundleID.notes) else {
            feedback("exclamationmark.triangle", "Заметки не запущены", "Запустите «Заметки» вручную и повторите.")
            return
        }
        let script = CaptureScript.createNote(title: title, body: body)
        let result = await appleEvents.runAppleScript(script)
        if let code = result.errorCode {
            if code == -1743 {
                feedback("lock.fill", "Нет доступа к «Заметкам»", "Откройте Системные настройки → Автоматизация и разрешите Notch.")
            } else {
                feedback("exclamationmark.triangle", "Не удалось сохранить", "Код ошибки \(code).")
            }
            return
        }
        let scriptedTitle = title.isEmpty ? "Быстрая заметка" : title
        if self.draft == draft { clearDraft(announce: false) }
        feedback("note.text", "Сохранено в «Заметки»", scriptedTitle)
    }

    // MARK: - Apple Mail

    func setMailOptIn(_ enabled: Bool) {
        isMailOptedIn = enabled
        defaults.set(enabled, forKey: optInKey)
        if !enabled {
            mailMessages = []
            mailError = nil
        }
    }

    func refreshMail() async {
        guard isMailOptedIn else {
            feedback("envelope", "Почта выключена", "Включите доступ к непрочитанным письмам.")
            return
        }
        let bundleIDs = await appleEvents.runningBundleIDs()
        guard bundleIDs.contains(CaptureBundleID.mail) else {
            mailError = "Почта не запущена. Запустите «Почту» вручную."
            feedback("envelope", "Почта не запущена", mailError ?? "")
            return
        }
        isMailRefreshing = true
        defer { isMailRefreshing = false }
        let result = await appleEvents.runAppleScript(CaptureScript.unreadMessages())
        if let code = result.errorCode {
            if code == -1743 {
                mailError = "Нет доступа к «Почте». Откройте Системные настройки → Автоматизация и разрешите Notch."
                feedback("lock.fill", "Нет доступа к «Почте»", mailError ?? "")
            } else {
                mailError = "Почта не отвечает. Код \(code)."
                feedback("exclamationmark.triangle", "Почта не отвечает", mailError ?? "")
            }
            return
        }
        let messages = MailParser.parseUnread(result.text ?? "")
        mailMessages = messages
        mailError = nil
        feedback("envelope.badge", "Непрочитанные письма", "Писем: \(messages.count)")
    }

    func openMailMessage(_ message: MailMessage) async {
        guard isMailOptedIn, message.messageID.allSatisfy(\.isNumber) else {
            feedback("envelope", "Действие недоступно", "Включите доступ к почте и повторите.")
            return
        }
        let bundleIDs = await appleEvents.runningBundleIDs()
        guard bundleIDs.contains(CaptureBundleID.mail) else {
            feedback("envelope", "Почта не запущена", "Запустите «Почту» вручную.")
            return
        }
        let result = await appleEvents.runAppleScript(CaptureScript.openMessage(messageID: message.messageID))
        if let code = result.errorCode {
            if code == -1743 {
                feedback("lock.fill", "Нет доступа к «Почте»", "Откройте Системные настройки → Автоматизация и разрешите Notch.")
            } else {
                feedback("exclamationmark.triangle", "Не удалось открыть", "Код ошибки \(code).")
            }
            return
        }
        feedback("envelope.open", "Письмо открыто", message.subject.isEmpty ? "Почта" : message.subject)
    }

    func saveMailToNote(_ message: MailMessage, target: MailSaveTarget) async {
        guard isMailOptedIn, !saving else { return }
        saving = true
        defer { saving = false }
        let title = Self.mailNoteTitle(message)
        let body = Self.mailNoteBody(message)
        switch target {
        case .drafta:
            guard let client = await self.client() else {
                guard draft.title.isEmpty, draft.body.isEmpty, draft.mode == .create else {
                    feedback("exclamationmark.triangle", "Черновик уже занят", "Сохраните его перед переносом письма")
                    return
                }
                draft.title = title
                draft.body = body
                persistDraft()
                feedback("square.and.pencil", "Перенесено в черновик", "Drafta недоступен — письмо в черновике")
                return
            }
            do {
                let arguments = DraftaToolParams.createNote(title: title, content: body, notebook: nil, tags: [])
                let result = try await client.callTool("create_note", arguments: arguments)
                let created = MCPResultParsing.joinedText(result).trimmingCharacters(in: .whitespacesAndNewlines)
                feedback("note.text", "Сохранено в Drafta", created.isEmpty ? title : created)
            } catch {
                feedback("exclamationmark.triangle", "Не удалось сохранить", Self.russianMCPError(error))
            }
        case .appleNotes:
            let bundleIDs = await appleEvents.runningBundleIDs()
            guard bundleIDs.contains(CaptureBundleID.notes) else {
                feedback("exclamationmark.triangle", "Заметки не запущены", "Запустите «Заметки» вручную.")
                return
            }
            let result = await appleEvents.runAppleScript(CaptureScript.createNote(title: title, body: body))
            if let code = result.errorCode {
                if code == -1743 {
                    feedback("lock.fill", "Нет доступа к «Заметкам»", "Откройте Системные настройки → Автоматизация и разрешите Notch.")
                } else {
                    feedback("exclamationmark.triangle", "Не удалось сохранить", "Код ошибки \(code).")
                }
                return
            }
            feedback("note.text", "Сохранено в «Заметки»", title)
        }
    }

    // MARK: - Pure helpers

    /// Opt-in and running-app guard shared by Mail reads and Notes writes.
    nonisolated static func canRunAppleEvents(isOptedIn: Bool, runningBundleIDs: Set<String>, requiredBundleID: String) -> Bool {
        isOptedIn && runningBundleIDs.contains(requiredBundleID)
    }

    nonisolated static func mailNoteTitle(_ message: MailMessage) -> String {
        let subject = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return subject.isEmpty ? "Письмо" : subject
    }

    nonisolated static func mailNoteBody(_ message: MailMessage) -> String {
        var lines: [String] = []
        let sender = message.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateText = message.dateText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sender.isEmpty { lines.append("От: \(sender)") }
        if !dateText.isEmpty { lines.append("Дата: \(dateText)") }
        let snippet = message.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !snippet.isEmpty { lines.append(snippet) }
        return lines.joined(separator: "\n\n")
    }

    nonisolated static func russianMCPError(_ error: Error) -> String {
        "Проверьте, что Drafta запущен и drafta-mcp доступен."
    }

    private func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
