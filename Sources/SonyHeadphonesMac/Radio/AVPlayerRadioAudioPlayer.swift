import AVFoundation

/// Plays a station's stream URL through the system's default audio output
/// (whatever that is — the Sony headphones if they're the active output,
/// same as any other app's audio) using `AVPlayer`.
///
/// Logs playback failures instead of failing silently — a broken/offline
/// stream (common with community-maintained radio directories) or a
/// blocked plain-`http://` connection (see `NSAppTransportSecurity` in
/// project.yml — many stations aren't HTTPS) would otherwise just produce
/// no sound with no indication why.
final class AVPlayerRadioAudioPlayer: RadioAudioPlaying {
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?

    func play(url: URL) {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        statusObservation = item.observe(\.status, options: [.new]) { item, _ in
            switch item.status {
            case .failed:
                print("[Radio] No se pudo reproducir \(url): \(item.error?.localizedDescription ?? "error desconocido")")
            case .readyToPlay:
                print("[Radio] Reproduciendo \(url)")
            case .unknown:
                break
            @unknown default:
                break
            }
        }
        player.play()
    }

    func stop() {
        statusObservation = nil
        player?.pause()
        player = nil
    }
}
