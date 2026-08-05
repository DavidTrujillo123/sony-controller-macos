import Foundation
@testable import SonyHeadphonesMac

/// Not MainActor-isolated — matches `SpotifyClient`'s real contract
/// (`SpotifyController` calls it from a detached `Task`). Backed by a lock
/// since it's genuinely touched from multiple threads in tests (the
/// controller's detached calls vs. the test method's own assertions).
final class FakeSpotifyClient: SpotifyClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _state: SpotifyPlaybackState = .notRunning
    private var _playPauseCallCount = 0
    private var _nextTrackCallCount = 0
    private var _previousTrackCallCount = 0
    private var _seekTargets: [Double] = []
    private var _fetchStateCallCount = 0

    var state: SpotifyPlaybackState {
        get { lock.withLock { _state } }
        set { lock.withLock { _state = newValue } }
    }

    var playPauseCallCount: Int { lock.withLock { _playPauseCallCount } }
    var nextTrackCallCount: Int { lock.withLock { _nextTrackCallCount } }
    var previousTrackCallCount: Int { lock.withLock { _previousTrackCallCount } }
    var seekTargets: [Double] { lock.withLock { _seekTargets } }
    var fetchStateCallCount: Int { lock.withLock { _fetchStateCallCount } }

    func fetchState() -> SpotifyPlaybackState? {
        lock.withLock {
            _fetchStateCallCount += 1
            return _state
        }
    }

    func playPause() {
        lock.withLock { _playPauseCallCount += 1 }
    }

    func nextTrack() {
        lock.withLock { _nextTrackCallCount += 1 }
    }

    func previousTrack() {
        lock.withLock { _previousTrackCallCount += 1 }
    }

    func seek(toSeconds seconds: Double) {
        lock.withLock { _seekTargets.append(seconds) }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
