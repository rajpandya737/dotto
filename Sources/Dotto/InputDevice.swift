import AVFoundation
import CoreAudio

struct InputDevice: Equatable, Sendable {
    let uid: String
    let name: String

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = property(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr,
              let result else { return nil }
        return result.takeRetainedValue() as String
    }

    /// Only called when the menu opens. Never enumerate hardware on the audio queue.
    static func available() -> [Self] {
        var address = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var ids = Array(repeating: AudioDeviceID(kAudioObjectUnknown),
                        count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        var streams = property(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
        return ids.compactMap { id -> Self? in
            var bytes: UInt32 = 0
            guard id != kAudioObjectUnknown,
                  AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Self(uid: uid, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A numeric ID can be reassigned after a disconnect. Resolve the saved UID on each hold.
    func resolve() throws -> AudioDeviceID {
        var address = Self.property(kAudioHardwarePropertyTranslateUIDToDevice)
        var key = uid as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        let status = withUnsafePointer(to: &key) {
            AudioObjectGetPropertyData(Self.system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        guard status == noErr, id != kAudioObjectUnknown else { throw MicError.unavailable }
        return id
    }

    /// Route only this engine, before reading the hardware format or attaching the tap.
    static func route(_ id: AudioDeviceID, to input: AVAudioInputNode) throws {
        guard id != kAudioObjectUnknown, let unit = input.audioUnit else { throw MicError.unavailable }
        var selected = id
        var size = UInt32(MemoryLayout.size(ofValue: id))
        let device = kAudioOutputUnitProperty_CurrentDevice
        let scope = kAudioUnitScope_Global
        var actual = AudioDeviceID(kAudioObjectUnknown)
        guard AudioUnitSetProperty(unit, device, scope, 0, &selected, size) == noErr,
              AudioUnitGetProperty(unit, device, scope, 0, &actual, &size) == noErr,
              actual == id else { throw MicError.unavailable }
    }
}
