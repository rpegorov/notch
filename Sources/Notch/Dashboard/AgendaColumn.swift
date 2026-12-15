import SwiftUI

struct AgendaColumn: View {
    @Environment(Hub.self) private var hub
    let skin: Skin

    @State private var showQuickAdd = false
    private let calendar = Calendar.current

    var body: some View {
        let agenda = hub.agenda
        let dashboard = hub.dashboard
        let isToday = calendar.isDate(agenda.selectedDate, inSameDayAs: agenda.now)
        let current = isToday ? agenda.currentEvent() : nil
        let events = filteredEvents(agenda: agenda, current: current, isToday: isToday, showPast: dashboard.showPastEvents)

        VStack(alignment: .leading, spacing: 8) {
            header(agenda: agenda)

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if let current {
                        currentMeetingCard(current, agenda: agenda)
                    }

                    eventsSection(agenda: agenda, events: events, hasCurrent: current != nil)

                    if dashboard.showRemindersInAgenda {
                        Divider().overlay(skin.cardBorder)
                        remindersSection(agenda: agenda)
                    }
                }
                .padding(.vertical, 1)
            }
            .scrollIndicators(.never)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(agenda: AgendaModel) -> some View {
        HStack(spacing: 6) {
            Text(AgendaFormat.selectedDayHeader(agenda.selectedDate, now: agenda.now, calendar: calendar))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(skin.text)
                .lineLimit(1)

            if agenda.isLoading {
                ProgressView().controlSize(.mini)
            }

            Spacer(minLength: 4)

            Button {
                showQuickAdd.toggle()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(skin.accent)
                    .frame(width: 22, height: 22)
                    .background(skin.accent.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Добавить встречу или дело")
            .accessibilityLabel("Добавить встречу или дело")
            .popover(isPresented: $showQuickAdd, arrowEdge: .bottom) {
                AgendaQuickCreatePopover(agenda: agenda, selectedDate: agenda.selectedDate) {
                    showQuickAdd = false
                }
            }
        }
        .frame(height: 22)
    }

    private func currentMeetingCard(_ event: AgendaEvent, agenda: AgendaModel) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.mint)
                        .frame(width: 6, height: 6)
                    Text("Сейчас")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.mint)
                    Text(AgendaFormat.timeRange(event))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(skin.mutedText)
                }
                Text(event.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(skin.text)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if event.meetingURL != nil {
                Button("Войти") {
                    agenda.join(event)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.mint)
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.mint.opacity(0.4), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func eventsSection(agenda: AgendaModel, events: [AgendaEvent], hasCurrent: Bool) -> some View {
        if agenda.needsCalendarAccess {
            accessRow(
                title: "Календарь не подключён",
                enabled: agenda.calendarEnabled,
                access: agenda.calendarAccess,
                connect: { Task { await agenda.connectCalendars() } },
                openSettings: { agenda.openPrivacySettings(.events) }
            )
        } else if events.isEmpty && !hasCurrent {
            Text("Встреч нет")
                .font(.system(size: 11))
                .foregroundStyle(skin.mutedText)
                .padding(.vertical, 2)
        } else {
            ForEach(events) { event in
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(eventColor(event.color))
                        .frame(width: 3, height: 22)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(skin.text)
                            .lineLimit(1)
                        Text(AgendaFormat.timeRange(event))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(skin.mutedText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if event.meetingURL != nil {
                        Button("Войти") {
                            agenda.join(event)
                        }
                        .buttonStyle(.bordered)
                        .tint(skin.accent)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func remindersSection(agenda: AgendaModel) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "checklist")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(skin.accent)
                Text("Напоминания")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(skin.text)
                Spacer(minLength: 4)
                if !agenda.needsReminderAccess && !agenda.reminders.isEmpty {
                    Text("\(agenda.reminders.count)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(skin.mutedText)
                }
            }

            if agenda.needsReminderAccess {
                accessRow(
                    title: "Напоминания не подключены",
                    enabled: agenda.remindersEnabled,
                    access: agenda.remindersAccess,
                    connect: { Task { await agenda.connectReminders() } },
                    openSettings: { agenda.openPrivacySettings(.reminders) }
                )
            } else if agenda.reminders.isEmpty {
                Text("Открытых дел нет")
                    .font(.system(size: 11))
                    .foregroundStyle(skin.mutedText)
            } else {
                ForEach(agenda.reminders) { reminder in
                    HStack(spacing: 6) {
                        Button {
                            Task { await agenda.complete(reminder) }
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 12))
                                .foregroundStyle(skin.accent)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Выполнить")
                        .accessibilityLabel("Выполнить \(reminder.title)")

                        Button {
                            agenda.openReminder(reminder)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(reminder.title)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(skin.text)
                                    .lineLimit(1)
                                if let due = reminder.due {
                                    Text(AgendaFormat.reminderDue(due, calendar: calendar))
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(due < agenda.now ? Color.orange : skin.mutedText)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Открыть в Напоминаниях")
                        .accessibilityLabel("Открыть \(reminder.title) в Напоминаниях")

                        Menu {
                            ForEach(AgendaPostponement.allCases) { rule in
                                Button {
                                    Task { await agenda.postpone(reminder, by: rule) }
                                } label: {
                                    Label(rule.title, systemImage: rule.symbol)
                                }
                            }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 10.5))
                                .foregroundStyle(skin.mutedText)
                                .frame(width: 20, height: 18)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Отложить")
                    }
                }
            }
        }
    }

    private func accessRow(
        title: String,
        enabled: Bool,
        access: AgendaAccess,
        connect: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(skin.mutedText)
                .fixedSize(horizontal: false, vertical: true)
            if enabled && (access == .denied || access == .restricted || access == .writeOnly) {
                Button("Открыть настройки", action: openSettings)
                    .controlSize(.mini)
            } else {
                Button("Подключить", action: connect)
                    .buttonStyle(.borderedProminent)
                    .tint(skin.accent)
                    .controlSize(.mini)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(skin.subtleFill.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func filteredEvents(
        agenda: AgendaModel,
        current: AgendaEvent?,
        isToday: Bool,
        showPast: Bool
    ) -> [AgendaEvent] {
        agenda.events(on: agenda.selectedDate, calendar: calendar).filter { event in
            if let current, event.id == current.id { return false }
            if !showPast && isToday && !event.isAllDay && event.end <= agenda.now {
                return false
            }
            return true
        }
    }

    private func eventColor(_ color: AgendaColor?) -> Color {
        guard let color else { return skin.accent }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }
}

private struct AgendaQuickCreatePopover: View {
    let agenda: AgendaModel
    let selectedDate: Date
    let dismiss: () -> Void

    private enum Kind: String, CaseIterable, Identifiable {
        case event = "Событие"
        case reminder = "Дело"
        var id: String { rawValue }
    }

    @State private var kind: Kind = .event
    @State private var title = ""
    @State private var startDate: Date
    @State private var minutes = 30
    @State private var hasDue = false
    @State private var reminderDue: Date

    init(agenda: AgendaModel, selectedDate: Date, dismiss: @escaping () -> Void) {
        self.agenda = agenda
        self.selectedDate = selectedDate
        self.dismiss = dismiss

        let cal = Calendar.current
        let nowComponents = cal.dateComponents([.hour, .minute], from: Date())
        let defaultStart = cal.date(
            bySettingHour: nowComponents.hour ?? 10,
            minute: ((nowComponents.minute ?? 0) / 15 + 1) * 15 % 60,
            second: 0,
            of: selectedDate
        ) ?? selectedDate
        _startDate = State(initialValue: defaultStart)
        _reminderDue = State(initialValue: defaultStart)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Тип", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField(kind == .event ? "Название события" : "Название дела", text: $title)
                .textFieldStyle(.roundedBorder)

            if kind == .event {
                HStack(spacing: 8) {
                    DatePicker("Начало", selection: $startDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                    Picker("Длительность", selection: $minutes) {
                        Text("15 мин").tag(15)
                        Text("30 мин").tag(30)
                        Text("45 мин").tag(45)
                        Text("1 час").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 88)
                }
            } else {
                Toggle("Указать срок", isOn: $hasDue)
                    .toggleStyle(.checkbox)
                if hasDue {
                    DatePicker("Срок", selection: $reminderDue)
                        .labelsHidden()
                }
            }

            HStack {
                Button("Отмена", action: dismiss)
                    .controlSize(.small)
                Spacer()
                Button("Создать") {
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let selectedKind = kind
                    let eventStart = startDate
                    let eventDuration = minutes
                    let due = hasDue ? reminderDue : nil
                    dismiss()
                    Task {
                        if selectedKind == .event {
                            await agenda.createEvent(title: trimmed, start: eventStart, minutes: eventDuration)
                        } else {
                            await agenda.createReminder(title: trimmed, due: due)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(
                    title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || (kind == .event ? agenda.needsCalendarAccess : agenda.needsReminderAccess)
                )
            }
        }
        .padding(14)
        .frame(width: 270)
    }
}
