import Foundation

/// Drives the "Radio" section: fetches a random station, plays it, and
/// keeps a simple back/forward history so "previous" replays the last
/// station instead of fetching a new random one.
@MainActor
final class RadioController: ObservableObject {
    @Published private(set) var currentStation: RadioStation?
    @Published private(set) var isLoading = false
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?

    private let provider: RadioStationProviding
    private let player: RadioAudioPlaying

    private var history: [RadioStation] = []
    private var historyIndex = -1
    private var fetchTask: Task<Void, Never>?

    var canGoBack: Bool { historyIndex > 0 }

    init(provider: RadioStationProviding, player: RadioAudioPlaying) {
        self.provider = provider
        self.player = player
    }

    /// Fetches and plays a new random station, discarding any "forward"
    /// history past the current point (mirrors normal browser-history
    /// semantics: going back then picking a new "next" abandons the old
    /// forward branch).
    @discardableResult
    func next() -> Task<Void, Never> {
        fetchTask?.cancel()
        isLoading = true
        errorMessage = nil
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let station = try await self.provider.fetchRandomStation()
                guard !Task.isCancelled else { return }
                if self.historyIndex < self.history.count - 1 {
                    self.history.removeSubrange((self.historyIndex + 1)...)
                }
                self.history.append(station)
                self.historyIndex = self.history.count - 1
                self.play(station)
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = "No se pudo cargar una radio — inténtalo de nuevo"
            }
            self.isLoading = false
        }
        fetchTask = task
        return task
    }

    func previous() {
        guard canGoBack else { return }
        fetchTask?.cancel()
        isLoading = false
        errorMessage = nil
        historyIndex -= 1
        play(history[historyIndex])
    }

    func togglePlayPause() {
        if isPlaying {
            player.stop()
            isPlaying = false
        } else if let currentStation {
            play(currentStation)
        } else {
            next()
        }
    }

    private func play(_ station: RadioStation) {
        currentStation = station
        player.play(url: station.streamURL)
        isPlaying = true
    }
}
