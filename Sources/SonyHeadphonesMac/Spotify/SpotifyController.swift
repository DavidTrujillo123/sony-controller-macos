import Foundation

/// Polls Spotify's playback state periodically and forwards playback
/// commands to it. Independent of the Sony headphones — it just controls
/// whatever Spotify is doing, same as any other menu bar Spotify widget.
@MainActor
final class SpotifyController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPlaying = false
    @Published private(set) var trackName: String?
    @Published private(set) var artistName: String?

    private let client: SpotifyClient
    private let refreshIntervalNanoseconds: UInt64
    private var refreshTask: Task<Void, Never>?

    init(client: SpotifyClient, refreshIntervalNanoseconds: UInt64 = 3_000_000_000) {
        self.client = client
        self.refreshIntervalNanoseconds = refreshIntervalNanoseconds
    }

    func start() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(nanoseconds: self.refreshIntervalNanoseconds)
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func playPause() {
        let client = self.client
        Task.detached { client.playPause() }
    }

    func nextTrack() {
        let client = self.client
        Task.detached { client.nextTrack() }
    }

    func previousTrack() {
        let client = self.client
        Task.detached { client.previousTrack() }
    }

    private func refresh() async {
        let client = self.client
        let state = await Task.detached { client.fetchState() }.value
        isRunning = state?.isRunning ?? false
        isPlaying = state?.isPlaying ?? false
        trackName = state?.trackName
        artistName = state?.artistName
    }
}
