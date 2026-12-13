import Foundation

// MARK: - Pomodoro

enum AgendaPomodoroPhase: String, Codable, Equatable, Sendable {
    case focus
    case shortBreak
    case longBreak

    var title: String {
        switch self {
        case .focus: "Фокус"
        case .shortBreak: "Перерыв"
        case .longBreak: "Длинный перерыв"
        }
    }

    var isBreak: Bool { self != .focus }

    var symbol: String {
        switch self {
        case .focus: "timer"
        case .shortBreak: "cup.and.saucer"
        case .longBreak: "moon.zzz"
        }
    }
}

struct AgendaPomodoroConfig: Codable, Equatable, Sendable {
    var focus: Double
    var shortBreak: Double
    var longBreak: Double
    var cyclesBeforeLongBreak: Int

    init(
        focus: Double = 25 * 60,
        shortBreak: Double = 5 * 60,
        longBreak: Double = 15 * 60,
        cyclesBeforeLongBreak: Int = 4
    ) {
        self.focus = max(60, focus)
        self.shortBreak = max(60, shortBreak)
        self.longBreak = max(60, longBreak)
        self.cyclesBeforeLongBreak = max(1, cyclesBeforeLongBreak)
    }

    func duration(for phase: AgendaPomodoroPhase) -> Double {
        switch phase {
        case .focus: focus
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }
}

/// Absolute-time pomodoro state so a restart can resume the same deadline.
struct AgendaPomodoroState: Codable, Equatable, Sendable {
    var phase: AgendaPomodoroPhase
    var isRunning: Bool
    var endDate: Date?
    var remaining: Double
    var completedFocus: Int
    var focusInCycle: Int

    init(
        phase: AgendaPomodoroPhase = .focus,
        isRunning: Bool = false,
        endDate: Date? = nil,
        remaining: Double = 25 * 60,
        completedFocus: Int = 0,
        focusInCycle: Int = 0
    ) {
        self.phase = phase
        self.isRunning = isRunning
        self.endDate = endDate
        self.remaining = remaining
        self.completedFocus = completedFocus
        self.focusInCycle = focusInCycle
    }

    func remainingTime(at now: Date) -> Double {
        guard isRunning, let endDate else { return max(0, remaining) }
        return max(0, endDate.timeIntervalSince(now))
    }

    mutating func start(now: Date, config: AgendaPomodoroConfig) {
        guard !isRunning else { return }
        if remaining <= 0 {
            remaining = config.duration(for: phase)
        }
        endDate = now.addingTimeInterval(remaining)
        isRunning = true
    }

    mutating func pause(now: Date) {
        guard isRunning else { return }
        remaining = remainingTime(at: now)
        endDate = nil
        isRunning = false
    }

    /// Completes the current phase and starts the next one immediately.
    @discardableResult
    mutating func completePhase(now: Date, config: AgendaPomodoroConfig) -> AgendaPomodoroPhase {
        let finished = phase
        if finished == .focus {
            completedFocus += 1
            focusInCycle += 1
            if focusInCycle >= config.cyclesBeforeLongBreak {
                phase = .longBreak
                focusInCycle = 0
            } else {
                phase = .shortBreak
            }
        } else {
            phase = .focus
        }
        remaining = config.duration(for: phase)
        endDate = now.addingTimeInterval(remaining)
        isRunning = true
        return finished
    }

    /// Moves on without counting the phase as completed.
    @discardableResult
    mutating func skipPhase(now: Date, config: AgendaPomodoroConfig) -> AgendaPomodoroPhase {
        let finished = phase
        let wasRunning = isRunning
        phase = finished == .focus ? .shortBreak : .focus
        remaining = config.duration(for: phase)
        endDate = wasRunning ? now.addingTimeInterval(remaining) : nil
        isRunning = wasRunning
        return finished
    }

    mutating func reset(config: AgendaPomodoroConfig) {
        phase = .focus
        isRunning = false
        endDate = nil
        remaining = config.duration(for: .focus)
        focusInCycle = 0
    }

    /// Returns true when the phase expired while the app was closed.
    mutating func recover(now: Date, config: AgendaPomodoroConfig) -> AgendaPomodoroPhase? {
        guard isRunning, let endDate else { return nil }
        guard endDate <= now else {
            remaining = endDate.timeIntervalSince(now)
            return nil
        }
        return completePhase(now: now, config: config)
    }
}

// MARK: - Countdown timers

struct AgendaTimer: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var label: String
    var duration: Double
    var remaining: Double
    var endDate: Date?
    var isRunning: Bool
    var createdAt: Date

    init(id: UUID = UUID(), label: String, duration: Double, now: Date) {
        self.id = id
        self.label = label
        self.duration = max(1, duration)
        self.remaining = max(1, duration)
        self.endDate = now.addingTimeInterval(max(1, duration))
        self.isRunning = true
        self.createdAt = now
    }

    func remainingTime(at now: Date) -> Double {
        guard isRunning, let endDate else { return max(0, remaining) }
        return max(0, endDate.timeIntervalSince(now))
    }

    mutating func pause(now: Date) {
        guard isRunning else { return }
        remaining = remainingTime(at: now)
        endDate = nil
        isRunning = false
    }

    mutating func resume(now: Date) {
        guard !isRunning else { return }
        if remaining <= 0 {
            remaining = duration
        }
        endDate = now.addingTimeInterval(remaining)
        isRunning = true
    }
}

// MARK: - Stopwatch

struct AgendaStopwatchState: Codable, Equatable, Sendable {
    var accumulated: Double
    var startedAt: Date?
    var laps: [Double]

    init(accumulated: Double = 0, startedAt: Date? = nil, laps: [Double] = []) {
        self.accumulated = accumulated
        self.startedAt = startedAt
        self.laps = laps
    }

    var isRunning: Bool { startedAt != nil }

    func elapsed(at now: Date) -> Double {
        guard let startedAt else { return max(0, accumulated) }
        return max(0, accumulated + now.timeIntervalSince(startedAt))
    }

    mutating func start(now: Date) {
        guard startedAt == nil else { return }
        startedAt = now
    }

    mutating func pause(now: Date) {
        guard let startedAt else { return }
        accumulated = max(0, accumulated + now.timeIntervalSince(startedAt))
        self.startedAt = nil
    }

    mutating func lap(at now: Date) {
        laps.append(elapsed(at: now))
        if laps.count > 50 {
            laps.removeFirst(laps.count - 50)
        }
    }

    mutating func reset() {
        accumulated = 0
        startedAt = nil
        laps = []
    }
}

// MARK: - History

struct AgendaHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Equatable, Sendable {
        case pomodoro
        case timer
        case stopwatch

        var title: String {
            switch self {
            case .pomodoro: "Помодоро"
            case .timer: "Таймер"
            case .stopwatch: "Секундомер"
            }
        }

        var symbol: String {
            switch self {
            case .pomodoro: "timer"
            case .timer: "hourglass"
            case .stopwatch: "stopwatch"
            }
        }
    }

    var id: UUID
    var kind: Kind
    var title: String
    var seconds: Double
    var finishedAt: Date

    init(id: UUID = UUID(), kind: Kind, title: String, seconds: Double, finishedAt: Date) {
        self.id = id
        self.kind = kind
        self.title = title
        self.seconds = seconds
        self.finishedAt = finishedAt
    }
}

// MARK: - Reminder postponement

enum AgendaPostponement: String, CaseIterable, Identifiable, Sendable {
    case minutes15
    case hour1
    case tomorrowMorning

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minutes15: "Через 15 минут"
        case .hour1: "Через час"
        case .tomorrowMorning: "Завтра утром"
        }
    }

    var shortTitle: String {
        switch self {
        case .minutes15: "+15 мин"
        case .hour1: "+1 ч"
        case .tomorrowMorning: "Завтра"
        }
    }

    var symbol: String {
        switch self {
        case .minutes15, .hour1: "clock.arrow.circlepath"
        case .tomorrowMorning: "sunrise"
        }
    }

    /// Postponement is computed from absolute dates so tests can pin a calendar.
    nonisolated func date(from base: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .minutes15:
            return base.addingTimeInterval(15 * 60)
        case .hour1:
            return base.addingTimeInterval(60 * 60)
        case .tomorrowMorning:
            let startOfDay = calendar.startOfDay(for: base)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay)
                ?? startOfDay.addingTimeInterval(24 * 60 * 60)
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
                ?? tomorrow.addingTimeInterval(9 * 60 * 60)
        }
    }
}
