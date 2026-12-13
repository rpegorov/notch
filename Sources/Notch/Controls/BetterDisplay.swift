import AppKit
import Foundation

// MARK: - Documented BetterDisplay notification protocol
// https://betterdisplay.pro/guide/integration/third-party-apps/
// Payloads are JSON strings in the notification `object`, never in `userInfo`.

struct IntegrationNotificationRequestData: Codable, Equatable, Sendable {
    var uuid: String?
    var commands: [String] = []
    var parameters: [String: String?] = [:]
}

struct IntegrationNotificationResponseData: Codable, Equatable, Sendable {
    var uuid: String?
    var result: Bool?
    var payload: String?
}

struct OsdNotification: Codable, Equatable, Sendable {
    var displayID: Int?
    var systemIconID: Int?
    var lock: Bool?
    var customSymbol: String?
    var text: String?
    var controlTarget: String?
    var value: Double?
    var maxValue: Double?
}

extension OsdNotification {
    /// Negative or oversized identifiers must not trap a UInt32 conversion.
    var scopedDisplayID: CGDirectDisplayID? {
        displayID.flatMap { UInt32(exactly: $0) }
    }
}

// MARK: - Displays

struct DisplayScreen: Identifiable, Equatable, Sendable {
    let id: CGDirectDisplayID
    let name: String
}

// MARK: - Brightness commands

/// One Get/Set brightness request. Every command carries an explicit display
/// scope, so grouped mode is simply a list of single-display requests.
struct BrightnessCommand: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let value: Double?

    var commands: [String] { value == nil ? ["get"] : ["set"] }

    var parameters: [String: String?] {
        // The feature key must exist even for a valueless Get flag; assigning
        // nil through a subscript would remove it, so start from a literal.
        var parameters: [String: String?] = ["displayID": String(displayID), "brightness": nil]
        if let value {
            parameters["brightness"] = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        return parameters
    }
}

enum BrightnessPlanner {
    /// Returns one command per unique display, clamped to 0...1.
    static func commands(displayIDs: [CGDirectDisplayID], value: Double?) -> [BrightnessCommand] {
        let clamped = value.map { min(max($0, 0), 1) }
        var seen: Set<CGDirectDisplayID> = []
        return displayIDs.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return BrightnessCommand(displayID: id, value: clamped)
        }
    }
}

enum BetterDisplayPayload {
    /// Reads a normalized brightness from the textual Get payload, accepting
    /// both `0.35` and `35%`. Returns nil for anything unparseable or non-finite.
    static func brightness(from payload: String?) -> Double? {
        guard let payload else { return nil }
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let token = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first else {
            return nil
        }
        let numeric = token.hasSuffix("%") ? token.dropLast() : token[...]
        guard let value = Double(numeric), value.isFinite else { return nil }
        let normalized = token.hasSuffix("%") ? value / 100 : value
        guard normalized.isFinite else { return nil }
        return min(max(normalized, 0), 1)
    }

    /// Normalizes an OSD value against its maximum. Non-finite input and a
    /// missing, non-finite or zero maximum return nil instead of NaN.
    static func fraction(value: Double?, maxValue: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        let maximum = maxValue ?? 1
        guard maximum.isFinite, maximum > 0 else { return nil }
        let fraction = value / maximum
        guard fraction.isFinite else { return nil }
        return min(max(fraction, 0), 1)
    }
}

// MARK: - Availability

enum BetterDisplayAvailability: Equatable, Sendable {
    case unknown
    case available
    case unavailable(String)

    /// A reply means the notification transport works. `result == false` is a
    /// license or command outcome, not a transport failure.
    static func evaluate(isRunning: Bool, reply: IntegrationNotificationResponseData?) -> BetterDisplayAvailability {
        guard isRunning else { return .unavailable("BetterDisplay не запущен") }
        guard reply != nil else { return .unavailable("BetterDisplay не отвечает") }
        return .available
    }

    var isAvailable: Bool { self == .available }

    var detail: String {
        switch self {
        case .unknown: "Проверка BetterDisplay…"
        case .available: "BetterDisplay подключён"
        case .unavailable(let text): text
        }
    }
}

// MARK: - Self-echo suppression

struct BrightnessAdjustment: Equatable, Sendable {
    let displayID: CGDirectDisplayID?
    let target: String?
    let date: Date
}

/// Remembers Notch's own brightness writes so BetterDisplay's OSD echoes can
/// update readback silently instead of producing a second HUD event.
struct BrightnessEchoSuppressor: Equatable, Sendable {
    var window: TimeInterval = 1.2
    private(set) var recent: [BrightnessAdjustment] = []

    mutating func note(displayIDs: [CGDirectDisplayID], target: String? = "brightness", at date: Date = Date()) {
        prune(date)
        for displayID in displayIDs {
            recent.append(BrightnessAdjustment(displayID: displayID, target: target, date: date))
        }
    }

    /// Returns true exactly once for an echo of a still-recent own write.
    mutating func suppresses(displayID: CGDirectDisplayID?, target: String?, at date: Date = Date()) -> Bool {
        prune(date)
        guard let index = recent.firstIndex(where: { adjustment in
            date.timeIntervalSince(adjustment.date) <= window
                && (displayID == nil || adjustment.displayID == nil || adjustment.displayID == displayID)
                && (target == nil || adjustment.target == nil || targetsMatch(adjustment.target, target))
        }) else { return false }
        recent.remove(at: index)
        return true
    }

    private mutating func prune(_ date: Date) {
        recent.removeAll { date.timeIntervalSince($0.date) > window }
    }

    private func targetsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return true }
        if lhs == rhs { return true }
        let left = lhs.lowercased()
        let right = rhs.lowercased()
        return (left.contains("brightness") && right.contains("brightness"))
            || (left.contains("volume") && right.contains("volume"))
            || (left.contains("mute") && right.contains("mute"))
    }
}

// MARK: - Response correlation

/// UUID to continuation registry. Keeping a pending request resolvable exactly
/// once makes both late responses and timeouts safe.
final class BetterDisplayResponseHub: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<IntegrationNotificationResponseData?, Never>] = [:]

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.count
    }

    func register(_ uuid: String, _ continuation: CheckedContinuation<IntegrationNotificationResponseData?, Never>) {
        lock.lock()
        pending[uuid] = continuation
        lock.unlock()
    }

    /// Resolves the matching request. Returns false when this response cannot
    /// be correlated or the request already resolved.
    @discardableResult
    func resolve(_ response: IntegrationNotificationResponseData) -> Bool {
        guard let uuid = response.uuid else { return false }
        lock.lock()
        let continuation = pending.removeValue(forKey: uuid)
        lock.unlock()
        guard let continuation else { return false }
        continuation.resume(returning: response)
        return true
    }

    /// Fails one pending request with nil. Returns false if it already resolved.
    @discardableResult
    func expire(_ uuid: String) -> Bool {
        lock.lock()
        let continuation = pending.removeValue(forKey: uuid)
        lock.unlock()
        guard let continuation else { return false }
        continuation.resume(returning: nil)
        return true
    }

    func cancelAll() {
        lock.lock()
        let continuations = pending.values
        pending.removeAll()
        lock.unlock()
        for continuation in continuations { continuation.resume(returning: nil) }
    }
}

// MARK: - Client

/// Distributed-notification client. Observers are registered before any
/// request is posted, and every request carries a fresh UUID.
final class BetterDisplayClient: @unchecked Sendable {
    static let requestName = Notification.Name("pro.betterdisplay.BetterDisplay.request")
    static let responseName = Notification.Name("pro.betterdisplay.BetterDisplay.response")
    static let osdName = Notification.Name("pro.betterdisplay.BetterDisplay.osd")
    static let launchedName = Notification.Name("pro.betterdisplay.BetterDisplay.launched")
    static let terminatedName = Notification.Name("pro.betterdisplay.BetterDisplay.terminated")
    static let bundleIdentifiers = ["pro.betterdisplay.BetterDisplay", "waydabber.BetterDisplay"]

    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let identifier = app.bundleIdentifier else { return false }
            return bundleIdentifiers.contains(identifier)
        }
    }

    private let center: DistributedNotificationCenter
    private let hub = BetterDisplayResponseHub()
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    init(center: DistributedNotificationCenter = .default()) {
        self.center = center
    }

    func start(onOSD: @escaping @Sendable (OsdNotification) -> Void,
               onLifecycle: @escaping @Sendable (Bool) -> Void) {
        lock.lock()
        guard tokens.isEmpty else {
            lock.unlock()
            return
        }
        let center = center
        var tokens: [NSObjectProtocol] = []
        tokens.append(center.addObserver(forName: Self.responseName, object: nil, queue: nil) { [weak self] notification in
            guard let json = notification.object as? String,
                  let response = try? JSONDecoder().decode(IntegrationNotificationResponseData.self,
                                                           from: Data(json.utf8)) else { return }
            self?.hub.resolve(response)
        })
        tokens.append(center.addObserver(forName: Self.osdName, object: nil, queue: nil) { notification in
            guard let json = notification.object as? String,
                  let osd = try? JSONDecoder().decode(OsdNotification.self, from: Data(json.utf8)) else { return }
            onOSD(osd)
        })
        tokens.append(center.addObserver(forName: Self.launchedName, object: nil, queue: nil) { _ in
            onLifecycle(true)
        })
        tokens.append(center.addObserver(forName: Self.terminatedName, object: nil, queue: nil) { _ in
            onLifecycle(false)
        })
        self.tokens = tokens
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let tokens = self.tokens
        self.tokens = []
        lock.unlock()
        for token in tokens { center.removeObserver(token) }
        hub.cancelAll()
    }

    /// Posts a request and waits for the matching UUID or the bounded timeout.
    func request(commands: [String], parameters: [String: String?],
                 timeout: Duration = .milliseconds(800)) async -> IntegrationNotificationResponseData? {
        let request = IntegrationNotificationRequestData(uuid: UUID().uuidString,
                                                          commands: commands,
                                                          parameters: parameters)
        guard let data = try? JSONEncoder().encode(request),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return await withCheckedContinuation { continuation in
            hub.register(request.uuid ?? "", continuation)
            center.postNotificationName(Self.requestName, object: json, userInfo: nil, deliverImmediately: true)
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.hub.expire(request.uuid ?? "")
            }
        }
    }
}
