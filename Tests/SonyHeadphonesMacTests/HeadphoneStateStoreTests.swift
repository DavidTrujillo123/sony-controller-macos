import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class HeadphoneStateStoreTests: XCTestCase {
    private let device = BluetoothDeviceInfo(name: "WH-1000XM5", address: "AA:BB:CC:DD:EE:FF")

    func testInitialStateIsDisconnected() {
        let store = HeadphoneStateStore(watcher: FakeBluetoothConnectionWatcher())
        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertNil(store.lastConnectionEvent)
    }

    func testStartDelegatesToWatcher() {
        let watcher = FakeBluetoothConnectionWatcher()
        let store = HeadphoneStateStore(watcher: watcher)

        store.start()

        XCTAssertEqual(watcher.startCallCount, 1)
    }

    func testStopDelegatesToWatcher() {
        let watcher = FakeBluetoothConnectionWatcher()
        let store = HeadphoneStateStore(watcher: watcher)

        store.stop()

        XCTAssertEqual(watcher.stopCallCount, 1)
    }

    func testConnectEventUpdatesStateToConnected() {
        let watcher = FakeBluetoothConnectionWatcher()
        let store = HeadphoneStateStore(watcher: watcher)

        watcher.simulateConnect(device)

        XCTAssertEqual(store.connectionState, .connected(device))
        XCTAssertEqual(store.connectionState.isConnected, true)
        XCTAssertEqual(store.lastConnectionEvent, .init(kind: .connected, device: device))
    }

    func testDisconnectEventResetsStateToDisconnected() {
        let watcher = FakeBluetoothConnectionWatcher()
        let store = HeadphoneStateStore(watcher: watcher)

        watcher.simulateConnect(device)
        watcher.simulateDisconnect(device)

        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertEqual(store.lastConnectionEvent, .init(kind: .disconnected, device: device))
    }

    func testUnrelatedWatcherInstanceDoesNotAffectStore() {
        let watcherA = FakeBluetoothConnectionWatcher()
        let watcherB = FakeBluetoothConnectionWatcher()
        let store = HeadphoneStateStore(watcher: watcherA)

        watcherB.simulateConnect(device)

        XCTAssertEqual(store.connectionState, .disconnected)
    }
}
