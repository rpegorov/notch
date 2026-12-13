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
    private let client = BetterDisplayClient()
    private var running = false
    private var screenObserver: NSObjectProtocol?
    private var probeTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var pendingBrightness: (value: Double, announce: Bool)?
    private var brightnessValues: [CGDirectDisplayID: Double] = [:]
    private var echoSuppressor = BrightnessEchoSuppressor()
    private var readGeneration = 0

    init() {}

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

    func start() {
        guard !running else { return }
        running = true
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
                    self.brightnessAvailable = false
                    self.readTask?.cancel()
                    self.readTask = nil
                    self.readGeneration += 1
                }
            }
        })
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
        probeTask?.cancel()
        probeTask = nil
        readTask?.cancel()
        readTask = nil
        readGeneration += 1
        writer?.cancel()
        writer = nil
        pendingBrightness = nil
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        client.stop()
        engine.stop()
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
        let symbol = volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        feedback(symbol, "Громкость", "\(volume.percent)%")
    }

    func previewVolume(_ level: Double) { setVolume(level, announce: false) }

    func commitVolume() {
        guard isVolumeAdjustable else { return }
        setVolume(volume.level, announce: true)
    }

    func setMuted(_ muted: Bool) {
        guard outputID != 0, volume.canMute else { return }
        volume = VolumeState(capability: engine.setMuted(muted, for: outputID))
        if volume.isMuted {
            feedback("speaker.slash.fill", "Звук выключен", outputName)
        } else {
            feedback("speaker.wave.2.fill", "Звук включён", outputName)
        }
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
        if betterDisplay.isAvailable {
            readBrightness()
        } else {
            brightnessAvailable = false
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
        brightnessAvailable = false
        guard BetterDisplayClient.isRunning() else {
            betterDisplay = .unavailable("BetterDisplay не запущен")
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
        }
    }

    func readBrightness() {
        guard betterDisplay.isAvailable else { return }
        let targets = brightnessTargets
        guard !targets.isEmpty else {
            brightnessAvailable = false
            return
        }
        readTask?.cancel()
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
        guard betterDisplay.isAvailable, brightnessAvailable else { return }
        scheduleBrightness(brightness, announce: true)
    }

    private func scheduleBrightness(_ raw: Double, announce: Bool) {
        guard betterDisplay.isAvailable else { return }
        let value = min(max(raw, 0), 1)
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
        let title = targets.count > 1 ? "Яркость всех экранов" : "Яркость"
        feedback("sun.max.fill", title, "\(Int((value * 100).rounded()))%")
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
    private func receive(osd: OsdNotification) {
        guard betterDisplay.isAvailable else { return }
        let isBrightness = osd.controlTarget.map { $0.lowercased().contains("brightness") }
            ?? (osd.systemIconID == 1)
        guard isBrightness else { return }
        let displayID = osd.scopedDisplayID
        let suppressed = echoSuppressor.suppresses(displayID: displayID, target: osd.controlTarget)
        if let value = fraction(of: osd) {
            if let displayID {
                brightnessValues[displayID] = value
            } else if allDisplays {
                for display in displays { brightnessValues[display.id] = value }
            } else if let selectedDisplayID {
                brightnessValues[selectedDisplayID] = value
            }
            applyBrightness([:])
        }
        guard !suppressed else { return }
        let symbol = osd.customSymbol ?? "sun.max.fill"
        let detail = fraction(of: osd).map { "\(Int(($0 * 100).rounded()))%" } ?? (osd.text ?? "")
        feedback(symbol, "Яркость", detail)
    }

    private func fraction(of osd: OsdNotification) -> Double? {
        BetterDisplayPayload.fraction(value: osd.value, maxValue: osd.maxValue)
    }
}
