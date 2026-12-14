import SwiftUI

struct CalendarColumn: View {
    @Environment(Hub.self) private var hub
    let skin: Skin

    private let calendar = Calendar.current

    var body: some View {
        let agenda = hub.agenda
        @Bindable var dashboard = hub.dashboard

        VStack(alignment: .leading, spacing: 7) {
            header(agenda: agenda, mode: $dashboard.calendarMode)
            navigationRow(agenda: agenda, mode: dashboard.calendarMode)

            if dashboard.calendarMode == .week {
                weekStrip(agenda: agenda)
                busyTimeline(agenda: agenda)
            } else {
                monthGrid(agenda: agenda)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(
        agenda: AgendaModel,
        mode: Binding<CalendarDisplayMode>
    ) -> some View {
        HStack(spacing: 6) {
            Text(AgendaFormat.monthYearTitle(agenda.visibleMonth, calendar: calendar))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(skin.text)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                ForEach(CalendarDisplayMode.allCases) { option in
                    let selected = mode.wrappedValue == option
                    Button {
                        mode.wrappedValue = option
                    } label: {
                        Text(option.shortTitle)
                            .font(.system(size: 10, weight: selected ? .semibold : .medium))
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(
                                selected ? skin.accent.opacity(0.22) : .clear,
                                in: Capsule()
                            )
                            .foregroundStyle(selected ? skin.accent : skin.mutedText)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(skin.subtleFill, in: Capsule())
        }
        .frame(height: 22)
    }

    private func navigationRow(agenda: AgendaModel, mode: CalendarDisplayMode) -> some View {
        HStack(spacing: 6) {
            Button {
                if mode == .week {
                    agenda.shiftWeek(by: -1, calendar: calendar)
                } else {
                    agenda.shiftMonth(by: -1, calendar: calendar)
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .background(skin.subtleFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.text.opacity(0.85))
            .accessibilityLabel(mode == .week ? "Предыдущая неделя" : "Предыдущий месяц")

            Button {
                if mode == .week {
                    agenda.shiftWeek(by: 1, calendar: calendar)
                } else {
                    agenda.shiftMonth(by: 1, calendar: calendar)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .background(skin.subtleFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.text.opacity(0.85))
            .accessibilityLabel(mode == .week ? "Следующая неделя" : "Следующий месяц")

            Spacer(minLength: 4)

            if !calendar.isDate(agenda.selectedDate, inSameDayAs: agenda.now) {
                Button("Сегодня") {
                    agenda.jumpToToday(calendar: calendar)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(skin.accent)
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(skin.accent.opacity(0.14), in: Capsule())
            }
        }
        .frame(height: 18)
    }

    // MARK: - Week View

    private func weekStrip(agenda: AgendaModel) -> some View {
        let days = weekDays(containing: agenda.selectedDate)
        return HStack(spacing: 2) {
            ForEach(days, id: \.self) { day in
                let isSelected = calendar.isDate(day, inSameDayAs: agenda.selectedDate)
                let isToday = calendar.isDate(day, inSameDayAs: agenda.now)
                let dots = agenda.eventColors(on: day, calendar: calendar)

                Button {
                    agenda.selectDate(day, calendar: calendar)
                } label: {
                    VStack(spacing: 3) {
                        Text(AgendaFormat.weekdayShort(day, calendar: calendar))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(isToday ? skin.accent : skin.mutedText)

                        Text("\(calendar.component(.day, from: day))")
                            .font(.system(size: 11.5, weight: (isSelected || isToday) ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? skin.onAccent : (isToday ? skin.accent : skin.text))
                            .frame(width: 22, height: 22)
                            .background {
                                if isSelected {
                                    Circle().fill(skin.accent)
                                } else if isToday {
                                    Circle().strokeBorder(skin.accent, lineWidth: 1.2)
                                }
                            }

                        dotRow(colors: dots)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(
                        isSelected ? skin.subtleFill.opacity(0.8) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func busyTimeline(agenda: AgendaModel) -> some View {
        let dayStart = calendar.startOfDay(for: agenda.selectedDate)
        let windowStart = dayStart.addingTimeInterval(9 * 3600)
        let windowEnd = dayStart.addingTimeInterval(19 * 3600)
        let totalSpan = windowEnd.timeIntervalSince(windowStart)
        let timedEvents = agenda.events(on: agenda.selectedDate, calendar: calendar).filter { !$0.isAllDay }
        let isToday = calendar.isDate(agenda.selectedDate, inSameDayAs: agenda.now)
        let nowFraction = agenda.now.timeIntervalSince(windowStart) / totalSpan

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Занятость дня")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(skin.mutedText)
                Spacer()
                Text(timedEvents.isEmpty ? "свободно" : "\(timedEvents.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(timedEvents.isEmpty ? skin.mutedText : skin.accent)
            }

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(skin.subtleFill)

                    ForEach([3, 6, 9], id: \.self) { hourOffset in
                        let tickX = width * (Double(hourOffset) / 10.0)
                        Rectangle()
                            .fill(skin.text.opacity(0.08))
                            .frame(width: 1)
                            .offset(x: tickX)
                    }

                    ForEach(timedEvents) { event in
                        let clampedStart = max(windowStart, event.start)
                        let clampedEnd = min(windowEnd, event.end)
                        if clampedEnd > clampedStart {
                            let startFraction = clampedStart.timeIntervalSince(windowStart) / totalSpan
                            let durationFraction = clampedEnd.timeIntervalSince(clampedStart) / totalSpan
                            let segmentX = width * startFraction
                            let segmentW = max(4, width * durationFraction)
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(eventColor(event.color).opacity(0.85))
                                .frame(width: segmentW, height: 18)
                                .offset(x: segmentX)
                        }
                    }

                    if isToday && (0...1).contains(nowFraction) {
                        let markerX = min(max(1, width * nowFraction), width - 2)
                        ZStack(alignment: .top) {
                            Rectangle()
                                .fill(Color.orange)
                                .frame(width: 2)
                        }
                        .offset(x: markerX)
                    }
                }
            }
            .frame(height: 26)

            HStack {
                Text("09:00")
                Spacer()
                if isToday && (0...1).contains(nowFraction) {
                    Text("сейчас")
                        .foregroundStyle(.orange)
                } else {
                    Text("14:00")
                }
                Spacer()
                Text("19:00")
            }
            .font(.system(size: 9).monospacedDigit())
            .foregroundStyle(skin.mutedText)
        }
        .padding(.top, 2)
    }

    // MARK: - Month View

    private func monthGrid(agenda: AgendaModel) -> some View {
        let days = monthGridDays(for: agenda.visibleMonth)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

        return VStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(AgendaFormat.weekdayShorts, id: \.self) { title in
                    Text(title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(skin.mutedText)
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(days, id: \.self) { day in
                    let inMonth = calendar.isDate(day, equalTo: agenda.visibleMonth, toGranularity: .month)
                    let isSelected = calendar.isDate(day, inSameDayAs: agenda.selectedDate)
                    let isToday = calendar.isDate(day, inSameDayAs: agenda.now)
                    let dots = agenda.eventColors(on: day, calendar: calendar)

                    Button {
                        agenda.selectDate(day, calendar: calendar)
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(calendar.component(.day, from: day))")
                                .font(.system(size: 10.5, weight: (isSelected || isToday) ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(
                                    isSelected
                                        ? skin.onAccent
                                        : (isToday ? skin.accent : skin.text.opacity(inMonth ? 0.92 : 0.34))
                                )
                                .frame(width: 19, height: 18)
                                .background {
                                    if isSelected {
                                        Circle().fill(skin.accent)
                                    } else if isToday {
                                        Circle().strokeBorder(skin.accent, lineWidth: 1.1)
                                    }
                                }

                            dotRow(colors: dots, size: 2.5)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 23)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func dotRow(colors: [AgendaColor], size: CGFloat = 3.5) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { item in
                Circle()
                    .fill(eventColor(item.element))
                    .frame(width: size, height: size)
            }
        }
        .frame(height: max(3, size))
    }

    private func eventColor(_ color: AgendaColor?) -> Color {
        guard let color else { return skin.accent }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }

    // MARK: - Date Grid Helpers (Monday-first)

    private func weekDays(containing date: Date) -> [Date] {
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: dayStart)
        let offsetFromMonday = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -offsetFromMonday, to: dayStart) else {
            return [dayStart]
        }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private func monthGridDays(for monthDate: Date) -> [Date] {
        let components = calendar.dateComponents([.year, .month], from: monthDate)
        guard let firstOfMonth = calendar.date(from: components),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth),
              let lastOfMonth = calendar.date(byAdding: .day, value: dayRange.count - 1, to: firstOfMonth) else {
            return []
        }

        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingOffset = (firstWeekday + 5) % 7
        let lastWeekday = calendar.component(.weekday, from: lastOfMonth)
        let trailingOffset = (7 - ((lastWeekday + 5) % 7) - 1)

        guard let gridStart = calendar.date(byAdding: .day, value: -leadingOffset, to: firstOfMonth),
              let gridEnd = calendar.date(byAdding: .day, value: trailingOffset, to: lastOfMonth) else {
            return []
        }

        var result: [Date] = []
        var cursor = gridStart
        while cursor <= gridEnd {
            result.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}
