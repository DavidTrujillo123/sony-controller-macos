import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class BatteryLevelControllerTests: XCTestCase {
    private let device = BluetoothDeviceInfo(name: "WH-1000XM5", address: "AA:BB:CC:DD:EE:FF")

    private func makeController(
        reader: FakeSonyBatteryLevelProviding,
        refreshIntervalNanoseconds: UInt64 = 10_000_000,
        warmUpRetryDelayNanoseconds: UInt64 = 5_000_000,
        warmUpMaxAttempts: Int = 5
    ) -> BatteryLevelController {
        BatteryLevelController(
            reader: reader,
            refreshIntervalNanoseconds: refreshIntervalNanoseconds,
            warmUpRetryDelayNanoseconds: warmUpRetryDelayNanoseconds,
            warmUpMaxAttempts: warmUpMaxAttempts
        )
    }

    func testDeviceConnectedReadsBatteryLevelImmediately() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [42]
        let controller = makeController(reader: reader)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)

        XCTAssertEqual(controller.batteryLevel, 42)
        controller.deviceDisconnected()
    }

    func testNilReadingOnANewConnectionIsPublishedAsNil() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [nil]
        let controller = makeController(reader: reader)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)

        XCTAssertNil(controller.batteryLevel)
        controller.deviceDisconnected()
    }

    func testRefreshesPeriodicallyWhileConnected() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = Array(repeating: 55, count: 50)
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 5_000_000)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertGreaterThan(reader.callCount, 1, "must keep reading, not just once on connect")
        controller.deviceDisconnected()
    }

    func testDeviceDisconnectedClearsBatteryLevelAndStopsRefreshing() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = Array(repeating: 50, count: 50)
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 5_000_000)
        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(controller.batteryLevel, 50)

        controller.deviceDisconnected()
        XCTAssertNil(controller.batteryLevel)

        let countAtDisconnect = reader.callCount
        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(reader.callCount, countAtDisconnect, "must stop refreshing after disconnect")
    }

    /// Regression test: macOS's own battery property has been observed
    /// reading 0 briefly right after connecting, before correcting itself
    /// a few seconds later — without a warm-up retry, that 0 would stick
    /// around for a full refresh interval (up to a minute in production).
    func testWarmUpRetriesQuicklyWhenInitialReadingIsZeroThenCorrects() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [0, 0, 45]
        let controller = makeController(
            reader: reader,
            refreshIntervalNanoseconds: 500_000_000,
            warmUpRetryDelayNanoseconds: 5_000_000,
            warmUpMaxAttempts: 5
        )

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 40_000_000)

        XCTAssertEqual(controller.batteryLevel, 45)
        controller.deviceDisconnected()
    }

    /// A 0 that never corrects (real low battery) must still be accepted,
    /// not retried forever.
    func testWarmUpAcceptsARealZeroAfterMaxAttempts() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = Array(repeating: 0, count: 10)
        let controller = makeController(
            reader: reader,
            refreshIntervalNanoseconds: 500_000_000,
            warmUpRetryDelayNanoseconds: 5_000_000,
            warmUpMaxAttempts: 3
        )

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 40_000_000)

        XCTAssertEqual(controller.batteryLevel, 0)
        XCTAssertEqual(reader.callCount, 3)
        controller.deviceDisconnected()
    }

    /// The reported symptom: the badge sitting at 0% while macOS's own
    /// battery property is still out of sync. Publishing that 0 is what
    /// made it visible — a badge that shows up a moment late is fine, a
    /// badge that is confidently wrong is not.
    func testDoesNotPublishTheSuspectedBogusZeroWhileWarmingUp() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [0, 0, 0, 88]
        let controller = makeController(
            reader: reader,
            refreshIntervalNanoseconds: 500_000_000,
            warmUpRetryDelayNanoseconds: 10_000_000,
            warmUpMaxAttempts: 5
        )

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertNil(controller.batteryLevel, "0 while still syncing must read as 'not known yet', not as 0%")

        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(controller.batteryLevel, 88)
        controller.deviceDisconnected()
    }

    /// A failed helper spawn says nothing about the battery — it used to
    /// blank the badge until the next poll a minute later.
    func testAFailedReadKeepsTheLastKnownLevelInsteadOfClearingIt() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [70, nil, nil, 65]
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 5_000_000)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(controller.batteryLevel, 70)

        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(controller.batteryLevel, 65, "held 70 through the failures, then took the new reading")
        controller.deviceDisconnected()
    }

    /// Mid-session zeros are the power-cycle/wake-from-sleep case: macOS
    /// desyncs again long after the initial warm-up is over, and the
    /// steady-state loop has to apply the same suspicion.
    func testAZeroArrivingMidSessionDoesNotReplaceAGoodLevel() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [80, 0, 0, 0, 75]
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 5_000_000)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(controller.batteryLevel, 80)

        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertNotEqual(controller.batteryLevel, 0)

        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(controller.batteryLevel, 75)
        controller.deviceDisconnected()
    }

    func testRefreshNowRereadsWithoutBlankingTheCurrentLevel() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = [90]
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 500_000_000)

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(controller.batteryLevel, 90)

        // Nothing left in the queue, so the resync reads come back nil —
        // exactly the case where the badge must not blink out.
        let countBefore = reader.callCount
        controller.refreshNow()
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertGreaterThan(reader.callCount, countBefore, "must actually re-read")
        XCTAssertEqual(controller.batteryLevel, 90)
        controller.deviceDisconnected()
    }

    func testRefreshNowDoesNothingWithoutAConnectedDevice() async {
        let reader = FakeSonyBatteryLevelProviding()
        let controller = makeController(reader: reader)

        controller.refreshNow()
        try? await Task.sleep(nanoseconds: 10_000_000)

        XCTAssertEqual(reader.callCount, 0)
        XCTAssertNil(controller.batteryLevel)
    }

    func testNewConnectionCancelsThePreviousDevicesRefreshLoop() async {
        let reader = FakeSonyBatteryLevelProviding()
        reader.resultsQueue = Array(repeating: 10, count: 200)
        let controller = makeController(reader: reader, refreshIntervalNanoseconds: 5_000_000)
        let otherDevice = BluetoothDeviceInfo(name: "Other", address: "11:22:33:44:55:66")

        controller.deviceConnected(device)
        try? await Task.sleep(nanoseconds: 20_000_000)

        controller.deviceConnected(otherDevice)
        try? await Task.sleep(nanoseconds: 30_000_000)

        XCTAssertEqual(reader.callDevices.suffix(3), Array(repeating: otherDevice, count: 3))
        controller.deviceDisconnected()
    }
}
