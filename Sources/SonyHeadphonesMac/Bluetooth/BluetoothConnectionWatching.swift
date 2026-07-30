import Foundation

/// Abstraction over "something that reports Bluetooth connect/disconnect events
/// for a supported headset". Isolated to the main actor because both the real
/// IOBluetooth implementation and its consumers (state store, UI) live on main.
///
/// Kept as a protocol so `HeadphoneStateStore` can be unit tested with a fake,
/// without touching real Bluetooth hardware.
@MainActor
protocol BluetoothConnectionWatching: AnyObject {
    var onDeviceConnected: ((BluetoothDeviceInfo) -> Void)? { get set }
    var onDeviceDisconnected: ((BluetoothDeviceInfo) -> Void)? { get set }

    func startWatching()
    func stopWatching()
}
