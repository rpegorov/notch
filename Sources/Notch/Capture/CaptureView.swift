import SwiftUI

/// Capture page: quick Drafta note, Drafta search and unread Mail.
struct CaptureView: View {
    @Environment(Hub.self) private var hub
    @State private var section: CaptureSection = .draft

    enum CaptureSection: String, CaseIterable, Identifiable {
        case draft = "Черновик"
        case search = "Drafta"
        case mail = "Почта"
        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Picker("Раздел", selection: $section) {
                ForEach(CaptureSection.allCases) { page in
                    Text(page.rawValue).tag(page)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch section {
            case .draft: CaptureDraftSectionView()
            case .search: CaptureSearchSectionView()
            case .mail: CaptureMailSectionView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: hub.capture.draft.noteID) { if hub.capture.draft.noteID != nil { section = .draft } }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "square.and.pencil")
                .foregroundStyle(Color.accentColor)
            Text("Заметки").font(.headline)
            Spacer(minLength: 0)
            if hub.capture.draftaAvailable {
                Label("Drafta", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor.opacity(0.8))
            }
        }
    }
}

/// Quick capture and local recovery.
struct CaptureDraftSectionView: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var capture = hub.capture
        VStack(alignment: .leading, spacing: 8) {
            if capture.hasRecoveredDraft {
                Label("Черновик восстановлен", systemImage: "arrow.counterclockwise.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }

            TextField("Заголовок", text: $capture.draft.title)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            TextEditor(text: $capture.draft.body)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 6)
                .frame(minHeight: 84, maxHeight: 126)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            notebookPicker($capture.draft.notebook)

            TextField("Теги: #работа, drafta/export", text: $capture.draft.tagsText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            if capture.draft.mode == .append {
                HStack(spacing: 6) {
                    Label("Дописать в: \(capture.appendTargetTitle)", systemImage: "text.append")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Создать новую") {
                        hub.capture.switchToCreateMode()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Button {
                    Task { await hub.capture.saveToDrafta() }
                } label: {
                    Label("В Drafta", systemImage: "square.and.arrow.down")
                }
                Button {
                    Task { await hub.capture.saveToAppleNotes() }
                } label: {
                    Label("В Apple Notes", systemImage: "note.text")
                }
                Spacer(minLength: 0)
                Button {
                    hub.capture.clearDraft()
                } label: {
                    Label("Очистить черновик", systemImage: "trash.slash")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(capture.saving)
        }
        .onChange(of: capture.draft) {
            hub.capture.persistDraft()
        }
    }

    private func notebookPicker(_ selection: Binding<String?>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "books.vertical").foregroundStyle(Color.accentColor)
            if hub.capture.notebooks.isEmpty {
                Button("Загрузить блокноты Drafta") { Task { await hub.capture.prepareDrafta() } }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Блокнот", selection: selection) {
                    Text("Входящие").tag(String?.none)
                    ForEach(hub.capture.notebooks, id: \.self) { notebook in
                        Text(MCPResultParsing.entry(notebook)?.title ?? notebook).tag(Optional(MCPResultParsing.entry(notebook)?.id ?? notebook))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Drafta search.
struct CaptureSearchSectionView: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var capture = hub.capture
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Поиск по заметкам", text: $capture.searchQuery)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        Task { await hub.capture.searchDrafta() }
                    }
                Button("Искать") {
                    Task { await hub.capture.searchDrafta() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(Color.accentColor)
                Button("Обновить") {
                    Task { await hub.capture.refreshDrafta() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                if !hub.capture.notebooks.isEmpty {
                    Picker("Блокнот", selection: $capture.searchNotebook) {
                        Text("Все").tag(String?.none)
                        ForEach(hub.capture.notebooks, id: \.self) { notebook in
                            Text(MCPResultParsing.entry(notebook)?.title ?? notebook).tag(Optional(MCPResultParsing.entry(notebook)?.id ?? notebook))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                if !hub.capture.tags.isEmpty {
                    Picker("Тег", selection: $capture.searchTag) {
                        Text("Все теги").tag(String?.none)
                        ForEach(hub.capture.tags, id: \.self) { tag in
                            Text(tag).tag(String?.some(tag))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                Spacer(minLength: 0)
            }

            if !hub.capture.searchResults.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(hub.capture.searchResults) { note in
                            resultRow(note)
                        }
                    }
                }
                .frame(maxHeight: 150)
                .scrollIndicators(.never)
            } else if let message = hub.capture.statusMessage, hub.capture.searchQuery.isEmpty {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            if let preview = hub.capture.previewNote {
                previewBlock(preview)
            }
        }
    }

    private func resultRow(_ note: DraftaNote) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title).font(.callout).lineLimit(1)
                if let notebook = note.notebook, !notebook.isEmpty {
                    Text(notebook).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("Просмотр") {
                Task { await hub.capture.previewNote(note) }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button("Дописать сюда") {
                hub.capture.selectAsAppendTarget(note)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(Color.accentColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func previewBlock(_ note: DraftaNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(note.title, systemImage: "doc.text.magnifyingglass")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
            Text(hub.capture.previewText)
                .font(.caption)
                .foregroundStyle(Color.primary.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Unread mail.
struct CaptureMailSectionView: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(hub.capture.isMailOptedIn ? "Выключить почту" : "Включить непрочитанные") {
                    hub.capture.setMailOptIn(!hub.capture.isMailOptedIn)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task { await hub.capture.refreshMail() }
                } label: {
                    if hub.capture.isMailRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!hub.capture.isMailOptedIn)

                if let mailError = hub.capture.mailError {
                    Spacer(minLength: 0)
                    Text(mailError).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }

            if hub.capture.mailMessages.isEmpty && hub.capture.mailError == nil {
                Text(hub.capture.isMailOptedIn
                     ? "Непрочитанных писем нет"
                     : "Включите доступ, чтобы видеть непрочитанные письма")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(hub.capture.mailMessages) { message in
                        mailRow(message)
                    }
                }
            }
            .frame(maxHeight: 220)
            .scrollIndicators(.never)
        }
    }

    private func mailRow(_ message: MailMessage) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await hub.capture.openMailMessage(message) }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "envelope.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(message.subject.isEmpty ? "Без темы" : message.subject)
                            .font(.callout)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(message.sender)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !message.dateText.isEmpty {
                                Text(message.dateText)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Открыть письмо")
            .accessibilityLabel("Открыть письмо \(message.subject.isEmpty ? "Без темы" : message.subject)")

            Button("Открыть") {
                Task { await hub.capture.openMailMessage(message) }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Menu("В заметку") {
                Button("В Drafta") {
                    Task { await hub.capture.saveMailToNote(message, target: .drafta) }
                }
                Button("В Apple Notes") {
                    Task { await hub.capture.saveMailToNote(message, target: .appleNotes) }
                }
            }
            .menuStyle(.borderlessButton)
            .controlSize(.mini)
            .tint(Color.accentColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}
