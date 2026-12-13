import Foundation
import Observation

/// Only the basic overlay is replaced. BetterDisplay retains custom command feedback.
@MainActor @Observable final class HUDSession {
    typealias Request = ([String], [String: String?]) async -> IntegrationNotificationResponseData?
    private let request: Request
    private let defaults: UserDefaults
    private let backupKey = "hud.savedBasicOSD"
    private let enabledKey = "hud.manageBasicOSD"
    private let desired = ["osdShowBasic": "off", "osdIntegrationNotification": "on"]
    private(set) var enabled: Bool
    private(set) var message: String?
    private(set) var failed = false
    private(set) var busy = false
    private var operation: Task<Void, Never>?
    private var quitting = false

    init(defaults: UserDefaults = .standard, request: @escaping Request) {
        self.defaults = defaults
        self.request = request
        enabled = defaults.bool(forKey: enabledKey)
    }

    var needsRestore: Bool { busy || defaults.object(forKey: backupKey) != nil }

    func configure(_ enabled: Bool) {
        guard !busy, !quitting else { return }
        self.enabled = enabled
        defaults.set(enabled, forKey: enabledKey)
        resume()
    }

    func resume() {
        guard !busy, !quitting, enabled || needsRestore else { return }
        busy = true
        failed = false
        operation = Task {
            defer { busy = false }
            message = nil
            if enabled {
                guard let current = await read() else {
                    failed = true
                    message = "Нет ответа от BetterDisplay. Проверьте интеграцию и повторите."
                    return
                }
                if defaults.object(forKey: backupKey) == nil {
                    defaults.set(current, forKey: backupKey)
                }
                let ready = current == desired ? true : await apply(desired)
                if ready {
                    message = "Индикаторы BetterDisplay переданы Notch."
                    return
                }
                await restore()
                failed = true
                if message == nil { message = "Передача HUD не подтверждена. Настройки восстановлены." }
            } else {
                await restore()
            }
        }
    }

    func shutdown() async {
        quitting = true
        await operation?.value
        await restore()
    }

    private func read() async -> [String: String]? {
        var values: [String: String] = [:]
        for key in desired.keys {
            guard let reply = await request(["get"], [key: nil]), reply.result == true,
                  let value = reply.payload, value == "on" || value == "off" else { return nil }
            values[key] = value
        }
        return values
    }

    private func apply(_ values: [String: String]) async -> Bool {
        _ = await request(["set"], values)
        return await read() == values
    }

    private func restore() async {
        guard let saved = defaults.dictionary(forKey: backupKey) as? [String: String],
              saved.keys == desired.keys, saved.values.allSatisfy({ $0 == "on" || $0 == "off" }) else { return }
        failed = true
        message = "Не удалось вернуть настройки BetterDisplay. Повторите при подключении."
        guard let current = await read() else { return }
        // Keep any later manual edits to settings we did not need to change.
        var target = current
        for (key, value) in saved where current[key] == desired[key] { target[key] = value }
        if current != target {
            guard await apply(target) else { return }
        }
        failed = false
        defaults.removeObject(forKey: backupKey)
        message = nil
    }
}
