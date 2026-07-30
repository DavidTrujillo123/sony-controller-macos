import Foundation

/// Abstracts stream playback so `RadioController` can be tested without
/// spinning up a real `AVPlayer`.
protocol RadioAudioPlaying: AnyObject {
    func play(url: URL)
    func stop()
}
