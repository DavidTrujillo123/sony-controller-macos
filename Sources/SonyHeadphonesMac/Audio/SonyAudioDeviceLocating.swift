import CoreAudio
import Foundation

/// Abstraction over "find the CoreAudio device for the connected Sony
/// headset". Kept as a protocol so `VolumeController` is unit-testable
/// with a fake, without touching CoreAudio.
@MainActor
protocol SonyAudioDeviceLocating: AnyObject {
    func findSonyOutputDevice() -> AudioDeviceID?
}
