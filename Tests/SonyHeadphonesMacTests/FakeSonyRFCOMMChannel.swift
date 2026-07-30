import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeSonyRFCOMMChannel: SonyRFCOMMChannelConnecting {
    var onDataReceived: (([UInt8]) -> Void)?
    var onClosed: (() -> Void)?
    var onLog: ((String) -> Void)?

    var connectResult = true
    private(set) var connectedDevice: BluetoothDeviceInfo?
    private(set) var sentFrames: [[UInt8]] = []
    private(set) var disconnectCallCount = 0

    func connect(to device: BluetoothDeviceInfo, completion: @escaping (Bool) -> Void) {
        connectedDevice = device
        completion(connectResult)
    }

    func send(_ bytes: [UInt8]) {
        sentFrames.append(bytes)
    }

    func disconnect() {
        disconnectCallCount += 1
    }

    func simulateReceived(_ bytes: [UInt8]) {
        onDataReceived?(bytes)
    }

    func simulateClosed() {
        onClosed?()
    }
}
