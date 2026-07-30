import SwiftUI

/// "Radio" section: plays a random internet radio station (via the free
/// Radio Browser API), with previous/next to browse and a play/pause
/// toggle. Independent of the Sony headphone connection — it just plays
/// through whatever the system's current audio output is.
struct RadioControlView: View {
    @ObservedObject var radioController: RadioController

    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Radio")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if radioController.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                if let station = radioController.currentStation {
                    Text(station.name)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(station.country)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if radioController.errorMessage != nil {
                    Text(t("Couldn't load a station — try again", "No se pudo cargar una radio — inténtalo de nuevo", appLanguage))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(t("Tap play to start", "Toca reproducir para empezar", appLanguage))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 20) {
                Spacer()
                Button {
                    radioController.previous()
                } label: {
                    Image(systemName: "backward.fill")
                }
                .disabled(!radioController.canGoBack)

                Button {
                    radioController.togglePlayPause()
                } label: {
                    Image(systemName: radioController.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16))
                }
                .disabled(radioController.isLoading)

                Button {
                    radioController.next()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .disabled(radioController.isLoading)
                Spacer()
            }
            .buttonStyle(.plain)
        }
    }
}

#Preview {
    RadioControlView(radioController: RadioController(provider: PreviewRadioStationProvider(), player: PreviewRadioAudioPlayer()))
        .padding()
        .frame(width: 220)
}

private struct PreviewRadioStationProvider: RadioStationProviding {
    func fetchRandomStation() async throws -> RadioStation {
        RadioStation(id: "1", name: "Radio GÖD", country: "Austria", streamURL: URL(string: "https://example.com/stream")!)
    }
}

private final class PreviewRadioAudioPlayer: RadioAudioPlaying {
    func play(url: URL) {}
    func stop() {}
}
