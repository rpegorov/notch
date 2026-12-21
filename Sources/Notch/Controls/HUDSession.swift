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
    private var explicitEnabled: Bool?
    private(set) var automatic = false
    private(set) var active = false
    private(set) var message: String?
    private(set) var failed = false
    private(set) var busy = false
    @ObservationIgnored var onStateChange: () -> Void = {}
    private var operation: Task<Void, Never>?
    private var pendingSync = false
    private var quitting = false

    init(defaults: UserDefaults = .standard, request: @escaping Request) {
        self.defaults = defaults
        self.request = request
        explicitEnabled = defaults.object(forKey: enabledKey) as? Bool
    }

    var enabled: Bool { explicitEnabled ?? false }

    /// Automatic coordination applies only while the user has not explicitly
    /// opted out of replacing BetterDisplay's basic HUD.
    var shouldManage: Bool { explicitEnabled ?? automatic }

    var needsRestore: Bool { busy || defaults.object(forKey: backupKey) != nil }

    func configure(_ enabled: Bool) {
        guard !busy, !quitting else { return }
        explicitEnabled = enabled
        defaults.set(enabled, forKey: enabledKey)
        resume()
    }

    func setAutomatic(_ enabled: Bool) {
        guard !quitting else { return }
        let changed = automatic != enabled
        automatic = enabled
        guard explicitEnabled == nil else { return }
        if changed || (shouldManage && !active) || (!shouldManage && needsRestore) {
            resume()
        }
    }

    func markDisconnected() {
        guard active else { return }
        active = false
        onStateChange()
    }

    func resume() {
        guard !quitting else { return }
        if busy {
            pendingSync = true
            return
        }
        guard shouldManage || needsRestore else { return }
        busy = true
        failed = false
        pendingSync = false
        operation = Task {
            defer {
                busy = false
                onStateChange()
            }
            repeat {
                pendingSync = false
                message = nil
                if shouldManage {
                    guard let current = await read() else {
                        active = false
                        failed = true
                        message = "Нет ответа от BetterDisplay. Проверьте интеграцию и повторите."
                        continue
                    }
                    if defaults.object(forKey: backupKey) == nil {
                        defaults.set(current, forKey: backupKey)
                    }
                    let ready = current == desired ? true : await apply(desired)
                    if ready {
                        active = true
                        failed = false
                        message = "Индикаторы BetterDisplay переданы Notch."
                        continue
                    }
                    active = false
                    await restore()
                    failed = true
                    if message == nil { message = "Передача HUD не подтверждена. Настройки восстановлены." }
                } else {
                    active = false
                    await restore()
                }
            } while pendingSync && !quitting
        }
    }

    func shutdown() async {
        quitting = true
        await operation?.value
        active = false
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
