import Foundation
@testable import SonyHeadphonesMac

/// Test double for `BluetoothConnectionWatching`: lets tests simulate
/// connect/disconnect events without any real Bluetooth hardware.
@MainActor
final class FakeBluetoothConnectionWatcher: BluetoothConnectionWatching {
    var onDeviceConnected: ((BluetoothDeviceInfo) -> Void)?
    var onDeviceDisconnected: ((BluetoothDeviceInfo) -> Void)?

    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0

    func startWatching() {
        startCallCount += 1
    }

    func stopWatching() {
        stopCallCount += 1
    }

    func simulateConnect(_ device: BluetoothDeviceInfo) {
        onDeviceConnected?(device)
    }

    func simulateDisconnect(_ device: BluetoothDeviceInfo) {
        onDeviceDisconnected?(device)
    }
}
