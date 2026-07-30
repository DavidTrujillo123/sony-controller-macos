import XCTest
import CoreAudio
@testable import SonyHeadphonesMac

@MainActor
final class VolumeControllerTests: XCTestCase {
    private let deviceID: AudioDeviceID = 42

    private func makeController(
        locator: FakeSonyAudioDeviceLocating,
        audio: FakeAudioVolumeControlling,
        maxLookupAttempts: Int = 3
    ) -> VolumeController {
        VolumeController(
            locator: locator,
            audioService: audio,
            maxLookupAttempts: maxLookupAttempts,
            retryDelayNanoseconds: 1_000_000
        )
    }

    func testDeviceConnectedFindsDeviceAndLoadsVolume() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [deviceID]
        let audio = FakeAudioVolumeControlling()
        audio.volumesByDevice[deviceID] = 0.6
        let controller = makeController(locator: locator, audio: audio)

        await controller.deviceConnected().value

        XCTAssertEqual(controller.volume, 0.6)
        XCTAssertTrue(controller.isAvailable)
        XCTAssertEqual(audio.startObservingCallCount, 1)
    }

    func testRetriesLookupUntilDeviceFound() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [nil, nil, deviceID]
        let audio = FakeAudioVolumeControlling()
        audio.volumesByDevice[deviceID] = 0.4
        let controller = makeController(locator: locator, audio: audio, maxLookupAttempts: 4)

        await controller.deviceConnected().value

        XCTAssertEqual(locator.callCount, 3)
        XCTAssertEqual(controller.volume, 0.4)
    }

    func testGivesUpAfterMaxAttempts() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = []
        let audio = FakeAudioVolumeControlling()
        let controller = makeController(locator: locator, audio: audio, maxLookupAttempts: 3)

        await controller.deviceConnected().value

        XCTAssertEqual(locator.callCount, 3)
        XCTAssertFalse(controller.isAvailable)
        XCTAssertNil(controller.volume)
    }

    func testDeviceWithoutVolumeControlIsMarkedUnavailable() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [deviceID]
        let audio = FakeAudioVolumeControlling() // no volume entry for deviceID
        let controller = makeController(locator: locator, audio: audio)

        await controller.deviceConnected().value

        XCTAssertFalse(controller.isAvailable)
        XCTAssertNil(controller.volume)
    }

    func testDeviceDisconnectedClearsState() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [deviceID]
        let audio = FakeAudioVolumeControlling()
        audio.volumesByDevice[deviceID] = 0.5
        let controller = makeController(locator: locator, audio: audio)
        await controller.deviceConnected().value

        controller.deviceDisconnected()

        XCTAssertNil(controller.volume)
        XCTAssertFalse(controller.isAvailable)
        XCTAssertEqual(audio.stopObservingCallCount, 1)
    }

    func testSetVolumeClampsToUnitRangeAndForwardsToAudioService() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [deviceID]
        let audio = FakeAudioVolumeControlling()
        audio.volumesByDevice[deviceID] = 0.5
        let controller = makeController(locator: locator, audio: audio)
        await controller.deviceConnected().value

        controller.setVolume(1.4)
        XCTAssertEqual(controller.volume, 1.0)
        XCTAssertEqual(audio.setVolumeCalls.last?.volume, 1.0)

        controller.setVolume(-0.3)
        XCTAssertEqual(controller.volume, 0.0)
        XCTAssertEqual(audio.setVolumeCalls.last?.volume, 0.0)
    }

    func testSetVolumeDoesNothingWithoutConnectedDevice() {
        let locator = FakeSonyAudioDeviceLocating()
        let audio = FakeAudioVolumeControlling()
        let controller = makeController(locator: locator, audio: audio)

        controller.setVolume(0.8)

        XCTAssertTrue(audio.setVolumeCalls.isEmpty)
        XCTAssertNil(controller.volume)
    }

    func testExternalVolumeChangeUpdatesPublishedVolume() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [deviceID]
        let audio = FakeAudioVolumeControlling()
        audio.volumesByDevice[deviceID] = 0.5
        let controller = makeController(locator: locator, audio: audio)
        await controller.deviceConnected().value

        audio.simulateExternalVolumeChange(0.9, for: deviceID)

        XCTAssertEqual(controller.volume, 0.9)
    }

    func testNewConnectionCancelsPreviousLookup() async {
        let locator = FakeSonyAudioDeviceLocating()
        locator.resultsQueue = [] // first lookup would never succeed within its attempts
        let audio = FakeAudioVolumeControlling()
        let controller = makeController(locator: locator, audio: audio, maxLookupAttempts: 50)

        let firstTask = controller.deviceConnected()
        controller.deviceDisconnected()
        await firstTask.value

        XCTAssertFalse(controller.isAvailable)
        XCTAssertLessThan(locator.callCount, 50)
    }
}
