import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class RadioControllerTests: XCTestCase {
    private func makeStation(_ name: String) -> RadioStation {
        RadioStation(id: name, name: name, country: "Testland", streamURL: URL(string: "https://example.com/\(name)")!)
    }

    func testNextFetchesPlaysAndTracksHistory() async {
        let provider = FakeRadioStationProviding()
        let station = makeStation("A")
        provider.resultsQueue = [.success(station)]
        let player = FakeRadioAudioPlaying()
        let controller = RadioController(provider: provider, player: player)

        await controller.next().value

        XCTAssertEqual(controller.currentStation, station)
        XCTAssertTrue(controller.isPlaying)
        XCTAssertFalse(controller.isLoading)
        XCTAssertNil(controller.errorMessage)
        XCTAssertEqual(player.playedURLs, [station.streamURL])
        XCTAssertFalse(controller.canGoBack)
    }

    func testNextOnFailureSetsErrorMessageAndClearsLoading() async {
        let provider = FakeRadioStationProviding()
        provider.resultsQueue = [.failure(FakeRadioStationProviding.SimpleError())]
        let controller = RadioController(provider: provider, player: FakeRadioAudioPlaying())

        await controller.next().value

        XCTAssertNil(controller.currentStation)
        XCTAssertFalse(controller.isLoading)
        XCTAssertNotNil(controller.errorMessage)
        XCTAssertFalse(controller.isPlaying)
    }

    func testPreviousReplaysHistoryWithoutFetchingAgain() async {
        let provider = FakeRadioStationProviding()
        let stationA = makeStation("A")
        let stationB = makeStation("B")
        provider.resultsQueue = [.success(stationA), .success(stationB)]
        let player = FakeRadioAudioPlaying()
        let controller = RadioController(provider: provider, player: player)

        await controller.next().value // -> A
        await controller.next().value // -> B
        XCTAssertEqual(controller.currentStation, stationB)
        XCTAssertTrue(controller.canGoBack)

        controller.previous() // -> A again, no new fetch

        XCTAssertEqual(controller.currentStation, stationA)
        XCTAssertEqual(provider.callCount, 2, "previous() must not hit the network")
        XCTAssertEqual(player.playedURLs, [stationA.streamURL, stationB.streamURL, stationA.streamURL])
        XCTAssertFalse(controller.canGoBack)
    }

    func testPreviousWithNoHistoryIsANoOp() {
        let controller = RadioController(provider: FakeRadioStationProviding(), player: FakeRadioAudioPlaying())

        controller.previous()

        XCTAssertNil(controller.currentStation)
        XCTAssertFalse(controller.canGoBack)
    }

    func testNextAfterGoingBackTruncatesForwardHistory() async {
        let provider = FakeRadioStationProviding()
        let stationA = makeStation("A")
        let stationB = makeStation("B")
        let stationC = makeStation("C")
        provider.resultsQueue = [.success(stationA), .success(stationB), .success(stationC)]
        let controller = RadioController(provider: provider, player: FakeRadioAudioPlaying())

        await controller.next().value // -> A
        await controller.next().value // -> B
        controller.previous() // -> A
        await controller.next().value // -> C, abandoning B

        XCTAssertEqual(controller.currentStation, stationC)
        controller.previous()
        XCTAssertEqual(controller.currentStation, stationA, "the abandoned B branch must not resurface")
    }

    func testTogglePlayPausePausesAndResumesWithoutRefetching() async {
        let provider = FakeRadioStationProviding()
        let station = makeStation("A")
        provider.resultsQueue = [.success(station)]
        let player = FakeRadioAudioPlaying()
        let controller = RadioController(provider: provider, player: player)
        await controller.next().value

        controller.togglePlayPause() // pause
        XCTAssertFalse(controller.isPlaying)
        XCTAssertEqual(player.stopCallCount, 1)

        controller.togglePlayPause() // resume
        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(provider.callCount, 1, "resuming must not fetch a new station")
        XCTAssertEqual(player.playedURLs, [station.streamURL, station.streamURL])
    }

    func testTogglePlayPauseWithNoStationYetFetchesOne() async {
        let provider = FakeRadioStationProviding()
        let station = makeStation("A")
        provider.resultsQueue = [.success(station)]
        let controller = RadioController(provider: provider, player: FakeRadioAudioPlaying())

        controller.togglePlayPause()
        // togglePlayPause -> next() isn't awaited by the caller; give it a beat.
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(controller.currentStation, station)
        XCTAssertTrue(controller.isPlaying)
    }
}
