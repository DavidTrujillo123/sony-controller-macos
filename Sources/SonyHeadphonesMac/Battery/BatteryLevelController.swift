import Foundation

/// Bridges Bluetooth connection state to battery level, refreshing
/// periodically while connected (battery drains over time, unlike the
/// mostly-static volume/ANC/EQ state).
///
/// Most of the logic here exists to deal with one thing: macOS's own
/// battery property answers `0` while its battery handshake with the
/// headphones is out of sync, and that happens far more often than just
/// once at connect time — it also happens after the Mac wakes, after the
/// headphones power-cycle, and after a re-pair. A `0` is therefore treated
/// as "not known yet" rather than as a reading, and only believed once it
/// keeps repeating (see `warmUp` / `applyReading`).
@MainActor
final class BatteryLevelController: ObservableObject {
    /// What prompted a refresh cycle. They differ in whether an already
    /// displayed level may be cleared: a brand new connection has no
    /// business showing the previous device's charge, while a mid-session
    /// resync has a perfectly good value to fall back on and shouldn't
    /// blank the badge just because one reading came back unusable.
    private enum RefreshReason {
        case newConnection
        case resync
    }

    @Published private(set) var batteryLevel: Int?

    private let reader: SonyBatteryLevelProviding
    private let refreshIntervalNanoseconds: UInt64
    private let warmUpRetryDelayNanoseconds: UInt64
    private let warmUpMaxAttempts: Int
    private var refreshTask: Task<Void, Never>?
    private var device: BluetoothDeviceInfo?
    /// How many `0` readings have arrived back to back in steady state.
    /// Same "only believe a repeated zero" rule as warm-up, applied to the
    /// polling loop — which is where the zeros that show up mid-session
    /// (power cycle, wake from sleep) land.
    private var consecutiveZeroReadings = 0
    /// Whether the level currently on screen came from a reading we
    /// actually believe. Drives how soon to ask again: seconds while still
    /// chasing a usable value, a full interval once we have one.
    private var hasUsableReading = false

    init(
        reader: SonyBatteryLevelProviding,
        refreshIntervalNanoseconds: UInt64 = 60_000_000_000,
        warmUpRetryDelayNanoseconds: UInt64 = 2_000_000_000,
        // Only matters while the reading is stuck at exactly 0 (see
        // warmUp) — a plausible reading stops this immediately. A short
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
        self.device = device
        startRefreshing(device: device, reason: .newConnection)
    }

    /// Re-reads right away and restarts the polling cycle, keeping whatever
    /// is currently displayed until something better arrives.
    ///
    /// Worth calling whenever the reading is likely to have gone stale
    /// without the headphones disconnecting — waking from sleep is the
    /// obvious one: macOS's battery property comes back out of sync (so the
    /// warm-up retries are needed all over again) and the periodic poll
    /// could otherwise be a full minute away.
    func refreshNow() {
        guard let device else { return }
        startRefreshing(device: device, reason: .resync)
    }

    func deviceDisconnected() {
        refreshTask?.cancel()
        refreshTask = nil
        device = nil
        consecutiveZeroReadings = 0
        hasUsableReading = false
        batteryLevel = nil
    }

    private func startRefreshing(device: BluetoothDeviceInfo, reason: RefreshReason) {
        refreshTask?.cancel()
        consecutiveZeroReadings = 0
        hasUsableReading = false
        if reason == .newConnection {
            batteryLevel = nil
        }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.warmUp(device: device, reason: reason)
            while !Task.isCancelled {
                // Until a reading we believe lands, ask again in seconds
                // rather than in a minute — that gap is how a single
                // transient miss used to turn into a full minute of a
                // missing (or worse, wrong) badge.
                try? await Task.sleep(
                    nanoseconds: self.hasUsableReading ? self.refreshIntervalNanoseconds : self.warmUpRetryDelayNanoseconds
                )
                guard !Task.isCancelled else { return }
                self.applyReading(await self.read(device: device), reason: .resync)
            }
        }
    }

    /// Right after connecting, macOS's own battery property has been
    /// observed reading 0 for a while before its Bluetooth
    /// battery-indicator handshake finishes syncing with the device —
    /// worst case when the Mac's Bluetooth connection to the headphones is
    /// itself brand new (Mac just rebooted, headphones just turned on).
    ///
    /// Nothing is published while it's still answering 0: showing that 0 in
    /// the meantime *is* the "se queda en 0%" symptom, and a badge that
    /// shows up a few seconds late reads far better than one that is
    /// confidently wrong. A 0 that survives every attempt is taken at face
    /// value, since by then a genuinely flat battery is the likelier
    /// explanation.
    private func warmUp(device: BluetoothDeviceInfo, reason: RefreshReason) async {
        for attempt in 0..<warmUpMaxAttempts {
            guard !Task.isCancelled else { return }
            let level = await read(device: device)
            guard level == 0 else {
                applyReading(level, reason: reason)
                return
            }
            if attempt < warmUpMaxAttempts - 1 {
                try? await Task.sleep(nanoseconds: warmUpRetryDelayNanoseconds)
            }
        }
        guard !Task.isCancelled else { return }
        batteryLevel = 0
        consecutiveZeroReadings = warmUpMaxAttempts
        hasUsableReading = true
    }

    /// Publishes a reading, deciding what a missing or zero one means.
    ///
    /// A `nil` during a resync deliberately leaves the last known level
    /// alone: the reader spawns a helper process (see
    /// `IOBluetoothBatteryLevelReader`) and a single failed spawn says
    /// nothing about the battery, but it used to blank the badge until the
    /// next poll a minute later.
    private func applyReading(_ level: Int?, reason: RefreshReason) {
        switch level {
        case nil:
            if reason == .newConnection { batteryLevel = nil }
        case 0:
            consecutiveZeroReadings += 1
            if consecutiveZeroReadings >= warmUpMaxAttempts {
                batteryLevel = 0
                hasUsableReading = true
            }
        case .some(let level):
            consecutiveZeroReadings = 0
            hasUsableReading = true
            batteryLevel = level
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
}
