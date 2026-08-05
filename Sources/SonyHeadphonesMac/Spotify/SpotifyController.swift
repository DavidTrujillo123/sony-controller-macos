import Foundation

/// Polls Spotify's playback state and forwards playback commands to it.
/// Independent of the Sony headphones — it just controls whatever Spotify
/// is doing, same as any other menu bar Spotify widget.
///
/// Every read and write is an Apple Event, which is far too expensive to
/// fire at the rate a moving progress bar would need. So the controller
/// polls at a modest rate and covers the gaps two ways: the track position
/// is a clock, so it's advanced locally between polls (`tick`), and a
/// command's expected result is applied immediately rather than waited for
/// (`sendCommand`). Polls then correct any drift.
@MainActor
final class SpotifyController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPlaying = false
    @Published private(set) var trackName: String?
    @Published private(set) var artistName: String?
    @Published private(set) var albumName: String?
    /// Seconds into the current track. Advanced locally between polls, so
    /// it moves smoothly rather than jumping once per poll.
    @Published private(set) var position: Double = 0
    /// Length of the current track in seconds, `nil` when unknown.
    @Published private(set) var duration: Double?

    private let client: SpotifyClient
    private let refreshIntervalNanoseconds: UInt64
    private let idleRefreshIntervalNanoseconds: UInt64
    private let tickIntervalNanoseconds: UInt64
    private let commandSettleDelayNanoseconds: UInt64
    private var refreshTask: Task<Void, Never>?
    /// Whether the menu is actually on screen. Nobody is looking at the
    /// track name while the menu is closed, so polling drops to a slow
    /// keep-warm rate instead of firing an Apple Event every couple of
    /// seconds for the entire time the app is running.
    private var isMenuVisible = false

    init(
        client: SpotifyClient,
        // Roughly a track-change's worth of staleness at worst, and paired
        // with the optimistic updates in `sendCommand` it's never what the
        // user waits on after tapping something.
        refreshIntervalNanoseconds: UInt64 = 1_000_000_000,
        idleRefreshIntervalNanoseconds: UInt64 = 15_000_000_000,
        positionTickIntervalNanoseconds: UInt64 = 250_000_000,
        // Spotify doesn't reflect a command instantly — polling straight
        // away tends to read back the pre-command state and undo the
        // optimistic update for one frame.
        commandSettleDelayNanoseconds: UInt64 = 200_000_000
    ) {
        self.client = client
        self.refreshIntervalNanoseconds = refreshIntervalNanoseconds
        self.idleRefreshIntervalNanoseconds = idleRefreshIntervalNanoseconds
        // The tick is the loop's actual granularity, so it can't be coarser
        // than the poll interval it has to schedule — otherwise a caller
        // asking for frequent polls (tests, mainly) would silently get the
        // tick rate instead.
        self.tickIntervalNanoseconds = min(positionTickIntervalNanoseconds, max(refreshIntervalNanoseconds, 1))
        self.commandSettleDelayNanoseconds = commandSettleDelayNanoseconds
    }

    func start() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            var sinceLastPoll = UInt64.max // poll immediately on start
            while !Task.isCancelled {
                if sinceLastPoll >= self.currentRefreshIntervalNanoseconds {
                    await self.poll()
                    sinceLastPoll = 0
                }
                try? await Task.sleep(nanoseconds: self.tickIntervalNanoseconds)
                guard !Task.isCancelled else { return }
                sinceLastPoll += self.tickIntervalNanoseconds
                self.tick()
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    /// Called when the menu opens/closes. Purely an optimization — a missed
    /// call costs freshness, never correctness, since the idle rate still
    /// polls.
    func setMenuVisible(_ visible: Bool) {
        guard visible != isMenuVisible else { return }
        isMenuVisible = visible
        // Don't make the user wait out an idle-length sleep for the state
        // they just opened the menu to look at.
        if visible { refreshSoon() }
    }

    func playPause() {
        isPlaying.toggle()
        sendCommand { $0.playPause() }
    }

    func nextTrack() {
        // Where the next track starts is knowable even though its name
        // isn't — better than letting the bar keep counting up on a track
        // that's no longer playing.
        position = 0
        sendCommand { $0.nextTrack() }
    }

    func previousTrack() {
        position = 0
        sendCommand { $0.previousTrack() }
    }

    /// Jumps to `seconds` into the current track. Ignored when no track
    /// length is known, since there'd be nothing to seek within.
    func seek(to seconds: Double) {
        guard let duration else { return }
        let target = min(max(seconds, 0), duration)
        position = target
        sendCommand { $0.seek(toSeconds: target) }
    }

    private var currentRefreshIntervalNanoseconds: UInt64 {
        isMenuVisible ? refreshIntervalNanoseconds : idleRefreshIntervalNanoseconds
    }

    /// Runs the position forward between polls. Asking Spotify for
    /// `player position` often enough to look smooth would mean several
    /// Apple Events a second; once the position is known it's just a clock,
    /// so running it locally is both cheaper and smoother, and each poll
    /// re-anchors it.
    private func tick() {
        guard isRunning, isPlaying else { return }
        let advanced = position + Double(tickIntervalNanoseconds) / 1_000_000_000
        position = duration.map { min(advanced, $0) } ?? advanced
    }

    private func poll() async {
        let client = self.client
        let state = await Task.detached { client.fetchState() }.value
        apply(state)
    }

    private func apply(_ state: SpotifyPlaybackState?) {
        isRunning = state?.isRunning ?? false
        isPlaying = state?.isPlaying ?? false
        trackName = state?.trackName
        artistName = state?.artistName
        albumName = state?.albumName
        position = state?.position ?? 0
        duration = state?.duration
    }

    private func refreshSoon() {
        Task { [weak self] in await self?.poll() }
    }

    /// Sends a command and then re-polls to confirm it. The optimistic
    /// update the caller already applied is what makes the button feel
    /// instant — what made these controls feel sluggish wasn't the Apple
    /// Event itself (that's tens of milliseconds) but the UI showing stale
    /// state until the next scheduled poll came around.
    private func sendCommand(_ body: @escaping @Sendable (SpotifyClient) -> Void) {
        let client = self.client
        Task { [weak self] in
            await Task.detached { body(client) }.value
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.commandSettleDelayNanoseconds)
            await self.poll()
        }
    }
}
