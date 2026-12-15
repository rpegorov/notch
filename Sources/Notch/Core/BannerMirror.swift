import AppKit
import ApplicationServices

/// Observe only the visible banner elements of Notification Center. Never read its database.
@MainActor final class BannerMirror {
    struct Update {
        let symbol: String
        let title: String
        let detail: String
        let bundleIdentifier: String?
        let action: ActivityAction?
    }

    var notify: (Update) -> Void = { _ in }

    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        // Same value as kAXTrustedCheckOptionPrompt, referenced as a literal for Swift 6 safety.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(accessibilitySettingsURL)
    }

    private var observer: AXObserver?
    private var pid: pid_t?
    private var supervisionTimer: Timer?
    private var pollTimer: Timer?
    private var seen: [String: Date] = [:]
    private var recentBannerUntil = Date.distantPast
    private var wasTrusted = false
    private var accessNoticeShown = false
    private var attachFailureShown = false
    private let bundle = "com.apple.notificationcenterui"
    private static let bannerSubroles: Set<String> = [
        "AXNotificationCenterBanner",
        "AXNotificationCenterAlert"
    ]
    private static let stackSubrole = "AXNotificationCenterBannerStack"

    func restart(promptForAccess: Bool = false) {
        stop()
        guard UserDefaults.standard.bool(forKey: "mirror") else { return }
        wasTrusted = Self.isTrusted
        startTimers()
        if wasTrusted {
            ensureObserved()
        } else {
            notifyAccessNeeded()
            if promptForAccess { Self.requestAccess() }
        }
    }

    private func startTimers() {
        let supervision = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        supervision.tolerance = 0.2
        RunLoop.main.add(supervision, forMode: .common)
        supervisionTimer = supervision

        // Safety net for missed AX events and Notification Center restarts.
        let poll = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollBanners() }
        }
        poll.tolerance = 0.4
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll
    }

    private func tick() {
        guard UserDefaults.standard.bool(forKey: "mirror") else { stop(); return }
        let trusted = Self.isTrusted
        if trusted {
            if !wasTrusted {
                accessNoticeShown = false
                attachFailureShown = false
            }
            wasTrusted = true
            ensureObserved()
        } else {
            if wasTrusted { detach() }
            wasTrusted = false
            notifyAccessNeeded()
        }
    }

    private func ensureObserved() {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == bundle && !$0.isTerminated
        }) else {
            detach()
            return
        }
        let id = app.processIdentifier
        guard observer == nil || pid != id else { return }
        attach(to: id)
    }

    private func attach(to id: pid_t) {
        detach()
        var result: AXObserver?
        guard AXObserverCreate(id, Self.callback, &result) == .success, let result else {
            notifyAttachFailure()
            return
        }
        let app = AXUIElementCreateApplication(id)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let created = AXObserverAddNotification(
            result, app, kAXWindowCreatedNotification as CFString, refcon
        )
        let layoutChanged = AXObserverAddNotification(
            result, app, kAXLayoutChangedNotification as CFString, refcon
        )
        guard created == .success || layoutChanged == .success else {
            notifyAttachFailure()
            return
        }
        observer = result
        pid = id
        attachFailureShown = false
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
        scan(id)
    }

    private func pollBanners() {
        guard UserDefaults.standard.bool(forKey: "mirror"), Self.isTrusted,
              observer != nil, let pid else { return }
        scan(pid)
    }

    private static let callback: AXObserverCallback = { _, element, notification, refcon in
        guard let refcon else { return }
        let name = notification as String
        nonisolated(unsafe) let ptr = refcon
        nonisolated(unsafe) let element = element
        MainActor.assumeIsolated {
            Unmanaged<BannerMirror>.fromOpaque(ptr).takeUnretainedValue().handle(name, element: element)
        }
    }

    private func handle(_ notification: String, element: AXUIElement) {
        guard Self.isTrusted, let pid, !isPanelOpen(pid) else { return }
        if notification == kAXWindowCreatedNotification as String {
            recentBannerUntil = max(recentBannerUntil, Date().addingTimeInterval(2))
            inspect(element)
        } else if Date() < recentBannerUntil {
            scan(pid)
        }
    }

    private func isPanelOpen(_ id: pid_t) -> Bool {
        attribute(AXUIElementCreateApplication(id), kAXFocusedWindowAttribute) != nil
    }

    private func scan(_ id: pid_t) {
        let app = AXUIElementCreateApplication(id)
        guard attribute(app, kAXFocusedWindowAttribute) == nil else { return }
        let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for window in windows where string(window, kAXSubroleAttribute) == "AXSystemDialog" {
            inspect(window)
        }
    }

    private func inspect(_ root: AXUIElement) {
        guard AXIsProcessTrusted() else { detach(); return }
        var banners: [AXUIElement] = []
        var budget = 240
        collectBanners(in: root, depth: 0, budget: &budget, into: &banners)
        guard !banners.isEmpty else { return }
        recentBannerUntil = Date().addingTimeInterval(8)
        for banner in banners { report(banner) }
    }

    private func collectBanners(
        in node: AXUIElement,
        depth: Int,
        budget: inout Int,
        into result: inout [AXUIElement]
    ) {
        guard depth < 14, budget > 0, result.count < 8 else { return }
        budget -= 1
        let subrole = string(node, kAXSubroleAttribute)
        if subrole == Self.stackSubrole {
            let before = result.count
            for child in children(node) {
                collectBanners(in: child, depth: depth + 1, budget: &budget, into: &result)
            }
            if result.count == before { result.append(node) }
            return
        }
        if let subrole, Self.bannerSubroles.contains(subrole) {
            result.append(node)
            return
        }
        for child in children(node) {
            collectBanners(in: child, depth: depth + 1, budget: &budget, into: &result)
        }
    }

    private func report(_ banner: AXUIElement) {
        guard let text = bannerText(of: banner) else { return }
        let identifier = string(banner, kAXIdentifierAttribute)
        let key = identifier.flatMap { $0.isEmpty ? nil : "id:\($0)" }
            ?? "text:\(text.title)|\(text.detail)"
        guard remember(key) else { return }
        let stacking = stackingIdentifier(of: banner)
        let bundleIdentifier = stacking.flatMap(Self.bundleIdentifier(fromStackingIdentifier:))
        notify(Update(
            symbol: "bell",
            title: text.title,
            detail: text.detail,
            bundleIdentifier: bundleIdentifier,
            action: pressAction(for: banner)
        ))
    }

    private func pressAction(for element: AXUIElement) -> ActivityAction? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let actions = names as? [String],
              actions.contains(kAXPressAction as String) else { return nil }
        return ActivityAction {
            AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
    }

    private func stackingIdentifier(of element: AXUIElement) -> String? {
        var budget = 64
        if let direct = findStackingIdentifier(in: element, depth: 0, budget: &budget) {
            return direct
        }
        var current = element
        for _ in 0..<4 {
            guard let parent = attribute(current, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            let next = unsafeDowncast(parent, to: AXUIElement.self)
            if let value = string(next, "AXStackingIdentifier"), !value.isEmpty {
                return value
            }
            current = next
        }
        return nil
    }

    private func findStackingIdentifier(in node: AXUIElement, depth: Int, budget: inout Int) -> String? {
        guard depth < 6, budget > 0 else { return nil }
        budget -= 1
        if let value = string(node, "AXStackingIdentifier"), !value.isEmpty {
            return value
        }
        for child in children(node) {
            if let found = findStackingIdentifier(in: child, depth: depth + 1, budget: &budget) {
                return found
            }
        }
        return nil
    }

    nonisolated static func bundleIdentifier(fromStackingIdentifier raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let range = text.range(of: "bundleIdentifier:") {
            text = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let colon = text.lastIndex(of: ":"), !text.contains("://") {
            let suffix = String(text[text.index(after: colon)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isBundleIdentifier(suffix) { return suffix }
        }
        let parts = text
            .split(separator: ";")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter(isBundleIdentifier)
        if let last = parts.last { return last }
        return isBundleIdentifier(text) ? text : nil
    }

    private nonisolated static func isBundleIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, !value.contains(where: \.isWhitespace) else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { character in
                character.isLetter || character.isNumber || character == "-" || character == "_"
            }
        }
    }

    private func bannerText(of banner: AXUIElement) -> (title: String, detail: String)? {
        var entries: [(id: String?, value: String)] = []
        var budget = 64
        collectStaticText(in: banner, depth: 0, budget: &budget, entries: &entries)
        if let composed = Self.compose(entries: entries) { return composed }
        if let description = string(banner, kAXDescriptionAttribute),
           !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (String(description.prefix(240)), "")
        }
        return nil
    }

    private func collectStaticText(
        in node: AXUIElement,
        depth: Int,
        budget: inout Int,
        entries: inout [(id: String?, value: String)]
    ) {
        guard depth < 8, budget > 0, entries.count < 8 else { return }
        budget -= 1
        if string(node, kAXRoleAttribute) == kAXStaticTextRole {
            if let value = string(node, kAXValueAttribute) {
                entries.append((string(node, kAXIdentifierAttribute), value))
            }
            return
        }
        for child in children(node) {
            collectStaticText(in: child, depth: depth + 1, budget: &budget, entries: &entries)
        }
    }

    static func compose(entries: [(id: String?, value: String)]) -> (title: String, detail: String)? {
        let cleaned = entries.compactMap { entry -> (id: String?, value: String)? in
            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            return (entry.id, String(value.prefix(240)))
        }
        guard !cleaned.isEmpty else { return nil }
        let preferred = ["title", "subtitle", "body"]
        var ordered: [String] = []
        for id in preferred {
            if let match = cleaned.first(where: { $0.id == id }) {
                ordered.append(match.value)
            }
        }
        for entry in cleaned where !preferred.contains(entry.id ?? "") {
            ordered.append(entry.value)
        }
        guard let title = ordered.first else { return nil }
        return (title, ordered.dropFirst().joined(separator: " · "))
    }

    private func remember(_ key: String) -> Bool {
        let now = Date()
        seen = seen.filter { $0.value > now }
        guard seen[key] == nil else { return false }
        seen[key] = now.addingTimeInterval(10)
        return true
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private func notifyAccessNeeded() {
        guard !accessNoticeShown else { return }
        accessNoticeShown = true
        notify(Update(
            symbol: "lock",
            title: "Нет доступа к баннерам",
            detail: "Разрешите универсальный доступ в настройках macOS",
            bundleIdentifier: nil,
            action: nil
        ))
    }

    private func notifyAttachFailure() {
        guard !attachFailureShown else { return }
        attachFailureShown = true
        notify(Update(
            symbol: "bell.slash",
            title: "Баннеры недоступны",
            detail: "Проверьте разрешения macOS",
            bundleIdentifier: nil,
            action: nil
        ))
    }

    private func detach() {
        if let observer {
            if let pid {
                let app = AXUIElementCreateApplication(pid)
                AXObserverRemoveNotification(observer, app, kAXWindowCreatedNotification as CFString)
                AXObserverRemoveNotification(observer, app, kAXLayoutChangedNotification as CFString)
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = nil
        recentBannerUntil = .distantPast
    }

    isolated deinit { stop() }

    func stop() {
        supervisionTimer?.invalidate()
        supervisionTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil
        detach()
        seen.removeAll()
        accessNoticeShown = false
        attachFailureShown = false
        wasTrusted = false
    }
}
