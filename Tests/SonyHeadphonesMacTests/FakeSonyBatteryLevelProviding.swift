import Foundation
@testable import SonyHeadphonesMac

/// Not `@MainActor` — matches `SonyBatteryLevelProviding`'s real contract
/// (`BatteryLevelController` calls it from a detached `Task`). Backed by a
/// lock since it's genuinely touched from multiple threads in tests.
final class FakeSonyBatteryLevelProviding: SonyBatteryLevelProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _resultsQueue: [Int?] = []
    private var _callCount = 0
    private var _callDevices: [BluetoothDeviceInfo] = []

    var resultsQueue: [Int?] {
        get { lock.withLock { _resultsQueue } }
        set { lock.withLock { _resultsQueue = newValue } }
    }

    var callCount: Int { lock.withLock { _callCount } }
    var callDevices: [BluetoothDeviceInfo] { lock.withLock { _callDevices } }

    func batteryLevel(for device: BluetoothDeviceInfo) -> Int? {
        lock.withLock {
            _callCount += 1
            _callDevices.append(device)
            guard !_resultsQueue.isEmpty else { return nil }
            return _resultsQueue.removeFirst()
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
