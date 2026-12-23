import CoreAudio
import Foundation

/// Where sound goes and which microphone suits it.
public struct AudioRoute: Sendable, Equatable {
    public var outputName: String
    public var isBluetoothOutput: Bool
    /// True when the output is loud enough in the room for the microphone to hear it.
    public var needsEchoCancellation: Bool
    /// The Mac's own microphone, used so Bluetooth headphones stay in their high-quality mode.
    public var preferredInput: AudioDeviceID?

    public static func current() -> AudioRoute {
        let output = device(kAudioHardwarePropertyDefaultOutputDevice)
        let transport = output.map { value(kAudioDevicePropertyTransportType, of: $0) } ?? 0
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        let source = output.map { value(kAudioDevicePropertyDataSource, of: $0, scope: kAudioDevicePropertyScopeOutput) } ?? 0
        let wiredHeadphones = source == 0x6864_706E  // 'hdpn'
        return AudioRoute(
            outputName: output.flatMap(name) ?? "Speakers",
            isBluetoothOutput: bluetooth,
            needsEchoCancellation: !bluetooth && !wiredHeadphones,
            preferredInput: bluetooth ? builtInMicrophone() : nil
        )
    }

    private static func builtInMicrophone() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { device in
            var streams = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var bytes: UInt32 = 0
            return AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &bytes) == noErr && bytes > 0
                && value(kAudioDevicePropertyTransportType, of: device) == kAudioDeviceTransportTypeBuiltIn
        }
    }

    private static func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        let id = value(selector, of: AudioObjectID(kAudioObjectSystemObject))
        return id == 0 ? nil : id
    }

    private static func value(
        _ selector: AudioObjectPropertySelector, of object: AudioObjectID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var result: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr ? result : 0
    }

    private static func name(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }
}
