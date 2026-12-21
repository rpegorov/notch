import Foundation
import Testing
@testable import Notch

// MARK: - Helpers

private func displayParameter(_ command: BrightnessCommand) -> String? {
    command.parameters["displayID"] ?? nil
}

private func brightnessParameter(_ command: BrightnessCommand) -> String? {
    command.parameters["brightness"] ?? nil
}

private func osd(displayID: Int?) -> OsdNotification {
    OsdNotification(displayID: displayID, systemIconID: 1, customSymbol: nil, text: nil,
                    controlTarget: "combinedBrightness", value: 0.5, maxValue: 1)
}

// MARK: - BetterDisplay JSON protocol

@Test func betterDisplayRequestCoding() throws {
    let request = IntegrationNotificationRequestData(
        uuid: "REQ-1",
        commands: ["get"],
        parameters: ["displayID": "42", "brightness": nil]
    )

    let data = try JSONEncoder().encode(request)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["uuid"] as? String == "REQ-1")
    #expect(object["commands"] as? [String] == ["get"])

    let parameters = try #require(object["parameters"] as? [String: Any])
    #expect(parameters["displayID"] as? String == "42")
    #expect(parameters["brightness"] is NSNull)

    let decoded = try JSONDecoder().decode(IntegrationNotificationRequestData.self, from: data)
    #expect(decoded == request)
}

@Test func betterDisplayResponseCoding() throws {
    let response = IntegrationNotificationResponseData(uuid: "REQ-1", result: true, payload: "0.420")
    let data = try JSONEncoder().encode(response)
    let decoded = try JSONDecoder().decode(IntegrationNotificationResponseData.self, from: data)
    #expect(decoded == response)

    let failure = try JSONDecoder().decode(IntegrationNotificationResponseData.self,
                                           from: Data(#"{"uuid":"REQ-2","result":false}"#.utf8))
    #expect(failure.uuid == "REQ-2")
    #expect(failure.result == false)
    #expect(failure.payload == nil)
}

@Test func osdNotificationCoding() throws {
    let osd = OsdNotification(displayID: 3, systemIconID: 1, customSymbol: "sun.max.fill",
                              text: nil, controlTarget: "combinedBrightness", value: 0.4, maxValue: 1)
    let data = try JSONEncoder().encode(osd)
    #expect(try JSONDecoder().decode(OsdNotification.self, from: data) == osd)

    // Unknown future fields must not break decoding.
    let future = Data(#"{"displayID":4,"controlTarget":"hardwareBrightness","value":40,"maxValue":100,"lock":false,"symbolFadeAfter":900}"#.utf8)
    let decoded = try JSONDecoder().decode(OsdNotification.self, from: future)
    #expect(decoded.displayID == 4)
    #expect(decoded.value == 40)
    #expect(decoded.maxValue == 100)
}

// MARK: - Correlation and fallback

@Test func responseHubCorrelatesByUUID() async {
    let hub = BetterDisplayResponseHub()
    let result: IntegrationNotificationResponseData? = await withCheckedContinuation { continuation in
        hub.register("REQ-A", continuation)
        #expect(hub.count == 1)

        // A response for another request must not resolve this one.
        #expect(hub.resolve(IntegrationNotificationResponseData(uuid: "REQ-B", result: true, payload: nil)) == false)
        #expect(hub.count == 1)

        // A response without a UUID cannot be correlated.
        #expect(hub.resolve(IntegrationNotificationResponseData(uuid: nil, result: true, payload: nil)) == false)

        #expect(hub.resolve(IntegrationNotificationResponseData(uuid: "REQ-A", result: true, payload: "0.5")) == true)
        #expect(hub.count == 0)
    }
    #expect(result?.uuid == "REQ-A")
    #expect(result?.payload == "0.5")

    // A late duplicate response is ignored instead of resuming twice.
    #expect(hub.resolve(IntegrationNotificationResponseData(uuid: "REQ-A", result: true, payload: nil)) == false)
}

@Test func responseHubTimeoutFallsBack() async {
    let hub = BetterDisplayResponseHub()
    let result: IntegrationNotificationResponseData? = await withCheckedContinuation { continuation in
        hub.register("REQ-T", continuation)
        #expect(hub.expire("missing") == false)
        #expect(hub.expire("REQ-T") == true)
        #expect(hub.expire("REQ-T") == false)
    }
    #expect(result == nil)
    #expect(hub.count == 0)
}

@Test func betterDisplayAvailabilityIsCalmWhenMissing() {
    #expect(BetterDisplayAvailability.evaluate(isRunning: false, reply: nil)
            == .unavailable("BetterDisplay не запущен"))
    #expect(BetterDisplayAvailability.evaluate(isRunning: true, reply: nil)
            == .unavailable("BetterDisplay не отвечает"))

    // result:false is a command or license outcome, not a transport failure.
    let rejected = IntegrationNotificationResponseData(uuid: "REQ", result: false, payload: "proRequired")
    #expect(BetterDisplayAvailability.evaluate(isRunning: true, reply: rejected) == .available)
    #expect(BetterDisplayAvailability.evaluate(isRunning: true, reply: rejected).detail == "BetterDisplay подключён")
}

// MARK: - Command planning

@Test func brightnessCommandsAreScopedPerDisplay() {
    let single = BrightnessPlanner.commands(displayIDs: [7], value: 0.4)
    #expect(single.count == 1)
    #expect(single[0].commands == ["set"])
    #expect(displayParameter(single[0]) == "7")
    #expect(brightnessParameter(single[0]) == "0.400")

    let grouped = BrightnessPlanner.commands(displayIDs: [1, 2], value: 1.7)
    #expect(grouped.count == 2)
    #expect(grouped.map(displayParameter) == ["1", "2"])
    #expect(grouped.allSatisfy { brightnessParameter($0) == "1.000" })

    let read = BrightnessPlanner.commands(displayIDs: [3], value: nil)
    #expect(read.count == 1)
    #expect(read[0].commands == ["get"])
    #expect(displayParameter(read[0]) == "3")
    #expect(read[0].parameters.keys.contains("brightness"))
    #expect(brightnessParameter(read[0]) == nil)

    // Duplicate displays produce one request each, negative values clamp to 0.
    let deduped = BrightnessPlanner.commands(displayIDs: [4, 4], value: -2)
    #expect(deduped.count == 1)
    #expect(brightnessParameter(deduped[0]) == "0.000")
}

@Test func brightnessPayloadParsing() {
    #expect(BetterDisplayPayload.brightness(from: "0.42") == 0.42)
    #expect(BetterDisplayPayload.brightness(from: " 0.7 \n") == 0.7)
    #expect(BetterDisplayPayload.brightness(from: "n/a") == nil)
    #expect(BetterDisplayPayload.brightness(from: nil) == nil)
    #expect(BetterDisplayPayload.brightness(from: "1.8") == 1)

    let percent = BetterDisplayPayload.brightness(from: "35%")
    #expect(percent != nil)
    if let percent { #expect(abs(percent - 0.35) < 0.0001) }
}

@Test func brightnessParsingRejectsNonFiniteValues() {
    // NaN and infinities must never flow into Int(value.rounded()).
    #expect(BetterDisplayPayload.brightness(from: "nan") == nil)
    #expect(BetterDisplayPayload.brightness(from: "NaN") == nil)
    #expect(BetterDisplayPayload.brightness(from: "inf") == nil)
    #expect(BetterDisplayPayload.brightness(from: "-infinity") == nil)
    #expect(BetterDisplayPayload.brightness(from: "Infinity%") == nil)

    #expect(BetterDisplayPayload.fraction(value: .nan, maxValue: 1) == nil)
    #expect(BetterDisplayPayload.fraction(value: .infinity, maxValue: 1) == nil)
    #expect(BetterDisplayPayload.fraction(value: 0.5, maxValue: .infinity) == nil)
    #expect(BetterDisplayPayload.fraction(value: 0.5, maxValue: .nan) == nil)
    #expect(BetterDisplayPayload.fraction(value: 0.5, maxValue: 0) == nil)
    #expect(BetterDisplayPayload.fraction(value: nil, maxValue: 1) == nil)

    let half = BetterDisplayPayload.fraction(value: 40, maxValue: 100)
    #expect(half != nil)
    if let half { #expect(abs(half - 0.4) < 0.0001) }
}

@Test func osdDisplayIDRejectsOutOfRangeValues() {
    #expect(osd(displayID: 1).scopedDisplayID == 1)
    #expect(osd(displayID: 0).scopedDisplayID == 0)
    #expect(osd(displayID: -1).scopedDisplayID == nil)
    #expect(osd(displayID: Int.min).scopedDisplayID == nil)
    #expect(osd(displayID: Int.max).scopedDisplayID == nil)
    #expect(osd(displayID: nil).scopedDisplayID == nil)
}

// MARK: - Self-echo suppression

@Test func echoSuppressorSilencesOwnWritesOnly() {
    var suppressor = BrightnessEchoSuppressor()
    let start = Date(timeIntervalSince1970: 10_000)
    suppressor.note(displayIDs: [1, 2], at: start)

    // BetterDisplay may report a different brightness flavour for the same write.
    let ownEcho = suppressor.suppresses(displayID: 1, target: "combinedBrightness",
                                        at: start.addingTimeInterval(0.2))
    #expect(ownEcho)

    // An unrelated target must not consume a brightness entry.
    let otherTarget = suppressor.suppresses(displayID: 2, target: "volume",
                                            at: start.addingTimeInterval(0.3))
    #expect(!otherTarget)
    let secondOwnEcho = suppressor.suppresses(displayID: 2, target: "hardwareBrightness",
                                              at: start.addingTimeInterval(0.3))
    #expect(secondOwnEcho)

    // Each own write is consumed exactly once.
    let duplicateEcho = suppressor.suppresses(displayID: 1, target: nil,
                                              at: start.addingTimeInterval(0.4))
    #expect(!duplicateEcho)

    suppressor.note(displayIDs: [3], at: start.addingTimeInterval(1))
    let wrongDisplay = suppressor.suppresses(displayID: 4, target: "combinedBrightness",
                                             at: start.addingTimeInterval(1.1))
    #expect(!wrongDisplay)
    let expired = suppressor.suppresses(displayID: 3, target: "combinedBrightness",
                                        at: start.addingTimeInterval(10))
    #expect(!expired)
}

@Test func echoSuppressorHandlesMissingDisplay() {
    var suppressor = BrightnessEchoSuppressor()
    let start = Date(timeIntervalSince1970: 20_000)
    suppressor.note(displayIDs: [5], at: start)

    // An OSD without a display identifier still matches a recent own write.
    let unmatched = suppressor.suppresses(displayID: nil, target: "brightness",
                                          at: start.addingTimeInterval(0.5))
    #expect(unmatched)
    let alreadyConsumed = suppressor.suppresses(displayID: nil, target: "brightness",
                                                at: start.addingTimeInterval(0.6))
    #expect(!alreadyConsumed)
}

// MARK: - Fixed outputs

@Test func fixedOutputIsReadOnlyButMuteStaysAvailable() {
    let fixed = VolumeState(capability: VolumeCapability(value: 0.8, isSettable: false,
                                                         muted: false, isMuteSettable: true))
    #expect(fixed.isAvailable)
    #expect(fixed.isFixed)
    #expect(!fixed.isAdjustable)
    #expect(fixed.level == 0.8)
    #expect(fixed.percent == 80)
    #expect(fixed.canMute)
    #expect(!fixed.isMuted)

    let adjustable = VolumeState(capability: VolumeCapability(value: 0.3, isSettable: true,
                                                              muted: true, isMuteSettable: true))
    #expect(!adjustable.isFixed)
    #expect(adjustable.isAdjustable)
    #expect(adjustable.isMuted)
    #expect(adjustable.canMute)

    // No volume property at all is also read-only, so the UI never shows a
    // slider that cannot write anything.
    let missing = VolumeState()
    #expect(!missing.isAvailable)
    #expect(missing.isFixed)
    #expect(!missing.isAdjustable)
    #expect(!missing.canMute)
}

@Test @MainActor func modelExposesFixedStateBeforeStart() {
    let model = ControlsModel()
    #expect(model.isVolumeFixed)
    #expect(!model.isVolumeAdjustable)
    #expect(model.outputs.isEmpty)
    #expect(model.inputs.isEmpty)
    #expect(!model.volume.isAvailable)
    #expect(model.betterDisplay == .unknown)
}

@Test func coreAudioReportsRealVolumeStateWithoutMutation() {
    let engine = CoreAudioEngine()
    let devices = engine.devices()
    #expect(!devices.isEmpty)
    #expect(devices.allSatisfy { !$0.name.isEmpty && !$0.uid.isEmpty })
    #expect(devices.allSatisfy { $0.hasOutput || $0.hasInput })

    guard let output = engine.defaultDevice(input: false) else {
        Issue.record("No default output device is available")
        return
    }
    #expect(devices.contains { $0.id == output })

    // Read-only: the test never calls setVolume, setMuted or setDefaultDevice.
    let capability = engine.volumeCapability(for: output)
    if let value = capability.value {
        #expect((0...1).contains(value))
    }
}

@Test func levelHUDDecodesOSD() throws {
    func decode(_ json: String) throws -> LevelHUD? {
        LevelHUD(osd: try JSONDecoder().decode(OsdNotification.self, from: Data(json.utf8)))
    }
    #expect(try decode(#"{"systemIconID":3,"value":8,"maxValue":16}"#) == LevelHUD(.volume, 0.5))
    #expect(try decode(#"{"systemIconID":4,"controlTarget":"volume","value":1}"#) == LevelHUD(.mute, 0))
    #expect(try decode(#"{"controlTarget":"keyboardBrightness","value":0.25}"#) == LevelHUD(.keyboard, 0.25))
    #expect(try decode(#"{"controlTarget":"contrast","value":0.8}"#) == LevelHUD(.contrast, 0.8))
    #expect(try decode(#"{"systemIconID":1,"lock":true}"#) == LevelHUD(.brightness, nil, locked: true))
    #expect(try decode(#"{"systemIconID":1,"controlTarget":"hardwareBacklight","value":40,"maxValue":100}"#) == LevelHUD(.brightness, 0.4))
    #expect(try decode(#"{"systemIconID":3,"maxValue":0,"value":9}"#) == nil)
    #expect(try decode(#"{"controlTarget":"other","value":1}"#) == nil)
    #expect(LevelHUD(osd: osd(displayID: 1)) == LevelHUD(.brightness, 0.5))
}

@Test @MainActor func levelHUDBurstKeepsLatestAndRespectsHub() {
    let surface = Surface()
    surface.receive(LevelHUD(.volume, 0.12).activity)
    surface.receive(LevelHUD(.volume, 0.73).activity)
    let last = LevelHUD(.brightness, 0.5).activity
    surface.receive(last)
    #expect(surface.mode == .card(last))
    #expect(surface.history.pending.isEmpty)
    #expect(surface.history.history.count == 1)
    surface.open(.files)
    surface.receive(LevelHUD(.mute, 0).activity)
    #expect(surface.mode == .hub)
    #expect(surface.section == .files)
    #expect(surface.inlineHUD == LevelHUD(.mute, 0))
    surface.transition(.idle)
    #expect(surface.inlineHUD == nil)
}

@MainActor private final class HUDProvider {
    var values = ["osdShowBasic": "on", "osdIntegrationNotification": "off", "osdShowCustom": "on"]
    var writes = 0
    var unreachable = false
    var partial = false

    func request(_ commands: [String], _ parameters: [String: String?]) async -> IntegrationNotificationResponseData? {
        guard !unreachable else { return nil }
        if commands == ["set"] {
            writes += 1
            for (key, value) in parameters where !partial || key == "osdShowBasic" { values[key] = value }
        }
        return .init(uuid: nil, result: true, payload: parameters.keys.first.flatMap { values[$0] })
    }
}

@Test @MainActor func levelHUDSessionRestoresAfterQuitAndPartialFailure() async throws {
    let name = "NotchHUDTests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let provider = HUDProvider()
    let original = provider.values
    let session = HUDSession(defaults: defaults, request: provider.request)
    session.configure(true)
    while session.busy { await Task.yield() }
    #expect(provider.values["osdShowBasic"] == "off")
    #expect(provider.values["osdIntegrationNotification"] == "on")
    #expect(provider.values["osdShowCustom"] == "on")
    await session.shutdown()
    #expect(provider.values == original)

    let next = HUDSession(defaults: defaults, request: provider.request)
    provider.partial = true
    next.resume()
    while next.busy { await Task.yield() }
    #expect(provider.values == original)
    #expect(!next.needsRestore)
    let writes = provider.writes
    provider.unreachable = true
    next.resume()
    while next.busy { await Task.yield() }
    #expect(provider.writes == writes)
    #expect(next.message != nil)
}

@Test @MainActor func levelHUDSessionAutoCoordinatesAndRespectsExplicitOptOut() async throws {
    let name = "NotchHUDAutoTests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let provider = HUDProvider()
    let original = provider.values
    var transitions = 0
    let session = HUDSession(defaults: defaults, request: provider.request)
    session.onStateChange = { transitions += 1 }

    #expect(!session.enabled)
    #expect(!session.shouldManage)
    #expect(!session.active)

    session.setAutomatic(true)
    while session.busy { await Task.yield() }
    #expect(session.shouldManage)
    #expect(session.active)
    #expect(provider.values["osdShowBasic"] == "off")
    #expect(provider.values["osdIntegrationNotification"] == "on")
    #expect(transitions >= 1)

    session.markDisconnected()
    #expect(!session.active)

    session.setAutomatic(false)
    while session.busy { await Task.yield() }
    #expect(!session.shouldManage)
    #expect(!session.active)
    #expect(provider.values == original)
    #expect(!session.needsRestore)

    // Explicit opt-out prevents automatic takeover until re-enabled.
    session.configure(false)
    while session.busy { await Task.yield() }
    session.setAutomatic(true)
    while session.busy { await Task.yield() }
    #expect(!session.shouldManage)
    #expect(!session.active)
    #expect(provider.values == original)
}

@Test @MainActor func controlsModelShowsBrightnessOSDAndMarksBetterDisplayAvailable() {
    let model = ControlsModel()
    var received: [LevelHUD] = []
    model.showLevel = { received.append($0) }
    #expect(model.betterDisplay == .unknown)

    model.receive(osd: OsdNotification(
        displayID: 1,
        systemIconID: 1,
        customSymbol: nil,
        text: nil,
        controlTarget: "combinedBrightness",
        value: 32,
        maxValue: 64
    ))

    #expect(model.betterDisplay == .available)
    #expect(received == [LevelHUD(.brightness, 0.5)])
}
