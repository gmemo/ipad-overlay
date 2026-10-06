import AppKit
import CoreAudio
import Foundation

// System-level audio control: output volume/mute and input (microphone) mute
// on the default devices. Works regardless of which app is in a call. Note:
// muting the mic here silences capture for every app, but call apps keep
// showing you as "unmuted" to other participants — the iPad UI labels it as a
// system-level kill switch for that reason.
//
// Output writes go through CoreAudio when the device honors them; Bluetooth
// absolute-volume devices (AirPods & co) return noErr but ignore the write,
// so those fall back to synthesized media keys — which need the same
// Accessibility permission the call shortcuts use. Reads use the virtual main
// volume, the only level that tracks Bluetooth devices.
final class SystemAudio {
    // Fired (on an arbitrary queue) whenever volume/mute changes or the
    // default device is swapped, including changes made on the Mac itself.
    var onChange: (() -> Void)?

    private let queue = DispatchQueue(label: "overlay.sysaudio")
    private var listeningOutput: AudioDeviceID = kAudioObjectUnknown
    private var listeningInput: AudioDeviceID = kAudioObjectUnknown
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var changeListener: AudioObjectPropertyListenerBlock?
    // Restore point for input devices without a mute control (volume fallback).
    private var savedInputVolume: Float = 0.75

    init() {
        let change: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.onChange?()
        }
        let device: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.rebindDeviceListeners()
            self?.onChange?()
        }
        changeListener = change
        deviceListener = device

        for selector in [kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            var addr = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &addr, queue, device)
        }
        rebindDeviceListeners()
    }

    // MARK: - Output

    var outputVolume: Float {
        get { readVolume(device: defaultDevice(input: false), scope: kAudioDevicePropertyScopeOutput) }
        set { writeVolume(newValue, device: defaultDevice(input: false), scope: kAudioDevicePropertyScopeOutput) }
    }

    var outputMuted: Bool {
        readMute(device: defaultDevice(input: false), scope: kAudioDevicePropertyScopeOutput) ?? false
    }

    func toggleOutputMute() {
        let device = defaultDevice(input: false)
        let before = readMute(device: device, scope: kAudioDevicePropertyScopeOutput) ?? false
        writeMute(!before, device: device, scope: kAudioDevicePropertyScopeOutput)
        if readMute(device: device, scope: kAudioDevicePropertyScopeOutput) == before {
            Self.postMediaKey(Self.keyMute)
        }
    }

    // Absolute target. Devices that honor CoreAudio writes get it directly;
    // Bluetooth absolute-volume devices get walked there with media-key ticks,
    // re-reading the (tracking) virtual main volume between ticks so latency
    // can't cause overshoot. A new target cancels the walk in progress.
    private var walkTask: Task<Void, Never>?

    func setOutputVolume(_ target: Float) {
        walkTask?.cancel()
        let clamped = min(max(target, 0), 1)
        let device = defaultDevice(input: false)
        writeVolume(clamped, device: device, scope: kAudioDevicePropertyScopeOutput)
        if abs(readVolume(device: device, scope: kAudioDevicePropertyScopeOutput) - clamped) <= 0.04 {
            return
        }
        walkTask = Task { [weak self] in
            for _ in 0..<20 {
                guard let self, !Task.isCancelled else { return }
                let current = self.readVolume(device: self.defaultDevice(input: false),
                                              scope: kAudioDevicePropertyScopeOutput)
                let diff = clamped - current
                if abs(diff) <= 1.0 / 32.0 { return }
                await MainActor.run {
                    Self.postMediaKey(diff > 0 ? Self.keySoundUp : Self.keySoundDown)
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    // One system volume tick (what a keyboard volume key does).
    func stepVolume(up: Bool) {
        let device = defaultDevice(input: false)
        let delta: Float = up ? 1.0 / 16.0 : -1.0 / 16.0
        let before = readVolume(device: device, scope: kAudioDevicePropertyScopeOutput)
        writeVolume(min(max(before + delta, 0), 1),
                    device: device, scope: kAudioDevicePropertyScopeOutput)
        let after = readVolume(device: device, scope: kAudioDevicePropertyScopeOutput)
        if abs(after - before) < 0.005 {
            Self.postMediaKey(up ? Self.keySoundUp : Self.keySoundDown)
        }
    }

    // MARK: - Input (microphone)

    var micMuted: Bool {
        let device = defaultDevice(input: true)
        if let muted = readMute(device: device, scope: kAudioDevicePropertyScopeInput) {
            return muted
        }
        return readVolume(device: device, scope: kAudioDevicePropertyScopeInput) <= 0.001
    }

    func setMicMuted(_ muted: Bool) {
        let device = defaultDevice(input: true)
        var addr = Self.address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeInput)
        if AudioObjectHasProperty(device, &addr) {
            writeMute(muted, device: device, scope: kAudioDevicePropertyScopeInput)
            return
        }
        // No mute control on this device — fall back to zeroing input gain.
        if muted {
            let current = readVolume(device: device, scope: kAudioDevicePropertyScopeInput)
            if current > 0.001 { savedInputVolume = current }
            writeVolume(0, device: device, scope: kAudioDevicePropertyScopeInput)
        } else {
            writeVolume(savedInputVolume, device: device, scope: kAudioDevicePropertyScopeInput)
        }
    }

    func toggleMicMute() {
        setMicMuted(!micMuted)
    }

    // True while any process has the default input device capturing. Call apps
    // keep the mic stream open for the whole call (even while soft-muted), so
    // this doubles as an "in a call" signal.
    var inputRunning: Bool {
        let device = defaultDevice(input: true)
        guard device != kAudioObjectUnknown else { return false }
        var addr = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr
        else { return false }
        return value != 0
    }

    // MARK: - Devices & listeners

    private func defaultDevice(input: Bool) -> AudioDeviceID {
        var addr = Self.address(input ? kAudioHardwarePropertyDefaultInputDevice
                                      : kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                   &addr, 0, nil, &size, &device)
        return device
    }

    private func rebindDeviceListeners() {
        guard let change = changeListener else { return }
        let output = defaultDevice(input: false)
        let input = defaultDevice(input: true)

        rebind(from: &listeningOutput, to: output, scope: kAudioDevicePropertyScopeOutput,
               listener: change)
        rebind(from: &listeningInput, to: input, scope: kAudioDevicePropertyScopeInput,
               listener: change)
    }

    private func rebind(from old: inout AudioDeviceID, to new: AudioDeviceID,
                        scope: AudioObjectPropertyScope,
                        listener: @escaping AudioObjectPropertyListenerBlock) {
        guard old != new else { return }
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute,
                         Self.virtualMainVolume] {
            for element in Self.elements {
                var addr = Self.address(selector, scope: scope, element: element)
                if old != kAudioObjectUnknown, AudioObjectHasProperty(old, &addr) {
                    AudioObjectRemovePropertyListenerBlock(old, &addr, queue, listener)
                }
                if new != kAudioObjectUnknown, AudioObjectHasProperty(new, &addr) {
                    AudioObjectAddPropertyListenerBlock(new, &addr, queue, listener)
                }
            }
        }
        old = new
    }

    // MARK: - Media keys (fallback when CoreAudio writes are ignored)

    static let keySoundUp: Int32 = 0    // NX_KEYTYPE_SOUND_UP
    static let keySoundDown: Int32 = 1  // NX_KEYTYPE_SOUND_DOWN
    static let keyMute: Int32 = 7       // NX_KEYTYPE_MUTE

    // Silently dropped by the system without the Accessibility permission.
    static func postMediaKey(_ key: Int32) {
        func event(down: Bool) -> NSEvent? {
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00),
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, subtype: 8,
                data1: Int((key << 16) | ((down ? 0xa : 0xb) << 8)), data2: -1)
        }
        event(down: true)?.cgEvent?.post(tap: .cghidEventTap)
        event(down: false)?.cgEvent?.post(tap: .cghidEventTap)
    }

    // MARK: - Property plumbing

    // The virtual main volume is the only read that tracks Bluetooth
    // absolute-volume devices.
    private static let virtualMainVolume =
        AudioObjectPropertySelector(0x766D_7663) // 'vmvc'

    // Main element first, then per-channel (devices without a master control).
    private static let elements: [AudioObjectPropertyElement] =
        [kAudioObjectPropertyElementMain, 1, 2]

    private func readVolume(device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float {
        guard device != kAudioObjectUnknown else { return 0 }
        if scope == kAudioDevicePropertyScopeOutput {
            var addr = Self.address(Self.virtualMainVolume, scope: scope)
            if AudioObjectHasProperty(device, &addr) {
                var value: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr {
                    return value
                }
            }
        }
        var values: [Float] = []
        for element in Self.elements {
            var addr = Self.address(kAudioDevicePropertyVolumeScalar, scope: scope, element: element)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr {
                values.append(value)
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Float(values.count)
    }

    private func writeVolume(_ volume: Float, device: AudioDeviceID,
                             scope: AudioObjectPropertyScope) {
        guard device != kAudioObjectUnknown else { return }
        var value = Float32(min(max(volume, 0), 1))
        let size = UInt32(MemoryLayout<Float32>.size)
        for element in Self.elements {
            var addr = Self.address(kAudioDevicePropertyVolumeScalar, scope: scope, element: element)
            var settable = DarwinBoolean(false)
            guard AudioObjectHasProperty(device, &addr),
                  AudioObjectIsPropertySettable(device, &addr, &settable) == noErr,
                  settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &addr, 0, nil, size, &value) == noErr,
               element == kAudioObjectPropertyElementMain {
                return
            }
        }
    }

    private func readMute(device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool? {
        guard device != kAudioObjectUnknown else { return nil }
        for element in Self.elements {
            var addr = Self.address(kAudioDevicePropertyMute, scope: scope, element: element)
            guard AudioObjectHasProperty(device, &addr) else { continue }
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr {
                return value != 0
            }
        }
        return nil
    }

    private func writeMute(_ muted: Bool, device: AudioDeviceID,
                           scope: AudioObjectPropertyScope) {
        guard device != kAudioObjectUnknown else { return }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        for element in Self.elements {
            var addr = Self.address(kAudioDevicePropertyMute, scope: scope, element: element)
            var settable = DarwinBoolean(false)
            guard AudioObjectHasProperty(device, &addr),
                  AudioObjectIsPropertySettable(device, &addr, &settable) == noErr,
                  settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &addr, 0, nil, size, &value) == noErr,
               element == kAudioObjectPropertyElementMain {
                return
            }
        }
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
}
