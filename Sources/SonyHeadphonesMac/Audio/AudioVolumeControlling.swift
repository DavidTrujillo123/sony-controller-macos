import CoreAudio
import Foundation

/// Abstraction over reading/writing/observing a CoreAudio device's output
/// volume. Kept as a protocol so `VolumeController` is unit-testable with a
/// fake, without touching real audio hardware.
@MainActor
protocol AudioVolumeControlling: AnyObject {
    func volume(for deviceID: AudioDeviceID) -> Float?
    func setVolume(_ volume: Float, for deviceID: AudioDeviceID)
    func startObservingVolume(for deviceID: AudioDeviceID, onChange: @escaping (Float) -> Void)
    func stopObservingVolume()
}
