import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeRadioAudioPlaying: RadioAudioPlaying {
    private(set) var playedURLs: [URL] = []
    private(set) var stopCallCount = 0

    func play(url: URL) {
        playedURLs.append(url)
    }

    func stop() {
        stopCallCount += 1
    }
}
