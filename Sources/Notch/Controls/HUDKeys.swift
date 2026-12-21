import AppKit
import Observation

/// NX_KEYTYPE values from IOKit/hidsystem/ev_keymap.h.
enum HUDKey: Int {
    case louder = 0, quieter = 1, brighter = 2, dimmer = 3, mute = 7
    var isDisplay: Bool { self == .brighter || self == .dimmer }

    func adjusted(_ value: Double, fine: Bool) -> Double {
        let delta = fine ? 1.0 / 64 : 1.0 / 16
        return min(1, max(0, value + (self == .louder || self == .brighter ? delta : -delta)))
    }
}

struct HUDKeySequence {
    private var captured = Set<HUDKey>()

    mutating func consume(event: CGEvent, perform: (HUDKey, Bool) -> Bool) -> Bool {
        guard event.type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let keyEvent = NSEvent(cgEvent: event), keyEvent.subtype.rawValue == 8 else { return false }
        return consume(data: keyEvent.data1, modifiers: keyEvent.modifierFlags, perform: perform)
    }

    mutating func consume(data: Int, modifiers: NSEvent.ModifierFlags,
                          perform: (HUDKey, Bool) -> Bool) -> Bool {
        guard let key = HUDKey(rawValue: (data >> 16) & 0xffff) else { return false }
        let phase = (data >> 8) & 0xff
        if phase == 0x0b { return captured.remove(key) != nil }
        guard phase == 0x0a else { return false }
        let repeated = data & 1 != 0
        if repeated {
            guard captured.contains(key) else { return false }
            if key == .mute { return true }
        } else {
            captured.remove(key)
        }
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        let fine = flags == [.option, .shift]
        guard flags.isEmpty || (fine && key != .mute), perform(key, fine) else {
            captured.remove(key)
            return false
        }
        captured.insert(key)
        return true
    }
}

struct HUDTapEntry: Equatable, Sendable {
    let pid: pid_t
    let enabled: Bool
    let isFilter: Bool
    let matchesSystemDefined: Bool
}

@MainActor @Observable final class HUDKeys {
    static let systemDefinedMask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue

    var audio = UserDefaults.standard.bool(forKey: "hud.audioKeys") {
        didSet {
            UserDefaults.standard.set(audio, forKey: "hud.audioKeys")
            refresh()
            onPreferenceChange()
        }
    }
    var display = UserDefaults.standard.bool(forKey: "hud.displayKeys") {
        didSet {
            UserDefaults.standard.set(display, forKey: "hud.displayKeys")
            refresh()
            onPreferenceChange()
        }
    }
    private(set) var active = false
    private(set) var competingApp: String?
    @ObservationIgnored var placement: CGEventTapPlacement = .headInsertEventTap
    @ObservationIgnored var perform: (HUDKey, Bool) -> Bool = { _, _ in false }
    @ObservationIgnored var onPreferenceChange: () -> Void = {}
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var sequence = HUDKeySequence()

    nonisolated static func competingUpstreamPID(in entries: [HUDTapEntry], ownPID: pid_t) -> pid_t? {
        for entry in entries {
            guard entry.enabled, entry.isFilter, entry.matchesSystemDefined else { continue }
            if entry.pid == ownPID { return nil }
            return entry.pid
        }
        return nil
    }

    func setPlacement(_ newPlacement: CGEventTapPlacement) {
        let changed = placement != newPlacement
        placement = newPlacement
        if changed || (placement == .headInsertEventTap && competingApp != nil) {
            refresh()
        } else {
            updateCompetingApp()
        }
    }

    func stop() {
        recoveryTask?.cancel()
        recoveryTask = nil
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        runLoopSource = nil
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        active = false
        competingApp = nil
        sequence = HUDKeySequence()
    }

    func refresh() {
        stop()
        guard audio || display, AXIsProcessTrusted() else { return }
        // The source is installed only on the main run loop. No ordinary key events.
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: placement, options: .defaultTap,
            eventsOfInterest: Self.systemDefinedMask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<HUDKeys>.fromOpaque(context).takeUnretainedValue()
                let handled = MainActor.assumeIsolated { owner.handle(type, event) }
                return handled ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        tap = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        active = CGEvent.tapIsEnabled(tap: port)
        updateCompetingApp()
    }

    func updateCompetingApp() {
        guard active, placement == .headInsertEventTap else {
            competingApp = nil
            return
        }
        competingApp = Self.detectCompetingUpstreamApp()
    }

    private static func detectCompetingUpstreamApp() -> String? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return nil }
        var list = Array(repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return nil }
        let entries = list.prefix(Int(count)).compactMap { info -> HUDTapEntry? in
            guard info.tapPoint == .cgSessionEventTap || info.tapPoint == .cghidEventTap else { return nil }
            return HUDTapEntry(
                pid: info.tappingProcess,
                enabled: info.enabled,
                isFilter: info.options == .defaultTap,
                matchesSystemDefined: (info.eventsOfInterest & systemDefinedMask) != 0
            )
        }
        guard let pid = competingUpstreamPID(in: entries, ownPID: ProcessInfo.processInfo.processIdentifier) else {
            return nil
        }
        return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "другое приложение"
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, type == .tapDisabledByTimeout { CGEvent.tapEnable(tap: tap, enable: true) }
            active = tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
            sequence = HUDKeySequence()
            if !active, audio || display, AXIsProcessTrusted() {
                scheduleRecovery()
            }
            return false
        }
        return sequence.consume(event: event) { key, fine in
            (key.isDisplay ? display : audio) && perform(key, fine)
        }
    }

    private func scheduleRecovery() {
        guard recoveryTask == nil else { return }
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.recoveryTask = nil
            guard !self.active, self.audio || self.display, AXIsProcessTrusted() else { return }
            self.refresh()
        }
    }
}
