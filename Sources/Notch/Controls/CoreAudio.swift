import AudioToolbox
import CoreAudio
import Foundation

/// A Core Audio device with the data the compact Controls panel needs.
struct AudioDevice: Identifiable, Equatable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    let hasOutput: Bool
    let hasInput: Bool

    var symbol: String {
        switch transport {
        case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "waveform"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
             kAudioDeviceTransportTypeThunderbolt: "display"
        case kAudioDeviceTransportTypeUSB: hasInput && !hasOutput ? "mic" : "cable.connector"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
             kAudioDeviceTransportTypeAutoAggregate: "square.stack.3d.up"
        default: hasOutput ? "hifispeaker.fill" : "mic.fill"
        }
    }
}

/// Actual Core Audio capabilities of one output device. A fixed device (HDMI,
/// DisplayPort, S/PDIF) reports `isFixed` instead of a settable volume.
struct VolumeCapability: Equatable, Sendable {
    var value: Double?
    var isSettable: Bool
    var muted: Bool?
    var isMuteSettable: Bool

    static let none = VolumeCapability(value: nil, isSettable: false, muted: nil, isMuteSettable: false)

    var hasVolume: Bool { value != nil }
    var isFixed: Bool { value != nil && !isSettable }
}

/// A property change reported by the Core Audio listener blocks.
enum AudioChange: Sendable {
    case defaultOutput
    case defaultInput
    case deviceList
    case outputVolume
    case outputMute
}

/// Thin synchronous wrapper over the Core Audio object API. Reads and writes are
/// real hardware reads and writes; unit tests only use the read paths.
final class CoreAudioEngine: @unchecked Sendable {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let queue = DispatchQueue(label: "pro.craftzman.notch.controls.audio")
    private var systemListeners: [Listener] = []
    private var outputListeners: [Listener] = []
    private var changeHandler: (@Sendable (AudioChange) -> Void)?

    private struct Listener {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    // MARK: Devices

    func devices() -> [AudioDevice] {
        deviceIDs().compactMap { id in
            let outputChannels = channelCount(id, scope: kAudioDevicePropertyScopeOutput)
            let inputChannels = channelCount(id, scope: kAudioDevicePropertyScopeInput)
            guard outputChannels > 0 || inputChannels > 0 else { return nil }
            let name = text(id, kAudioObjectPropertyName) ?? ""
            let uid = text(id, kAudioDevicePropertyDeviceUID) ?? ""
            return AudioDevice(
                id: id,
                uid: uid.isEmpty ? String(id) : uid,
                name: name.isEmpty ? "Устройство \(id)" : name,
                transport: uint32(id, kAudioDevicePropertyTransportType) ?? 0,
                hasOutput: outputChannels > 0,
                hasInput: inputChannels > 0
            )
        }
    }

    func defaultDevice(input: Bool) -> AudioDeviceID? {
        var address = address(input ? kAudioHardwarePropertyDefaultInputDevice
                                  : kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    /// Switches the system default device and returns the default that Core
    /// Audio reports afterwards, which is the read-back verification.
    @discardableResult
    func setDefaultDevice(_ device: AudioDeviceID, input: Bool) -> AudioDeviceID? {
        var address = address(input ? kAudioHardwarePropertyDefaultInputDevice
                                  : kAudioHardwarePropertyDefaultOutputDevice)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(system, &address),
              AudioObjectIsPropertySettable(system, &address, &settable) == noErr,
              settable.boolValue else { return nil }
        var value = device
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectSetPropertyData(system, &address, 0, nil, size, &value) == noErr else { return nil }
        return defaultDevice(input: input)
    }

    // MARK: Volume and mute

    func volumeCapability(for device: AudioDeviceID) -> VolumeCapability {
        let mute = muteCapability(for: device)
        guard let (address, settable) = preferredVolumeAddress(device),
              let raw = scalar(device, address) else {
            return VolumeCapability(value: nil, isSettable: false,
                                    muted: mute.value, isMuteSettable: mute.settable)
        }
        return VolumeCapability(value: Double(raw), isSettable: settable,
                                muted: mute.value, isMuteSettable: mute.settable)
    }

    /// Writes the hardware volume and reads the actual value back.
    @discardableResult
    func setVolume(_ level: Double, for device: AudioDeviceID) -> VolumeCapability {
        guard let (primary, settable) = preferredVolumeAddress(device), settable else {
            return volumeCapability(for: device)
        }
        let clamped = Float32(min(max(level, 0), 1))
        writeScalar(device, primary, clamped)
        if primary.mElement != kAudioObjectPropertyElementMain {
            for channel in [AudioObjectPropertyElement(1), AudioObjectPropertyElement(2)] {
                let address = address(kAudioDevicePropertyVolumeScalar,
                                      scope: kAudioDevicePropertyScopeOutput, element: channel)
                if isSettable(device, address) { writeScalar(device, address, clamped) }
            }
        }
        return volumeCapability(for: device)
    }

    /// Writes the hardware mute state and reads the actual value back.
    @discardableResult
    func setMuted(_ muted: Bool, for device: AudioDeviceID) -> VolumeCapability {
        let value = UInt32(muted ? 1 : 0)
        for address in muteAddresses(device) where isSettable(device, address) {
            var writable = address
            var raw = value
            _ = AudioObjectSetPropertyData(device, &writable, 0, nil,
                                           UInt32(MemoryLayout<UInt32>.size), &raw)
        }
        return volumeCapability(for: device)
    }

    // MARK: Listeners

    func start(handler: @escaping @Sendable (AudioChange) -> Void) {
        queue.sync {
            guard systemListeners.isEmpty else { return }
            changeHandler = handler
            add(system, address(kAudioHardwarePropertyDefaultOutputDevice), .defaultOutput, to: &systemListeners)
            add(system, address(kAudioHardwarePropertyDefaultInputDevice), .defaultInput, to: &systemListeners)
            add(system, address(kAudioHardwarePropertyDevices), .deviceList, to: &systemListeners)
        }
    }

    /// Binds volume and mute listeners to the active default output device.
    /// Re-binds on every system change so properties that appeared later are
    /// picked up as well.
    func bindOutput(_ device: AudioDeviceID) {
        queue.sync {
            remove(&outputListeners)
            guard device != 0, changeHandler != nil else { return }
            for address in volumeAddresses(device) {
                add(device, address, .outputVolume, to: &outputListeners)
            }
            for address in muteAddresses(device) {
                add(device, address, .outputMute, to: &outputListeners)
            }
        }
    }

    func stop() {
        queue.sync {
            remove(&outputListeners)
            remove(&systemListeners)
            changeHandler = nil
        }
    }

    private func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress,
                     _ change: AudioChange, to listeners: inout [Listener]) {
        guard let changeHandler else { return }
        var writable = address
        guard AudioObjectHasProperty(object, &writable) else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in changeHandler(change) }
        guard AudioObjectAddPropertyListenerBlock(object, &writable, queue, block) == noErr else { return }
        listeners.append(Listener(object: object, address: writable, block: block))
    }

    private func remove(_ listeners: inout [Listener]) {
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, queue, listener.block)
        }
        listeners.removeAll()
    }

    // MARK: Property helpers

    private func deviceIDs() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioDeviceID>.size) else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let status: OSStatus = ids.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &size, base)
        }
        guard status == noErr else { return [] }
        return ids.filter { $0 != 0 }
    }

    private func address(_ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                         element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func hasProperty(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var writable = address
        return AudioObjectHasProperty(device, &writable)
    }

    private func isSettable(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var writable = address
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &writable),
              AudioObjectIsPropertySettable(device, &writable, &settable) == noErr else { return false }
        return settable.boolValue
    }

    private func scalar(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Float32? {
        var writable = address
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &writable, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func writeScalar(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Float32) {
        var writable = address
        var raw = value
        _ = AudioObjectSetPropertyData(device, &writable, 0, nil, UInt32(MemoryLayout<Float32>.size), &raw)
    }

    private func uint32(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func text(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private func channelCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        guard AudioObjectHasProperty(device, &address) else { return 0 }
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                      alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func volumeAddresses(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var addresses = [address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                 scope: kAudioDevicePropertyScopeOutput)]
        addresses.append(address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput))
        for channel in [AudioObjectPropertyElement(1), AudioObjectPropertyElement(2)] {
            addresses.append(address(kAudioDevicePropertyVolumeScalar,
                                     scope: kAudioDevicePropertyScopeOutput, element: channel))
        }
        return addresses.filter { hasProperty(device, $0) }
    }

    private func preferredVolumeAddress(_ device: AudioDeviceID) -> (AudioObjectPropertyAddress, Bool)? {
        let addresses = volumeAddresses(device)
        if let settable = addresses.first(where: { isSettable(device, $0) }) { return (settable, true) }
        if let readable = addresses.first { return (readable, false) }
        return nil
    }

    private func muteAddresses(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var addresses = [address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)]
        for channel in [AudioObjectPropertyElement(1), AudioObjectPropertyElement(2)] {
            addresses.append(address(kAudioDevicePropertyMute,
                                     scope: kAudioDevicePropertyScopeOutput, element: channel))
        }
        return addresses.filter { hasProperty(device, $0) }
    }

    private func muteCapability(for device: AudioDeviceID) -> (value: Bool?, settable: Bool) {
        let addresses = muteAddresses(device)
        var value: Bool?
        for address in addresses {
            var writable = address
            var raw: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &writable, 0, nil, &size, &raw) == noErr {
                value = raw != 0
                break
            }
        }
        return (value, addresses.contains { isSettable(device, $0) })
    }
}
