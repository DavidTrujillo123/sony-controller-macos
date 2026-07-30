import CoreAudio
import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeSonyAudioDeviceLocating: SonyAudioDeviceLocating {
    var resultsQueue: [AudioDeviceID?] = []
    private(set) var callCount = 0

    func findSonyOutputDevice() -> AudioDeviceID? {
        callCount += 1
        guard !resultsQueue.isEmpty else { return nil }
        return resultsQueue.removeFirst()
    }
}
