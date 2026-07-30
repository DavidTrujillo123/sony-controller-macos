import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeSonyBatteryLevelProviding: SonyBatteryLevelProviding {
    var resultsQueue: [Int?] = []
    private(set) var callCount = 0
    private(set) var callDevices: [BluetoothDeviceInfo] = []

    func batteryLevel(for device: BluetoothDeviceInfo) -> Int? {
        callCount += 1
        callDevices.append(device)
        guard !resultsQueue.isEmpty else { return nil }
        return resultsQueue.removeFirst()
    }
}
