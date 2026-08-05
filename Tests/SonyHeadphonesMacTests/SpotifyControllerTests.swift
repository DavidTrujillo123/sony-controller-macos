import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class SpotifyControllerTests: XCTestCase {
    /// Menu-visible by default: the idle rate exists to stop the app
    /// firing Apple Events while nobody's looking, and every test here is
    /// about what happens while someone is.
    private func makeController(
        client: FakeSpotifyClient,
        refreshIntervalNanoseconds: UInt64 = 10_000_000,
        idleRefreshIntervalNanoseconds: UInt64 = 10_000_000,
        positionTickIntervalNanoseconds: UInt64 = 250_000_000,
        commandSettleDelayNanoseconds: UInt64 = 5_000_000,
        menuVisible: Bool = true
    ) -> SpotifyController {
        let controller = SpotifyController(
            client: client,
            refreshIntervalNanoseconds: refreshIntervalNanoseconds,
            idleRefreshIntervalNanoseconds: idleRefreshIntervalNanoseconds,
            positionTickIntervalNanoseconds: positionTickIntervalNanoseconds,
            commandSettleDelayNanoseconds: commandSettleDelayNanoseconds
        )
        controller.setMenuVisible(menuVisible)
        return controller
    }

    private func playing(_ name: String, position: Double = 0, duration: Double? = nil) -> SpotifyPlaybackState {
        SpotifyPlaybackState(
            isRunning: true,
            isPlaying: true,
            trackName: name,
            artistName: "Artist",
            albumName: "Album",
            position: position,
            duration: duration
        )
    }

    func testStartPicksUpInitialStateQuickly() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 30, duration: 200)
        let controller = makeController(client: client)

        controller.start()
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertTrue(controller.isRunning)
        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(controller.trackName, "Song")
        XCTAssertEqual(controller.artistName, "Artist")
        XCTAssertEqual(controller.albumName, "Album")
        XCTAssertEqual(controller.duration, 200)
        XCTAssertGreaterThanOrEqual(controller.position, 30)
        controller.stop()
    }

    func testNotRunningIsReflectedWhenSpotifyIsClosed() async {
        let client = FakeSpotifyClient()
        client.state = .notRunning
        let controller = makeController(client: client)

        controller.start()
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertFalse(controller.isRunning)
        XCTAssertNil(controller.trackName)
        XCTAssertNil(controller.duration)
        controller.stop()
    }

    func testRefreshesPeriodicallyAndPicksUpTrackChanges() async {
        let client = FakeSpotifyClient()
        client.state = playing("First")
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 5_000_000,
            idleRefreshIntervalNanoseconds: 5_000_000
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(controller.trackName, "First")

        client.state = SpotifyPlaybackState(isRunning: true, isPlaying: false, trackName: "Second", artistName: "B")
        try? await Task.sleep(nanoseconds: 40_000_000)

        XCTAssertEqual(controller.trackName, "Second")
        XCTAssertFalse(controller.isPlaying)
        controller.stop()
    }

    func testStopHaltsFurtherRefreshes() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song")
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 5_000_000,
            idleRefreshIntervalNanoseconds: 5_000_000
        )
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(controller.isRunning)

        controller.stop()
        client.state = .notRunning
        try? await Task.sleep(nanoseconds: 40_000_000)

        // Still reflects the last state from before stop() — nothing polled it away.
        XCTAssertTrue(controller.isRunning)
    }

    func testPlayPauseNextPreviousForwardToClient() {
        let client = FakeSpotifyClient()
        let controller = makeController(client: client)

        controller.playPause()
        controller.nextTrack()
        controller.previousTrack()

        let expectation = XCTestExpectation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        XCTAssertEqual(client.playPauseCallCount, 1)
        XCTAssertEqual(client.nextTrackCallCount, 1)
        XCTAssertEqual(client.previousTrackCallCount, 1)
    }

    // MARK: - Responsiveness

    /// What made the controls feel sluggish wasn't the Apple Event — it
    /// was the button showing the old state until the next poll came
    /// around, which could be seconds later.
    func testPlayPauseFlipsTheIconImmediatelyWithoutWaitingForAPoll() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song")
        let controller = makeController(client: client, refreshIntervalNanoseconds: 10_000_000_000)
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(controller.isPlaying)

        controller.playPause()

        XCTAssertFalse(controller.isPlaying, "must not wait for a poll to reflect the tap")
        controller.stop()
    }

    func testACommandIsConfirmedByARefreshRatherThanLeftOptimistic() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song")
        // Long enough that only the command's own follow-up poll can
        // explain the state coming back.
        let controller = makeController(client: client, refreshIntervalNanoseconds: 10_000_000_000)
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)

        controller.playPause()
        XCTAssertFalse(controller.isPlaying)

        // Spotify (here, the fake) never actually paused — the follow-up
        // poll must correct the optimistic guess rather than leave the UI
        // lying about it.
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertTrue(controller.isPlaying)
        controller.stop()
    }

    func testSkippingResetsThePositionImmediately() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 120, duration: 200)
        let controller = makeController(client: client, refreshIntervalNanoseconds: 10_000_000_000)
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertGreaterThanOrEqual(controller.position, 120)

        controller.nextTrack()

        XCTAssertEqual(controller.position, 0)
        controller.stop()
    }

    // MARK: - Track position

    func testPositionAdvancesLocallyBetweenPolls() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 10, duration: 300)
        let controller = makeController(
            client: client,
            // One poll at the start, then nothing but local ticking.
            refreshIntervalNanoseconds: 10_000_000_000,
            positionTickIntervalNanoseconds: 5_000_000
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertGreaterThan(controller.position, 10, "the bar must move without re-asking Spotify each frame")
        XCTAssertLessThan(controller.position, 11, "and it must move at roughly real time")
        controller.stop()
    }

    func testPositionDoesNotAdvanceWhilePaused() async {
        let client = FakeSpotifyClient()
        client.state = SpotifyPlaybackState(
            isRunning: true, isPlaying: false, trackName: "Song", artistName: "A",
            position: 55, duration: 300
        )
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 10_000_000_000,
            positionTickIntervalNanoseconds: 5_000_000
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertEqual(controller.position, 55)
        controller.stop()
    }

    func testPositionNeverRunsPastTheTrackLength() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 99.98, duration: 100)
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 10_000_000_000,
            positionTickIntervalNanoseconds: 5_000_000
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertEqual(controller.position, 100)
        controller.stop()
    }

    func testPollReanchorsThePositionSoLocalDriftCannotAccumulate() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 10, duration: 300)
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 5_000_000,
            idleRefreshIntervalNanoseconds: 5_000_000,
            positionTickIntervalNanoseconds: 5_000_000
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        client.state = playing("Song", position: 200, duration: 300)
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertGreaterThanOrEqual(controller.position, 200)
        XCTAssertLessThan(controller.position, 201)
        controller.stop()
    }

    func testSeekClampsToTheTrackAndForwardsToClient() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song", position: 10, duration: 200)
        let controller = makeController(client: client, refreshIntervalNanoseconds: 10_000_000_000)
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)

        controller.seek(to: 150)
        XCTAssertEqual(controller.position, 150, "the bar must land where it was dropped, not a poll later")
        controller.seek(to: 9_999)
        controller.seek(to: -5)

        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(client.seekTargets, [150, 200, 0])
        controller.stop()
    }

    func testSeekIsIgnoredWhenTheTrackLengthIsUnknown() async {
        let client = FakeSpotifyClient()
        client.state = SpotifyPlaybackState(isRunning: true, isPlaying: true, trackName: "Live stream", artistName: "A")
        let controller = makeController(client: client, refreshIntervalNanoseconds: 10_000_000_000)
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)

        controller.seek(to: 30)
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertTrue(client.seekTargets.isEmpty)
        controller.stop()
    }

    // MARK: - Poll rate

    /// Nobody is reading the track name while the menu is closed, so the
    /// app shouldn't be sending Spotify an Apple Event every second for
    /// however many hours it's been running.
    func testPollsFarLessOftenWhileTheMenuIsClosed() async {
        let client = FakeSpotifyClient()
        client.state = playing("Song")
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 5_000_000,
            idleRefreshIntervalNanoseconds: 10_000_000_000,
            positionTickIntervalNanoseconds: 5_000_000,
            menuVisible: false
        )

        controller.start()
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertEqual(client.fetchStateCallCount, 1, "just the one poll on start")
        controller.stop()
    }

    func testOpeningTheMenuRefreshesRightAwayInsteadOfWaitingOutTheIdleInterval() async {
        let client = FakeSpotifyClient()
        client.state = playing("First")
        let controller = makeController(
            client: client,
            refreshIntervalNanoseconds: 5_000_000,
            idleRefreshIntervalNanoseconds: 10_000_000_000,
            positionTickIntervalNanoseconds: 5_000_000,
            menuVisible: false
        )
        controller.start()
        try? await Task.sleep(nanoseconds: 20_000_000)
        client.state = playing("Second")

        controller.setMenuVisible(true)
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(controller.trackName, "Second")
        controller.stop()
    }
}
