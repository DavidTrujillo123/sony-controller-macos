import CoreAudio
import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeAudioVolumeControlling: AudioVolumeControlling {
    var volumesByDevice: [AudioDeviceID: Float] = [:]
    private(set) var setVolumeCalls: [(deviceID: AudioDeviceID, volume: Float)] = []
    private(set) var startObservingCallCount = 0
    private(set) var stopObservingCallCount = 0

    private var onChangeHandlers: [AudioDeviceID: (Float) -> Void] = [:]

    func volume(for deviceID: AudioDeviceID) -> Float? {
        volumesByDevice[deviceID]
    }

    func setVolume(_ volume: Float, for deviceID: AudioDeviceID) {
        setVolumeCalls.append((deviceID, volume))
        volumesByDevice[deviceID] = volume
    }

    func startObservingVolume(for deviceID: AudioDeviceID, onChange: @escaping (Float) -> Void) {
        startObservingCallCount += 1
        onChangeHandlers[deviceID] = onChange
    }

    func stopObservingVolume() {
        stopObservingCallCount += 1
        onChangeHandlers.removeAll()
    }

    func simulateExternalVolumeChange(_ volume: Float, for deviceID: AudioDeviceID) {
        volumesByDevice[deviceID] = volume
        onChangeHandlers[deviceID]?(volume)
    }
}
