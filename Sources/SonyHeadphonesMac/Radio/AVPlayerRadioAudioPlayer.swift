import AVFoundation

/// Plays a station's stream URL through the system's default audio output
/// (whatever that is — the Sony headphones if they're the active output,
/// same as any other app's audio) using `AVPlayer`.
final class AVPlayerRadioAudioPlayer: RadioAudioPlaying {
    private var player: AVPlayer?

    func play(url: URL) {
        player = AVPlayer(url: url)
        player?.play()
    }

    func stop() {
        player?.pause()
        player = nil
    }
}
