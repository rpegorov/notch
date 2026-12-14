import SwiftUI

struct AgendaConnections: View {
    @Bindable var model: AgendaModel
    var embedded: Bool = false

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                DisclosureGroup("Календари, напоминания и оповещения") {
                    content.padding(.vertical, 8)
                }
            }
        }
        .onAppear { model.refreshConnections() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            source(.events, title: "Календарь", enabled: model.calendarEnabled, access: model.calendarAccess)
            Toggle("Уведомление и отсчёт до встречи", isOn: $model.meetingAlerts)
                .disabled(model.needsCalendarAccess)
            Divider()
            source(.reminders, title: "Напоминания", enabled: model.remindersEnabled, access: model.remindersAccess)
            Toggle("При наступлении срока", isOn: $model.reminderAlerts)
                .disabled(model.needsReminderAccess)
            Text("Календари и списки выбираются в колонке дня или разделе «Фокус». Отключение сохраняет выбор и не меняет разрешения macOS.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func source(_ kind: AgendaSourceKind, title: String, enabled: Bool, access: AgendaAccess) -> some View {
        Toggle(title, isOn: Binding(get: { enabled }, set: { value in
            if value { connect(kind) } else { model.disconnect(kind) }
        }))
        if enabled && !access.isGranted {
            HStack {
                Text("Нужен доступ macOS").font(.caption).foregroundStyle(.orange)
                if access == .notDetermined {
                    Button("Подключить") { connect(kind) }
                } else {
                    Button("Настройки macOS") { model.openPrivacySettings(kind) }
                }
            }
        }
    }

    private func connect(_ kind: AgendaSourceKind) {
        Task {
            switch kind {
            case .events: await model.connectCalendars()
            case .reminders: await model.connectReminders()
            }
        }
    }
}
