import SwiftUI

/// Day tab: real calendars, reminders and focus timers.
struct DayView: View {
    @Environment(Hub.self) private var hub
    @State private var tab = DayTab.plan

    private enum DayTab: String, CaseIterable, Identifiable {
        case plan = "План"
        case focus = "Фокус"
        var id: String { rawValue }
    }

    var body: some View {
        let model = hub.agenda
        VStack(alignment: .leading, spacing: 12) {
            Picker("Раздел", selection: $tab) {
                ForEach(DayTab.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .tint(Color.accentColor)

            switch tab {
            case .plan:
                DayPlanSection(model: model)
            case .focus:
                DayFocusSection(model: model)
            }
        }
        .onAppear { model.refreshConnections() }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.primary)
    }
}

// MARK: - Plan

private struct DayPlanSection: View {
    let model: AgendaModel

    @State private var showEventForm = false
    @State private var eventTitle = ""
    @State private var eventStart = Date()
    @State private var eventMinutes = 30
    @State private var eventCalendarID: String?

    @State private var showReminderForm = false
    @State private var reminderTitle = ""
    @State private var reminderHasDue = false
    @State private var reminderDue = Date()
    @State private var reminderListID: String?

    private var visibleCalendars: [AgendaCalendar] {
        model.calendars.filter { model.selectedCalendarIDs.contains($0.id) }
    }

    private var visibleLists: [AgendaCalendar] {
        model.reminderLists.filter { model.selectedReminderListIDs.contains($0.id) }
    }

    private var groups: [(day: Date, events: [AgendaEvent])] {
        let calendar = Calendar.current
        var result: [(day: Date, events: [AgendaEvent])] = []
        for event in model.events {
            let day = calendar.startOfDay(for: event.start)
            if let index = result.firstIndex(where: { $0.day == day }) {
                result[index].events.append(event)
            } else {
                result.append((day, [event]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            calendarHeader
            eventList
            if showEventForm {
                eventForm
            }

            Divider().overlay(Color.primary.opacity(0.12))

            reminderHeader
            reminderList
            if showReminderForm {
                reminderForm
            }

            if let status = model.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var calendarHeader: some View {
        HStack(spacing: 8) {
            if model.needsCalendarAccess {
                Image(systemName: "calendar.badge.plus")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
                Text("Календарь не подключён")
                    .font(.callout)
                Spacer(minLength: 6)
                if model.calendarEnabled && (model.calendarAccess == .denied
                    || model.calendarAccess == .restricted
                    || model.calendarAccess == .writeOnly) {
                    Button("Настройки") { model.openPrivacySettings(.events) }
                        .controlSize(.mini)
                } else {
                    Button("Подключить") {
                        Task { await model.connectCalendars() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.mini)
                }
            } else {
                Menu {
                    calendarToggles
                } label: {
                    Label("Календари", systemImage: "calendar")
                        .font(.caption)
                }
                .fixedSize()

                if model.isLoading {
                    ProgressView().controlSize(.mini)
                }

                Spacer(minLength: 6)

                Button {
                    if !showEventForm {
                        eventCalendarID = model.preferredCalendarID
                        eventStart = Date()
                    }
                    showEventForm.toggle()
                } label: {
                    Label("Событие", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    @ViewBuilder private var calendarToggles: some View {
        if model.calendars.isEmpty {
            Text("Нет календарей")
        } else {
            ForEach(model.calendars) { calendar in
                Toggle(isOn: Binding(
                    get: { model.selectedCalendarIDs.contains(calendar.id) },
                    set: { _ in model.toggleCalendar(calendar.id) }
                )) {
                    Text(calendar.title)
                }
            }
        }
    }

    @ViewBuilder private var eventList: some View {
        if groups.isEmpty {
            if !model.needsCalendarAccess {
                Text("На сегодня и завтра событий нет")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(groups, id: \.day) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(AgendaFormat.dayLabel(group.day))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(group.events) { event in
                        DayEventRow(event: event) { model.join(event) }
                    }
                }
            }
        }
    }

    private var eventForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Название события", text: $eventTitle)
                .textFieldStyle(.plain)
                .font(.callout)

            HStack(spacing: 8) {
                DatePicker("Начало", selection: $eventStart, displayedComponents: .hourAndMinute)
                    .labelsHidden()

                Picker("Длительность", selection: $eventMinutes) {
                    Text("15 мин").tag(15)
                    Text("30 мин").tag(30)
                    Text("45 мин").tag(45)
                    Text("1 час").tag(60)
                }
                .labelsHidden()
                .frame(width: 92)

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                if visibleCalendars.count > 1 {
                    Picker("Календарь", selection: $eventCalendarID) {
                        ForEach(visibleCalendars) { calendar in
                            Text(calendar.title).tag(Optional(calendar.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 170)
                }

                Spacer(minLength: 4)

                Button("Создать") {
                    let title = eventTitle
                    let start = eventStart
                    let minutes = eventMinutes
                    let calendarID = eventCalendarID
                    showEventForm = false
                    eventTitle = ""
                    Task {
                        await model.createEvent(
                            title: title,
                            start: start,
                            minutes: minutes,
                            calendarID: calendarID
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.mini)
                .disabled(
                    eventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || visibleCalendars.isEmpty
                )

                Button("Отмена") {
                    showEventForm = false
                    eventTitle = ""
                }
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var reminderHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.callout)
                .foregroundStyle(Color.accentColor)
            Text("Напоминания")
                .font(.callout.weight(.medium))
            Spacer(minLength: 6)

            if model.needsReminderAccess {
                if model.remindersEnabled && (model.remindersAccess == .denied
                    || model.remindersAccess == .restricted
                    || model.remindersAccess == .writeOnly) {
                    Button("Настройки") { model.openPrivacySettings(.reminders) }
                        .controlSize(.mini)
                } else {
                    Button("Подключить") {
                        Task { await model.connectReminders() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.mini)
                }
            } else {
                Menu {
                    listToggles
                } label: {
                    Label("Списки", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.caption)
                }
                .fixedSize()

                Button {
                    if !showReminderForm {
                        reminderListID = model.preferredReminderListID
                        reminderDue = Date()
                    }
                    showReminderForm.toggle()
                } label: {
                    Label("Напоминание", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    @ViewBuilder private var listToggles: some View {
        if model.reminderLists.isEmpty {
            Text("Нет списков")
        } else {
            ForEach(model.reminderLists) { list in
                Toggle(isOn: Binding(
                    get: { model.selectedReminderListIDs.contains(list.id) },
                    set: { _ in model.toggleReminderList(list.id) }
                )) {
                    Text(list.title)
                }
            }
        }
    }

    @ViewBuilder private var reminderList: some View {
        if model.needsReminderAccess {
            EmptyView()
        } else if model.reminders.isEmpty {
            Text("Открытых напоминаний нет")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(model.reminders) { reminder in
                DayReminderRow(reminder: reminder) {
                    Task { await model.complete(reminder) }
                } postpone: { rule in
                    Task { await model.postpone(reminder, by: rule) }
                } open: {
                    model.openReminder(reminder)
                }
            }
        }
    }

    private var reminderForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Название напоминания", text: $reminderTitle)
                .textFieldStyle(.plain)
                .font(.callout)

            HStack(spacing: 8) {
                Toggle("Срок", isOn: $reminderHasDue)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                if reminderHasDue {
                    DatePicker("Срок", selection: $reminderDue)
                        .labelsHidden()
                        .fixedSize()
                }

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                if visibleLists.count > 1 {
                    Picker("Список", selection: $reminderListID) {
                        ForEach(visibleLists) { list in
                            Text(list.title).tag(Optional(list.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 170)
                }

                Spacer(minLength: 4)

                Button("Создать") {
                    let title = reminderTitle
                    let due = reminderHasDue ? reminderDue : nil
                    let listID = reminderListID
                    showReminderForm = false
                    reminderTitle = ""
                    reminderHasDue = false
                    Task { await model.createReminder(title: title, due: due, listID: listID) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.mini)
                .disabled(
                    reminderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || visibleLists.isEmpty
                )

                Button("Отмена") {
                    showReminderForm = false
                    reminderTitle = ""
                    reminderHasDue = false
                }
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Event and reminder rows

private struct DayEventRow: View {
    let event: AgendaEvent
    let join: () -> Void

    private var accent: Color {
        guard let color = event.color else { return Color.accentColor }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(accent)
                .frame(width: 3, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.callout)
                    .lineLimit(1)
                Text("\(AgendaFormat.timeRange(event)) · \(event.calendarTitle)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if event.meetingURL != nil {
                Button("Войти", action: join)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.mini)
                    .help("Открыть ссылку встречи")
                    .accessibilityLabel("Войти во встречу \(event.title)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DayReminderRow: View {
    let reminder: AgendaReminder
    let complete: () -> Void
    let postpone: (AgendaPostponement) -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: complete) {
                Image(systemName: "circle")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Выполнить")
            .accessibilityLabel("Выполнить напоминание \(reminder.title)")

            Button(action: open) {
                HStack(spacing: 8) {
                    Text(reminder.title)
                        .font(.callout)
                        .lineLimit(1)

                    if (1...4).contains(reminder.priority) {
                        Image(systemName: "exclamationmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.orange)
                            .help("Высокий приоритет")
                    }

                    Spacer(minLength: 4)

                    if let due = reminder.due {
                        Text(AgendaFormat.reminderDue(due))
                            .font(.caption2)
                            .foregroundStyle(reminder.due.map { $0 < Date() } == true ? .orange : .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Открыть в Напоминаниях")
            .accessibilityLabel("Открыть напоминание \(reminder.title) в Напоминаниях")

            Menu {
                ForEach(AgendaPostponement.allCases) { rule in
                    Button {
                        postpone(rule)
                    } label: {
                        Label(rule.title, systemImage: rule.symbol)
                    }
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Отложить")
            .accessibilityLabel("Отложить напоминание")
        }
    }
}

// MARK: - Focus

private struct DayFocusSection: View {
    let model: AgendaModel

    @State private var showPomodoroSettings = false
    @State private var showCustomTimer = false
    @State private var customLabel = ""
    @State private var customMinutes = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            pomodoro
            Divider().overlay(Color.primary.opacity(0.12))
            timers
            Divider().overlay(Color.primary.opacity(0.12))
            stopwatch
            Divider().overlay(Color.primary.opacity(0.12))
            history
        }
    }

    // MARK: Pomodoro

    private var pomodoro: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: model.pomodoro.phase.symbol)
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
                Text(model.pomodoro.phase.title)
                    .font(.callout.weight(.semibold))

                if model.pomodoro.completedFocus > 0 {
                    Text("· \(model.pomodoro.completedFocus) за сеанс")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Text(AgendaFormat.countdown(model.pomodoroRemaining))
                    .font(.system(.title3, design: .rounded).monospacedDigit())
                    .fontWeight(.semibold)
                    .foregroundStyle(model.pomodoro.isRunning ? Color.accentColor : Color.primary)
            }

            ProgressView(value: pomodoroProgress)
                .tint(Color.accentColor)
                .controlSize(.small)

            HStack(spacing: 10) {
                Button {
                    if model.pomodoro.isRunning {
                        model.pausePomodoro()
                    } else {
                        model.startPomodoro()
                    }
                } label: {
                    Image(systemName: model.pomodoro.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28, height: 28)
                        .background(Color.accentColor.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .help(model.pomodoro.isRunning ? "Пауза" : "Запустить фокус")
                .accessibilityLabel(model.pomodoro.isRunning ? "Пауза" : "Запустить фокус")

                Button {
                    model.skipPomodoroPhase()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.8))
                .help("Пропустить фазу")
                .accessibilityLabel("Пропустить фазу")

                Button {
                    model.resetPomodoro()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.8))
                .help("Сбросить помодоро")
                .accessibilityLabel("Сбросить помодоро")

                Spacer(minLength: 0)

                Button {
                    showPomodoroSettings.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.8))
                .help("Длительности")
                .accessibilityLabel("Настроить длительности")
                .popover(isPresented: $showPomodoroSettings, arrowEdge: .bottom) {
                    pomodoroSettings
                }
            }
        }
    }

    private var pomodoroProgress: Double {
        let total = model.pomodoroConfig.duration(for: model.pomodoro.phase)
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - model.pomodoroRemaining / total))
    }

    private var pomodoroSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Длительности")
                .font(.headline)

            Stepper(value: focusBinding, in: 5...90, step: 5) {
                Text("Фокус: \(focusMinutes) мин")
            }
            Stepper(value: shortBreakBinding, in: 1...30, step: 1) {
                Text("Перерыв: \(shortBreakMinutes) мин")
            }
            Stepper(value: longBreakBinding, in: 5...60, step: 5) {
                Text("Длинный: \(longBreakMinutes) мин")
            }
            Stepper(value: cyclesBinding, in: 2...8) {
                Text("Длинный перерыв после \(model.pomodoroConfig.cyclesBeforeLongBreak) фокусов")
            }

            Button("Готово") { showPomodoroSettings = false }
                .controlSize(.small)
        }
        .padding(14)
        .frame(width: 240)
    }

    private var focusMinutes: Int { Int(model.pomodoroConfig.focus / 60) }
    private var shortBreakMinutes: Int { Int(model.pomodoroConfig.shortBreak / 60) }
    private var longBreakMinutes: Int { Int(model.pomodoroConfig.longBreak / 60) }

    private var focusBinding: Binding<Int> {
        Binding(get: { focusMinutes }, set: { updateDurations(focus: $0) })
    }

    private var shortBreakBinding: Binding<Int> {
        Binding(get: { shortBreakMinutes }, set: { updateDurations(short: $0) })
    }

    private var longBreakBinding: Binding<Int> {
        Binding(get: { longBreakMinutes }, set: { updateDurations(long: $0) })
    }

    private var cyclesBinding: Binding<Int> {
        Binding(
            get: { model.pomodoroConfig.cyclesBeforeLongBreak },
            set: { updateDurations(cycles: $0) }
        )
    }

    private func updateDurations(focus: Int? = nil, short: Int? = nil, long: Int? = nil, cycles: Int? = nil) {
        model.updatePomodoroDurations(
            focusMinutes: focus ?? focusMinutes,
            shortBreakMinutes: short ?? shortBreakMinutes,
            longBreakMinutes: long ?? longBreakMinutes,
            cycles: cycles
        )
    }

    // MARK: Timers

    private var timers: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "hourglass")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
                Text("Таймеры")
                    .font(.callout.weight(.medium))
                Spacer(minLength: 6)
                Button {
                    showCustomTimer.toggle()
                } label: {
                    Label("Свой", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 6) {
                ForEach([5, 10, 15, 30], id: \.self) { minutes in
                    Button("+\(minutes)") {
                        model.addTimer(label: "\(minutes) мин", minutes: minutes)
                    }
                    .buttonStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .help("Запустить таймер на \(minutes) минут")
                }
                Spacer(minLength: 0)
            }

            if showCustomTimer {
                HStack(spacing: 6) {
                    TextField("Название", text: $customLabel)
                        .textFieldStyle(.plain)
                        .font(.caption)

                    Picker("Длительность", selection: $customMinutes) {
                        ForEach([1, 3, 5, 10, 20, 45, 60, 90], id: \.self) { value in
                            Text("\(value) мин").tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 82)

                    Button("Запустить") {
                        model.addTimer(label: customLabel, minutes: customMinutes)
                        customLabel = ""
                        showCustomTimer = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.mini)
                }
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            if model.timers.isEmpty {
                Text("Активных таймеров нет")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.timers) { timer in
                    DayTimerRow(
                        timer: timer,
                        remaining: model.remainingTime(of: timer),
                        toggle: {
                            if timer.isRunning {
                                model.pauseTimer(timer.id)
                            } else {
                                model.resumeTimer(timer.id)
                            }
                        },
                        cancel: { model.cancelTimer(timer.id) }
                    )
                }
            }
        }
    }

    // MARK: Stopwatch

    private var stopwatch: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "stopwatch")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)

                Text(AgendaFormat.time(model.stopwatchElapsed))
                    .font(.system(.body, design: .rounded).monospacedDigit())
                    .fontWeight(.semibold)

                Spacer(minLength: 6)

                Button {
                    if model.stopwatch.isRunning {
                        model.pauseStopwatch()
                    } else {
                        model.startStopwatch()
                    }
                } label: {
                    Image(systemName: model.stopwatch.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.accentColor.opacity(0.16), in: Circle())
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help(model.stopwatch.isRunning ? "Пауза" : "Запустить секундомер")
                .accessibilityLabel(model.stopwatch.isRunning ? "Пауза секундомера" : "Запустить секундомер")

                Button("Круг") { model.lapStopwatch() }
                    .controlSize(.mini)
                    .disabled(!model.stopwatch.isRunning)

                Button("Сброс") { model.resetStopwatch() }
                    .controlSize(.mini)
                    .disabled(model.stopwatchElapsed < 1)
            }

            if !model.stopwatch.laps.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(lapSplits.enumerated().suffix(4)), id: \.offset) { pair in
                        Text("\(pair.offset + 1): \(AgendaFormat.time(pair.element))")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var lapSplits: [Double] {
        var previous = 0.0
        return model.stopwatch.laps.map { lap in
            let split = max(0, lap - previous)
            previous = lap
            return split
        }
    }

    // MARK: History

    private var history: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
                Text("История")
                    .font(.callout.weight(.medium))
                Spacer(minLength: 6)
                if !model.history.isEmpty {
                    Button("Очистить") { model.clearHistory() }
                        .controlSize(.mini)
                }
            }

            if model.history.isEmpty {
                Text("Завершённые сессии появятся здесь")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(model.history.prefix(5))) { entry in
                    HStack(spacing: 6) {
                        Image(systemName: entry.kind.symbol)
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 14)
                        Text(entry.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(AgendaFormat.time(entry.seconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(AgendaFormat.historyStamp(entry.finishedAt))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

private struct DayTimerRow: View {
    let timer: AgendaTimer
    let remaining: Double
    let toggle: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: timer.isRunning ? "timer" : "pause.circle")
                .font(.caption)
                .foregroundStyle(timer.isRunning ? Color.accentColor : .secondary)

            Text(timer.label)
                .font(.callout)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(AgendaFormat.countdown(remaining))
                .font(.callout.monospacedDigit())
                .foregroundStyle(remaining < 60 ? .orange : Color.primary)

            Button(action: toggle) {
                Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                    .font(.caption)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(timer.isRunning ? "Пауза" : "Продолжить")
            .accessibilityLabel(timer.isRunning ? "Пауза таймера" : "Продолжить таймер")

            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary.opacity(0.7))
            .help("Отменить таймер")
            .accessibilityLabel("Отменить таймер \(timer.label)")
        }
    }
}
