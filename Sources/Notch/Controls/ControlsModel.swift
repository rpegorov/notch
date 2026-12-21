import AppKit
import CoreAudio
import Foundation
import Observation

/// Presentation state derived from actual Core Audio capabilities.
struct VolumeState: Equatable, Sendable {
    var level: Double
    var isAvailable: Bool
    var isSettable: Bool
    var isMuted: Bool
    var canMute: Bool

    init(capability: VolumeCapability = .none) {
        level = capability.value ?? 0
        isAvailable = capability.hasVolume
        isSettable = capability.isSettable
        isMuted = capability.muted ?? false
        canMute = capability.isMuteSettable
    }

    /// Unavailable or non-settable outputs are read-only: the UI must show a
    /// fixed badge instead of a slider that cannot write anything.
    var isFixed: Bool { !isSettable }
    var isAdjustable: Bool { isAvailable && isSettable }
    var percent: Int { Int((level * 100).rounded()) }
}

@MainActor @Observable
final class ControlsModel {
    var feedback: Feedback = { _, _, _ in }

    var showLevel: (LevelHUD) -> Void = { _ in }
    var externalHUD = UserDefaults.standard.object(forKey: "externalHUD") as? Bool ?? true {
        didSet { UserDefaults.standard.set(externalHUD, forKey: "externalHUD") }
    }

    private(set) var outputs: [AudioDevice] = []
    private(set) var inputs: [AudioDevice] = []
    private(set) var outputID: AudioDeviceID = 0
    private(set) var inputID: AudioDeviceID = 0
    private(set) var volume = VolumeState()

    private(set) var displays: [DisplayScreen] = []
    private(set) var selectedDisplayID: CGDirectDisplayID?
    private(set) var allDisplays = false
    private(set) var brightness: Double = 1
    private(set) var brightnessAvailable = false
    private(set) var betterDisplay: BetterDisplayAvailability = .unknown

    private let engine = CoreAudioEngine()
    private let client: BetterDisplayClient
    let hudSession: HUDSession
    let keys = HUDKeys()
    private let panel = BuiltInBrightness.shared
    private var lastPanelWrite: (value: Double, date: Date)?
    private var lastExternalWrite: [CGDirectDisplayID: (value: Double, date: Date)] = [:]
    private var externalKeyWriters: [CGDirectDisplayID: Task<Void, Never>] = [:]
    private var wakeRefreshTask: Task<Void, Never>?
    private var manageHUD = false

    nonisolated static func preferredDisplayID(
        screens: [(id: CGDirectDisplayID, frame: CGRect)],
        pointer: CGPoint,
        mainID: CGDirectDisplayID?,
        builtInID: CGDirectDisplayID?
    ) -> CGDirectDisplayID? {
        if let hovered = screens.first(where: { $0.frame.contains(pointer) })?.id {
            return hovered
        }
        return mainID ?? builtInID ?? screens.first?.id
    }

    private func activeDisplayID() -> CGDirectDisplayID? {
        let screens = NSScreen.screens.compactMap { screen -> (id: CGDirectDisplayID, frame: CGRect)? in
            guard let id = Self.displayID(of: screen) else { return nil }
            return (id, screen.frame)
        }
        let mainID = NSScreen.main.flatMap(Self.displayID(of:))
        return Self.preferredDisplayID(
            screens: screens,
            pointer: NSEvent.mouseLocation,
            mainID: mainID,
            builtInID: builtInID
        )
    }

    var builtInID: CGDirectDisplayID? {
        displays.first { CGDisplayIsBuiltin($0.id) != 0 }?.id
    }

    private var nativeTarget: CGDirectDisplayID? {
        guard let id = builtInID, brightnessTargets.map(\.id) == [id] else { return nil }
        return id
    }

    @discardableResult
    private func readPanel() -> Bool {
        guard let id = nativeTarget, let value = panel?.read(id) else { return false }
        brightnessValues[id] = value
        brightnessAvailable = true
        brightness = value
        return true
    }

    private func writePanel(_ value: Double, id: CGDirectDisplayID, announce: Bool) -> Bool {
        guard panel?.write(value, to: id) == true else { return false }
        lastPanelWrite = (value, Date())
        brightnessValues[id] = value
        if nativeTarget == id {
            brightness = value
            brightnessAvailable = true
        }
        if announce { showLevel(LevelHUD(.brightness, value)) }
        return true
    }

    func handleKey(_ key: HUDKey, fine: Bool) -> Bool {
        if key.isDisplay {
            let targetID = activeDisplayID()
            if let id = builtInID, targetID == nil || targetID == id, let observed = panel?.read(id) {
                // DisplayServices may still be fading toward the last requested level.
                let level = lastPanelWrite.flatMap { Date().timeIntervalSince($0.date) < 0.25 ? $0.value : nil }
                return writePanel(key.adjusted(level ?? observed, fine: fine), id: id, announce: true)
            }
            if let id = targetID, betterDisplay.isAvailable {
                return adjustExternalDisplay(id, key: key, fine: fine)
            }
            return false
        }
        guard outputID != 0, engine.defaultDevice(input: false) == outputID else { return false }
        refreshVolume()
        let before = volume
        if key == .mute {
            guard before.canMute else { return false }
            volume = VolumeState(capability: engine.setMuted(!before.isMuted, for: outputID))
            guard volume.isMuted != before.isMuted else { return false }
        } else {
            guard before.isAdjustable else { return false }
            if before.isMuted {
                guard before.canMute else { return false }
                volume = VolumeState(capability: engine.setMuted(false, for: outputID))
                guard !volume.isMuted else { return false }
            }
            let target = key.adjusted(before.level, fine: fine)
            volume = VolumeState(capability: engine.setVolume(target, for: outputID))
            guard volume.isAvailable, target == before.level || volume.level != before.level || before.isMuted
            else { return false }
        }
        showLevel(LevelHUD(volume.isMuted ? .mute : .volume, volume.isAvailable ? volume.level : nil))
        return true
    }
    private var running = false
    private var screenObserver: NSObjectProtocol?
    private var probeTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var pendingBrightness: (value: Double, announce: Bool)?
    private var brightnessValues: [CGDirectDisplayID: Double] = [:]
    private var echoSuppressor = BrightnessEchoSuppressor()
    private var readGeneration = 0

    init() {
        let client = BetterDisplayClient()
        self.client = client
        hudSession = HUDSession { commands, parameters in
            await client.request(commands: commands, parameters: parameters)
        }
        hudSession.onStateChange = { [weak self] in
            self?.syncTapPlacement()
        }
        keys.onPreferenceChange = { [weak self] in
            self?.syncHUDCoordination()
        }
    }

    var isVolumeAdjustable: Bool { volume.isAdjustable }

    var isVolumeFixed: Bool { volume.isFixed }

    var outputName: String {
        outputs.first { $0.id == outputID }?.name ?? "Основной вывод"
    }

    var inputName: String {
        inputs.first { $0.id == inputID }?.name ?? "Основной вход"
    }

    var brightnessPercent: Int { Int((brightness * 100).rounded()) }

    /// Screens addressed by the next brightness read or write.
    var brightnessTargets: [DisplayScreen] {
        guard !displays.isEmpty else { return [] }
        if allDisplays { return displays }
        if let selectedDisplayID, let display = displays.first(where: { $0.id == selectedDisplayID }) {
            return [display]
        }
        return [displays[0]]
    }

    // MARK: Lifecycle

    func start(manageHUD: Bool = false) {
        guard !running else { return }
        running = true
        self.manageHUD = manageHUD
        let client = client
        client.start(onOSD: { [weak self] osd in
            Task { @MainActor in self?.receive(osd: osd) }
        }, onLifecycle: { [weak self] launched in
            Task { @MainActor in
                guard let self else { return }
                if launched {
                    self.refreshBetterDisplay()
                } else {
                    self.betterDisplay = .unavailable("BetterDisplay не запущен")
                    self.hudSession.markDisconnected()
                    self.syncHUDCoordination()
                    if self.manageHUD { self.keys.refresh() }
                    if self.allDisplays {
                        self.allDisplays = false
                        self.selectedDisplayID = self.builtInID
                    }
                    self.brightnessAvailable = self.readPanel()
                    self.readTask?.cancel()
                    self.readTask = nil
                    self.readGeneration += 1
                }
            }
        })
        if manageHUD { hudSession.resume() }
        engine.start { [weak self] change in
            Task { @MainActor in self?.handle(change) }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncDisplays() }
        }
        refreshAudio(rebind: true)
        syncDisplays()
        refreshBetterDisplay()
    }

    func stop() {
        guard running else { return }
        running = false
        manageHUD = false
        keys.stop()
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
        probeTask?.cancel()
        probeTask = nil
        readTask?.cancel()
        readTask = nil
        readGeneration += 1
        writer?.cancel()
        writer = nil
        for task in externalKeyWriters.values { task.cancel() }
        externalKeyWriters.removeAll()
        pendingBrightness = nil
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        client.stop()
        engine.stop()
    }

    func handleSystemWake() {
        guard running else { return }
        syncDisplays()
        refreshBetterDisplay()
        guard manageHUD, keys.audio || keys.display else { return }
        keys.refresh()
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self, self.running, self.manageHUD,
                  self.keys.audio || self.keys.display else { return }
            self.keys.updateCompetingApp()
            if !self.keys.active || (self.keys.placement == .headInsertEventTap && self.keys.competingApp != nil) {
                self.keys.refresh()
            }
        }
    }

    func syncHUDCoordination() {
        guard manageHUD else { return }
        if betterDisplay.isAvailable {
            hudSession.setAutomatic(keys.display)
            if hudSession.shouldManage, !hudSession.active, !hudSession.busy {
                hudSession.resume()
            }
        } else {
            hudSession.markDisconnected()
        }
        syncTapPlacement()
    }

    private func syncTapPlacement() {
        guard manageHUD else { return }
        keys.setPlacement(hudSession.active ? .tailAppendEventTap : .headInsertEventTap)
    }

    private func adjustExternalDisplay(_ id: CGDirectDisplayID, key: HUDKey, fine: Bool) -> Bool {
        let recent = lastExternalWrite[id].flatMap { Date().timeIntervalSince($0.date) < 0.5 ? $0.value : nil }
        guard let base = recent ?? brightnessValues[id] else {
            seedExternalBrightness(for: id)
            return false
        }
        let next = key.adjusted(base, fine: fine)
        lastExternalWrite[id] = (next, Date())
        brightnessValues[id] = next
        if brightnessTargets.contains(where: { $0.id == id }) {
            applyBrightness([:])
        }
        showLevel(LevelHUD(.brightness, next))
        echoSuppressor.note(displayIDs: [id])
        externalKeyWriters[id]?.cancel()
        let client = client
        externalKeyWriters[id] = Task { [weak self] in
            let command = BrightnessCommand(displayID: id, value: next)
            _ = await client.request(
                commands: command.commands,
                parameters: command.parameters,
                timeout: .milliseconds(700)
            )
            guard !Task.isCancelled else { return }
            self?.externalKeyWriters[id] = nil
        }
        return true
    }

    private func seedExternalBrightness(for id: CGDirectDisplayID) {
        let client = client
        Task { [weak self] in
            let command = BrightnessCommand(displayID: id, value: nil)
            if let reply = await client.request(
                commands: command.commands,
                parameters: command.parameters,
                timeout: .milliseconds(600)
            ), reply.result != false,
               let value = BetterDisplayPayload.brightness(from: reply.payload) {
                self?.brightnessValues[id] = value
            }
        }
    }

    // MARK: Audio

    func refreshAudio(rebind: Bool = true) {
        let devices = engine.devices()
        outputs = devices.filter(\.hasOutput)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        inputs = devices.filter(\.hasInput)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        outputID = engine.defaultDevice(input: false) ?? 0
        inputID = engine.defaultDevice(input: true) ?? 0
        volume = VolumeState(capability: outputID == 0 ? .none : engine.volumeCapability(for: outputID))
        if rebind { engine.bindOutput(outputID) }
    }

    func selectOutput(_ id: AudioDeviceID) {
        guard id != outputID, let device = outputs.first(where: { $0.id == id }) else { return }
        _ = engine.setDefaultDevice(id, input: false)
        refreshAudio(rebind: true)
        if outputID == id {
            feedback("hifispeaker.fill", "Вывод звука", device.name)
        } else {
            feedback("exclamationmark.triangle.fill", "Не удалось переключить вывод", device.name)
        }
    }

    func selectInput(_ id: AudioDeviceID) {
        guard id != inputID, let device = inputs.first(where: { $0.id == id }) else { return }
        _ = engine.setDefaultDevice(id, input: true)
        refreshAudio(rebind: false)
        if inputID == id {
            feedback("mic.fill", "Ввод звука", device.name)
        } else {
            feedback("exclamationmark.triangle.fill", "Не удалось переключить вход", device.name)
        }
    }

    /// Writes the actual system volume. `announce` is false while the user
    /// drags the slider, so only the release produces one HUD event.
    func setVolume(_ level: Double, announce: Bool = true) {
        guard outputID != 0, isVolumeAdjustable else { return }
        volume = VolumeState(capability: engine.setVolume(level, for: outputID))
        guard announce else { return }
        showLevel(LevelHUD(volume.isMuted ? .mute : .volume, volume.level))
    }

    func previewVolume(_ level: Double) { setVolume(level, announce: false) }

    func commitVolume() {
        guard isVolumeAdjustable else { return }
        setVolume(volume.level, announce: true)
    }

    func setMuted(_ muted: Bool) {
        guard outputID != 0, volume.canMute else { return }
        volume = VolumeState(capability: engine.setMuted(muted, for: outputID))
        showLevel(LevelHUD(volume.isMuted ? .mute : .volume, volume.isAvailable ? volume.level : nil))
    }

    func toggleMute() { setMuted(!volume.isMuted) }

    private func refreshVolume() {
        guard outputID != 0 else {
            volume = VolumeState()
            return
        }
        volume = VolumeState(capability: engine.volumeCapability(for: outputID))
    }

    private func handle(_ change: AudioChange) {
        guard running else { return }
        switch change {
        case .outputVolume, .outputMute:
            refreshVolume()
        case .defaultOutput, .defaultInput, .deviceList:
            refreshAudio(rebind: true)
        }
    }

    // MARK: Displays

    func syncDisplays() {
        displays = NSScreen.screens.compactMap { screen in
            guard let id = Self.displayID(of: screen) else { return nil }
            return DisplayScreen(id: id, name: screen.localizedName)
        }
        if let selectedDisplayID, !displays.contains(where: { $0.id == selectedDisplayID }) {
            self.selectedDisplayID = nil
        }
        if selectedDisplayID == nil {
            selectedDisplayID = NSScreen.main.flatMap(Self.displayID(of:)) ?? displays.first?.id
        }
        if displays.count <= 1 { allDisplays = false }
        if !betterDisplay.isAvailable, let builtInID {
            selectedDisplayID = builtInID
            allDisplays = false
        }
        readBrightness()
        if manageHUD, keys.audio || keys.display {
            keys.updateCompetingApp()
            if !keys.active || (keys.placement == .headInsertEventTap && keys.competingApp != nil) {
                keys.refresh()
            }
        }
    }

    func selectScreen(_ id: CGDirectDisplayID) {
        guard id != selectedDisplayID || allDisplays else { return }
        selectedDisplayID = id
        allDisplays = false
        readBrightness()
    }

    func setAllDisplays(_ enabled: Bool) {
        guard displays.count > 1 else {
            allDisplays = false
            return
        }
        guard enabled != allDisplays else { return }
        allDisplays = enabled
        readBrightness()
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value
    }

    // MARK: BetterDisplay

    func refreshBetterDisplay() {
        probeTask?.cancel()
        probeTask = nil
        readTask?.cancel()
        readTask = nil
        readGeneration += 1
        brightnessAvailable = readPanel()
        guard BetterDisplayClient.isRunning() else {
            betterDisplay = .unavailable("BetterDisplay не запущен")
            hudSession.markDisconnected()
            syncHUDCoordination()
            return
        }
        betterDisplay = .unknown
        let client = client
        probeTask = Task { [weak self] in
            let reply = await client.request(commands: ["get"], parameters: ["proAvailable": nil],
                                             timeout: .milliseconds(700))
            guard let self, !Task.isCancelled else { return }
            self.betterDisplay = BetterDisplayAvailability.evaluate(isRunning: true, reply: reply)
            if self.betterDisplay.isAvailable { self.readBrightness() }
            self.syncHUDCoordination()
        }
    }

    func readBrightness() {
        readTask?.cancel()
        if readPanel() {
            if betterDisplay.isAvailable {
                for display in displays where display.id != builtInID && brightnessValues[display.id] == nil {
                    seedExternalBrightness(for: display.id)
                }
            }
            return
        }
        let targets = brightnessTargets
        guard betterDisplay.isAvailable, !targets.isEmpty else {
            brightnessAvailable = false
            return
        }
        readGeneration += 1
        let generation = readGeneration
        let client = client
        readTask = Task { [weak self] in
            var values: [CGDirectDisplayID: Double] = [:]
            for display in targets {
                guard !Task.isCancelled else { return }
                let command = BrightnessCommand(displayID: display.id, value: nil)
                if let reply = await client.request(commands: command.commands,
                                                    parameters: command.parameters,
                                                    timeout: .milliseconds(600)),
                   reply.result != false,
                   let value = BetterDisplayPayload.brightness(from: reply.payload) {
                    values[display.id] = value
                }
            }
            guard !Task.isCancelled, let self, generation == self.readGeneration else { return }
            self.applyBrightness(values)
        }
    }

    func retryBrightness() {
        if betterDisplay.isAvailable {
            readBrightness()
        } else {
            refreshBetterDisplay()
        }
    }

    func setBrightness(_ level: Double) { scheduleBrightness(level, announce: true) }

    func previewBrightness(_ level: Double) { scheduleBrightness(level, announce: false) }

    func commitBrightness() {
        guard brightnessAvailable else { return }
        scheduleBrightness(brightness, announce: true)
    }

    private func scheduleBrightness(_ raw: Double, announce: Bool) {
        guard raw.isFinite else { return }
        let value = min(max(raw, 0), 1)
        if let id = nativeTarget, writePanel(value, id: id, announce: announce) { return }
        guard betterDisplay.isAvailable else {
            brightnessAvailable = false
            return
        }
        brightness = value
        if var pending = pendingBrightness {
            pending.value = value
            pending.announce = pending.announce || announce
            pendingBrightness = pending
        } else {
            pendingBrightness = (value, announce)
        }
        guard writer == nil else { return }
        let client = client
        writer = Task { [weak self] in
            while let self, let pending = self.pendingBrightness {
                self.pendingBrightness = nil
                await self.writeBrightness(pending.value, announce: pending.announce, client: client)
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.writer = nil
        }
    }

    private func writeBrightness(_ value: Double, announce: Bool, client: BetterDisplayClient) async {
        let targets = brightnessTargets
        guard !targets.isEmpty else { return }
        echoSuppressor.note(displayIDs: targets.map(\.id))
        var confirmed: [CGDirectDisplayID: Double] = [:]
        for display in targets {
            let command = BrightnessCommand(displayID: display.id, value: value)
            if let reply = await client.request(commands: command.commands,
                                                parameters: command.parameters,
                                                timeout: .milliseconds(700)),
               reply.result != false {
                confirmed[display.id] = value
            }
        }
        if !confirmed.isEmpty {
            brightnessValues.merge(confirmed) { _, new in new }
            brightnessAvailable = true
        }
        guard announce else { return }
        if confirmed.count == targets.count, !confirmed.isEmpty {
            showLevel(LevelHUD(.brightness, value))
        } else {
            feedback("exclamationmark.triangle", "Яркость не подтверждена", "Проверьте подключение дисплеев")
        }
        readBrightness()
    }

    private func applyBrightness(_ values: [CGDirectDisplayID: Double]) {
        guard betterDisplay.isAvailable else {
            brightnessAvailable = false
            return
        }
        brightnessValues.merge(values) { _, new in new }
        let targets = brightnessTargets
        let known = targets.compactMap { brightnessValues[$0.id] }
        brightnessAvailable = !known.isEmpty
        guard !known.isEmpty else { return }
        brightness = known.reduce(0, +) / Double(known.count)
    }

    /// External OSD events update the slider. Echoes of Notch's own writes are
    /// consumed by the suppressor and stay silent.
    func receive(osd: OsdNotification) {
        if !betterDisplay.isAvailable {
            betterDisplay = .available
        }
        let externalHUD = self.externalHUD || hudSession.shouldManage || hudSession.active
        guard let hud = LevelHUD(osd: osd) else { return }
        guard hud.kind == .brightness, !hud.locked else {
            if externalHUD { showLevel(hud) }
            return
        }
        let displayID = osd.scopedDisplayID
        let suppressed = echoSuppressor.suppresses(displayID: displayID, target: osd.controlTarget)
        if let value = hud.level {
            if let displayID {
                brightnessValues[displayID] = value
            } else if allDisplays {
                for display in displays { brightnessValues[display.id] = value }
            } else if let selectedDisplayID {
                brightnessValues[selectedDisplayID] = value
            }
            applyBrightness([:])
        }
        if externalHUD && !suppressed { showLevel(hud) }
    }
}
