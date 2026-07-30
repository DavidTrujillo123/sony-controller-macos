import Foundation

/// Bridges Bluetooth connection state to battery level, refreshing
/// periodically while connected (battery drains over time, unlike the
/// mostly-static volume/ANC/EQ state).
@MainActor
final class BatteryLevelController: ObservableObject {
    @Published private(set) var batteryLevel: Int?

    private let reader: SonyBatteryLevelProviding
    private let refreshIntervalNanoseconds: UInt64
    private let warmUpRetryDelayNanoseconds: UInt64
    private let warmUpMaxAttempts: Int
    private var refreshTask: Task<Void, Never>?

    init(
        reader: SonyBatteryLevelProviding,
        refreshIntervalNanoseconds: UInt64 = 60_000_000_000,
        warmUpRetryDelayNanoseconds: UInt64 = 1_000_000_000,
        warmUpMaxAttempts: Int = 5
    ) {
        self.reader = reader
        self.refreshIntervalNanoseconds = refreshIntervalNanoseconds
        self.warmUpRetryDelayNanoseconds = warmUpRetryDelayNanoseconds
        self.warmUpMaxAttempts = warmUpMaxAttempts
    }

    func deviceConnected(_ device: BluetoothDeviceInfo) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.warmUp(device: device)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self.refreshIntervalNanoseconds)
                guard !Task.isCancelled else { return }
                self.batteryLevel = self.reader.batteryLevel(for: device)
            }
        }
    }

    /// Right after connecting, macOS's own battery property has been
    /// observed briefly reading 0 before its Bluetooth battery-indicator
    /// handshake finishes syncing with the device — without this, that
    /// transient 0 would stick around for a full `refreshIntervalNanoseconds`
    /// (up to a minute) instead of correcting itself within a few seconds.
    /// Only retries while the reading is exactly 0; a real 0% or an
    /// unavailable (nil) reading is accepted immediately.
    private func warmUp(device: BluetoothDeviceInfo) async {
        for attempt in 0..<warmUpMaxAttempts {
            guard !Task.isCancelled else { return }
            let level = reader.batteryLevel(for: device)
            batteryLevel = level
            guard level == 0 else { return }
            if attempt < warmUpMaxAttempts - 1 {
                try? await Task.sleep(nanoseconds: warmUpRetryDelayNanoseconds)
            }
        }
    }

    func deviceDisconnected() {
        refreshTask?.cancel()
        refreshTask = nil
        batteryLevel = nil
    }
}
