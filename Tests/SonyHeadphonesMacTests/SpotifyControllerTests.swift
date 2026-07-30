import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class SpotifyControllerTests: XCTestCase {
    private func makeController(
        client: FakeSpotifyClient,
        refreshIntervalNanoseconds: UInt64 = 10_000_000
    ) -> SpotifyController {
        SpotifyController(client: client, refreshIntervalNanoseconds: refreshIntervalNanoseconds)
    }

    func testStartPicksUpInitialStateQuickly() async {
        let client = FakeSpotifyClient()
        client.state = SpotifyPlaybackState(isRunning: true, isPlaying: true, trackName: "Song", artistName: "Artist")
        let controller = makeController(client: client)

        controller.start()
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertTrue(controller.isRunning)
        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(controller.trackName, "Song")
        XCTAssertEqual(controller.artistName, "Artist")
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
        controller.stop()
    }

    func testRefreshesPeriodicallyAndPicksUpTrackChanges() async {
        let client = FakeSpotifyClient()
        client.state = SpotifyPlaybackState(isRunning: true, isPlaying: true, trackName: "First", artistName: "A")
        let controller = makeController(client: client, refreshIntervalNanoseconds: 5_000_000)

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
        client.state = SpotifyPlaybackState(isRunning: true, isPlaying: true, trackName: "Song", artistName: "Artist")
        let controller = makeController(client: client, refreshIntervalNanoseconds: 5_000_000)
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
}
