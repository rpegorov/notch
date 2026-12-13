import Foundation
import SQLite3
import Observation

/// Only source preferences are persisted. Inbox text is deliberately kept in memory.
enum Channel: Int32, Identifiable, CaseIterable {
    case media = 1, controls, files, agents, day, notes, banners, disks
    var id: Int32 { rawValue }
    var label: String {
        switch self {
        case .media: "Воспроизведение"
        case .controls: "Звук и яркость"
        case .files: "Полка"
        case .agents: "Агенты"
        case .day: "Календарь и таймеры"
        case .notes: "Заметки и почта"
        case .banners: "Системные баннеры"
        case .disks: "Диски"
        }
    }
}

extension Activity {
    var channel: Channel {
        switch section {
        case .now: priority == 0 ? .controls : .media
        case .agents: .agents
        case .files: symbol == "externaldrive" ? .disks : .files
        case .capture: .notes
        case .day: .day
        case .settings, .inbox: .banners
        }
    }
}

enum Delivery: Int32, CaseIterable {
    case card = 0, inbox, off
    var label: String {
        switch self {
        case .card: "Карточка"
        case .inbox: "Во входящие"
        case .off: "Скрыть"
        }
    }
}

@MainActor @Observable final class ActivityRules {
    private var rules: [Channel: Delivery] = [:]
    private(set) var error: String?
    @ObservationIgnored private var db: OpaquePointer?

    func start(directory: URL = URL.applicationSupportDirectory.appending(path: "Notch")) {
        guard db == nil else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let path = directory.appending(path: "preferences.sqlite").path
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
                  sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS delivery(channel INTEGER PRIMARY KEY, mode INTEGER NOT NULL)",
                               nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT channel,mode FROM delivery", -1, &stmt, nil) == SQLITE_OK
                else { throw CocoaError(.fileReadUnknown) }
            var code = sqlite3_step(stmt)
            while code == SQLITE_ROW {
                if let key = Channel(rawValue: sqlite3_column_int(stmt, 0)),
                   let value = Delivery(rawValue: sqlite3_column_int(stmt, 1)) { rules[key] = value }
                code = sqlite3_step(stmt)
            }
            guard code == SQLITE_DONE else { throw CocoaError(.fileReadUnknown) }
        } catch {
            stop()
            self.error = "Правила будут действовать до выхода из приложения"
        }
    }

    subscript(_ key: Channel) -> Delivery {
        get { rules[key] ?? .card }
        set {
            rules[key] = newValue
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard let db,
                  sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO delivery VALUES (?,?)", -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_bind_int(stmt, 1, key.rawValue) == SQLITE_OK,
                  sqlite3_bind_int(stmt, 2, newValue.rawValue) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else {
                error = "Не удалось сохранить правило"
                return
            }
            error = nil
        }
    }

    func stop() {
        if let db { sqlite3_close_v2(db) }
        db = nil
    }
    isolated deinit { stop() }
}
