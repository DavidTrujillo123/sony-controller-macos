import AudioToolbox
import CoreAudio
import Foundation

/// Real volume control backed by CoreAudio's "virtual master volume" —
/// the same aggregate property System Settings and the volume keys use,
/// which works even for devices without a single hardware "main" channel
/// (most Bluetooth headsets included). Not unit tested directly — it talks
/// to the system's audio HAL, which isn't available in the test sandbox.
/// Covered by manual verification (see README).
@MainActor
final class CoreAudioVolumeService: AudioVolumeControlling {
    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var observedDeviceID: AudioDeviceID?

    func volume(for deviceID: AudioDeviceID) -> Float? {
        guard hasVolumeControl(deviceID) else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioHardwareServiceGetPropertyData(deviceID, &Self.volumeAddress, 0, nil, &size, &volume)
        guard status == noErr else { return nil }
        return volume
    }

    func setVolume(_ volume: Float, for deviceID: AudioDeviceID) {
        guard hasVolumeControl(deviceID) else { return }
        var newVolume = min(1, max(0, volume))
        let size = UInt32(MemoryLayout<Float32>.size)
        AudioHardwareServiceSetPropertyData(deviceID, &Self.volumeAddress, 0, nil, size, &newVolume)
    }

    func startObservingVolume(for deviceID: AudioDeviceID, onChange: @escaping (Float) -> Void) {
        stopObservingVolume()

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, let deviceID = self.observedDeviceID, let volume = self.volume(for: deviceID) else { return }
            onChange(volume)
        }
        observedDeviceID = deviceID
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(deviceID, &Self.volumeAddress, DispatchQueue.main, block)
    }

    func stopObservingVolume() {
        guard let deviceID = observedDeviceID, let block = listenerBlock else { return }
        AudioObjectRemovePropertyListenerBlock(deviceID, &Self.volumeAddress, DispatchQueue.main, block)
        observedDeviceID = nil
        listenerBlock = nil
    }

    private func hasVolumeControl(_ deviceID: AudioDeviceID) -> Bool {
        AudioHardwareServiceHasProperty(deviceID, &Self.volumeAddress)
    }
}
