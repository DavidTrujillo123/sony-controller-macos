import Foundation

/// Bridges Bluetooth connection state to battery level, refreshing
/// periodically while connected (battery drains over time, unlike the
/// mostly-static volume/ANC/EQ state).
@MainActor
final class BatteryLevelController: ObservableObject {
    @Published private(set) var batteryLevel: Int?

    private let reader: SonyBatteryLevelProviding
    private let refreshIntervalNanoseconds: UInt64
    private var refreshTask: Task<Void, Never>?

    init(
        reader: SonyBatteryLevelProviding,
        refreshIntervalNanoseconds: UInt64 = 60_000_000_000
    ) {
        self.reader = reader
        self.refreshIntervalNanoseconds = refreshIntervalNanoseconds
    }

    func deviceConnected(_ device: BluetoothDeviceInfo) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                self.batteryLevel = self.reader.batteryLevel(for: device)
                try? await Task.sleep(nanoseconds: self.refreshIntervalNanoseconds)
            }
        }
    }

    func deviceDisconnected() {
        refreshTask?.cancel()
        refreshTask = nil
        batteryLevel = nil
    }
}
