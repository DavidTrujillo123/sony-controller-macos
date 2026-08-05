import SwiftUI

/// "Spotify" section: shows the current track, how far into it playback is,
/// and basic playback controls when the Spotify desktop app is running.
/// Independent of the Sony headphones — controls whatever Spotify is doing,
/// same as any other audio.
struct SpotifyControlView: View {
    @ObservedObject var spotifyController: SpotifyController

    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english
    /// Where the user's finger currently is on the progress bar. While
    /// dragging, this — not the controller — drives the slider, so the
    /// thumb doesn't fight the position ticking forward underneath it, and
    /// only the released value is sent to Spotify (one seek per drag
    /// instead of one per pixel).
    @State private var scrubPosition: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Spotify")
                .font(.caption)
                .foregroundStyle(.secondary)

            if spotifyController.isRunning {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spotifyController.trackName ?? "—")
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(spotifyController.artistName ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let duration = spotifyController.duration, duration > 0 {
                    progressBar(duration: duration)
                }

                HStack(spacing: 20) {
                    Spacer()
                    Button {
                        spotifyController.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                    }

                    Button {
                        spotifyController.playPause()
                    } label: {
                        Image(systemName: spotifyController.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16))
                    }

                    Button {
                        spotifyController.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                    }
                    Spacer()
                }
                .buttonStyle(.plain)
            } else {
                Text(t("Spotify isn't open", "Spotify no está abierto", appLanguage))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { spotifyController.setMenuVisible(true) }
        .onDisappear { spotifyController.setMenuVisible(false) }
    }

    @ViewBuilder
    private func progressBar(duration: Double) -> some View {
        let displayedPosition = min(scrubPosition ?? spotifyController.position, duration)

        VStack(spacing: 1) {
            Slider(
                value: Binding(
                    get: { displayedPosition },
                    set: { scrubPosition = $0 }
                ),
                in: 0...duration,
                onEditingChanged: { isEditing in
                    guard !isEditing, let target = scrubPosition else { return }
                    spotifyController.seek(to: target)
                    scrubPosition = nil
                }
            )
            .controlSize(.mini)

            HStack {
                Text(timeLabel(displayedPosition))
                Spacer()
                Text(timeLabel(duration))
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(.secondary)
        }
    }

    /// `m:ss`, or `h:mm:ss` for the occasional hour-long podcast/DJ set.
    private func timeLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let (hours, minutes, remainder) = (total / 3600, (total % 3600) / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }
}

#Preview {
    SpotifyControlView(spotifyController: SpotifyController(client: PreviewSpotifyClient()))
        .padding()
        .frame(width: 220)
}

private struct PreviewSpotifyClient: SpotifyClient {
    func fetchState() -> SpotifyPlaybackState? {
        SpotifyPlaybackState(
            isRunning: true,
            isPlaying: true,
            trackName: "Some Song",
            artistName: "Some Artist",
            albumName: "Some Album",
            position: 42,
            duration: 214
        )
    }
    func playPause() {}
    func nextTrack() {}
    func previousTrack() {}
    func seek(toSeconds seconds: Double) {}
}
