import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class BatteryLevelControllerTests: XCTestCase {
    private let device = BluetoothDeviceInfo(name: "WH-1000XM5", address: "AA:BB:CC:DD:EE:FF")

    private func makeController(
        reader: FakeSonyBatteryLevelProviding,
        refreshIntervalNanoseconds: UInt64 = 10_000_000
    ) -> BatteryLevelController {
        BatteryLevelController(reader: reader, refreshIntervalNanoseconds: refreshIntervalNanoseconds)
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

    func testNilReadingIsPublishedAsNil() async {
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
