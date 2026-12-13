import Foundation

// MARK: - Persisted snapshot

/// Everything the agenda must survive an app restart with.
/// Decoding is tolerant: a missing key falls back to a sane default instead of
/// dropping the whole file (a lost timer would lose user data).
struct AgendaStoredState: Codable, Equatable, Sendable {
    var config: AgendaPomodoroConfig
    var pomodoro: AgendaPomodoroState
    var timers: [AgendaTimer]
    var stopwatch: AgendaStopwatchState
    var history: [AgendaHistoryEntry]

    init(
        config: AgendaPomodoroConfig = AgendaPomodoroConfig(),
        pomodoro: AgendaPomodoroState = AgendaPomodoroState(),
        timers: [AgendaTimer] = [],
        stopwatch: AgendaStopwatchState = AgendaStopwatchState(),
        history: [AgendaHistoryEntry] = []
    ) {
        self.config = config
        self.pomodoro = pomodoro
        self.timers = timers
        self.stopwatch = stopwatch
        self.history = history
    }

    static let empty = AgendaStoredState()

    private enum CodingKeys: String, CodingKey {
        case config
        case pomodoro
        case timers
        case stopwatch
        case history
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        config = (try? container.decodeIfPresent(AgendaPomodoroConfig.self, forKey: .config)) ?? AgendaPomodoroConfig()
        pomodoro = (try? container.decodeIfPresent(AgendaPomodoroState.self, forKey: .pomodoro)) ?? AgendaPomodoroState()
        timers = (try? container.decodeIfPresent([AgendaTimer].self, forKey: .timers)) ?? []
        stopwatch = (try? container.decodeIfPresent(AgendaStopwatchState.self, forKey: .stopwatch)) ?? AgendaStopwatchState()
        history = (try? container.decodeIfPresent([AgendaHistoryEntry].self, forKey: .history)) ?? []
    }
}

// MARK: - Storage

/// Atomic JSON storage for the agenda timers and history.
struct AgendaStorage: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// `~/Library/Application Support/Notch/Agenda`.
    static var standardDirectory: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("Notch", isDirectory: true)
            .appendingPathComponent("Agenda", isDirectory: true)
    }

    var stateURL: URL { directory.appendingPathComponent("state.json") }

    /// Loads the stored snapshot, or an empty one when nothing was written yet.
    func load() -> AgendaStoredState {
        guard let data = try? Data(contentsOf: stateURL) else { return .empty }
        guard let state = try? JSONDecoder().decode(AgendaStoredState.self, from: data) else { return .empty }
        return state
    }

    /// Writes atomically so a crash cannot leave a half-written state file.
    func save(_ state: AgendaStoredState) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            try data.write(to: stateURL, options: [.atomic])
        } catch {
            // Timers keep running in memory; the next change retries the write.
        }
    }
}
