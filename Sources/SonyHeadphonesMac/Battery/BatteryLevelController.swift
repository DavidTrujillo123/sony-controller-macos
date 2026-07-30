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
        warmUpRetryDelayNanoseconds: UInt64 = 2_000_000_000,
        // Only matters while stuck at exactly 0 (see warmUp) — a real
        // reading, including a genuine 0%, stops this immediately. A short
        // window (originally ~4s) wasn't enough: that only covered the app
        // restarting while the Mac's Bluetooth connection to the
        // headphones was already long-established and synced. Confirmed
        // against real use that starting *everything* from scratch (Mac
        // reboot / headphones freshly turned on right as the app starts)
        // needs much longer for macOS's own battery indicator to sync —
        // up to a minute, not a few seconds.
        warmUpMaxAttempts: Int = 30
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
                self.batteryLevel = await self.read(device: device)
            }
        }
    }

    /// Right after connecting, macOS's own battery property has been
    /// observed reading 0 for a while before its Bluetooth
    /// battery-indicator handshake finishes syncing with the device —
    /// worst case when the Mac's Bluetooth connection to the headphones is
    /// itself brand new (Mac just rebooted, headphones just turned on).
    /// Only retries while the reading is exactly 0; a real 0% or an
    /// unavailable (nil) reading is accepted immediately.
    private func warmUp(device: BluetoothDeviceInfo) async {
        for attempt in 0..<warmUpMaxAttempts {
            guard !Task.isCancelled else { return }
            let level = await read(device: device)
            batteryLevel = level
            guard level == 0 else { return }
            if attempt < warmUpMaxAttempts - 1 {
                try? await Task.sleep(nanoseconds: warmUpRetryDelayNanoseconds)
            }
        }
    }

    /// Off the main actor — the real reader spawns a subprocess and blocks
    /// waiting for it (see `IOBluetoothBatteryLevelReader`'s doc comment
    /// for why it must be a *fresh* process every time, not an in-process
    /// query), same pattern as `SpotifyController`'s AppleScript calls.
    private func read(device: BluetoothDeviceInfo) async -> Int? {
        let reader = self.reader
        return await Task.detached { reader.batteryLevel(for: device) }.value
    }

    func deviceDisconnected() {
        refreshTask?.cancel()
        refreshTask = nil
        batteryLevel = nil
    }
}
