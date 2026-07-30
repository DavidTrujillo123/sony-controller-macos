import SwiftUI

/// "Spotify" section: shows the current track and basic playback controls
/// when the Spotify desktop app is running. Independent of the Sony
/// headphones — controls whatever Spotify is doing, same as any other
/// audio.
struct SpotifyControlView: View {
    @ObservedObject var spotifyController: SpotifyController

    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english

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
                }
                .frame(maxWidth: .infinity, alignment: .leading)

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
    }
}

#Preview {
    SpotifyControlView(spotifyController: SpotifyController(client: PreviewSpotifyClient()))
        .padding()
        .frame(width: 220)
}

private struct PreviewSpotifyClient: SpotifyClient {
    func fetchState() -> SpotifyPlaybackState? {
        SpotifyPlaybackState(isRunning: true, isPlaying: true, trackName: "Some Song", artistName: "Some Artist")
    }
    func playPause() {}
    func nextTrack() {}
    func previousTrack() {}
}
