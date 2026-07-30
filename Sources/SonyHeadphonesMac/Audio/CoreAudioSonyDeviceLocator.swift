import CoreAudio
import Foundation

/// Real device lookup backed by CoreAudio. Not unit tested directly — it
/// enumerates system audio devices, which isn't available/meaningful in the
/// test sandbox. Covered by `SonyDeviceMatcher` (the filtering logic it
/// delegates to) and by manual verification (see README).
///
/// Bluetooth headsets that support both A2DP (media) and HFP (calls) can
/// show up as two separate CoreAudio devices with the same name — one
/// output-only, one input+output at call quality. We prefer the one that
/// actually exposes output streams.
@MainActor
final class CoreAudioSonyDeviceLocator: SonyAudioDeviceLocating {
    func findSonyOutputDevice() -> AudioDeviceID? {
        for deviceID in allDeviceIDs() {
            guard let name = deviceName(for: deviceID),
                  SonyDeviceMatcher.isSupportedDevice(name: name),
                  hasOutputStreams(deviceID) else { continue }
            return deviceID
        }
        return nil
    }

    private func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }

        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs)
        guard status == noErr else { return [] }
        return deviceIDs
    }

    private func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &name) { pointer -> OSStatus in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, pointer)
        }
        guard status == noErr else { return nil }
        return name as String
    }

    private func hasOutputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard status == noErr else { return false }
        return dataSize > 0
    }
}
