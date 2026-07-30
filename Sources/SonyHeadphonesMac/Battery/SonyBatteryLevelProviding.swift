import Foundation

/// Abstraction over "read the battery percentage for a paired Bluetooth
/// device". Kept as a protocol so `BatteryLevelController` is unit-testable
/// with a fake, without touching IOBluetooth.
@MainActor
protocol SonyBatteryLevelProviding {
    func batteryLevel(for device: BluetoothDeviceInfo) -> Int?
}
