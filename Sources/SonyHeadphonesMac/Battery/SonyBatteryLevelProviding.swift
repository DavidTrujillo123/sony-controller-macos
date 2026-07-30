import Foundation

/// Abstraction over "read the battery percentage for a paired Bluetooth
/// device". Kept as a protocol so `BatteryLevelController` is unit-testable
/// with a fake, without touching IOBluetooth.
///
/// Not `@MainActor` — the real implementation spawns a subprocess and
/// blocks waiting for it, so `BatteryLevelController` calls it from a
/// detached `Task` (same pattern as `SpotifyClient`). `Sendable` since it
/// crosses into that detached context.
protocol SonyBatteryLevelProviding: Sendable {
    func batteryLevel(for device: BluetoothDeviceInfo) -> Int?
}
