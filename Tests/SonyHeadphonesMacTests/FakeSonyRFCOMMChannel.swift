import Foundation
@testable import SonyHeadphonesMac

@MainActor
final class FakeSonyRFCOMMChannel: SonyRFCOMMChannelConnecting {
    var onDataReceived: (([UInt8]) -> Void)?
    var onClosed: (() -> Void)?
    var onLog: ((String) -> Void)?

    var connectResult = true
    /// Simulates the real RFCOMM connect (SDP query + channel open) simply
    /// never calling back — observed against real hardware. `connect()`
    /// still records `connectedDevice` so a test can tell a connect
    /// attempt happened, it just never resolves.
    var hangsOnConnect = false
    private(set) var connectedDevice: BluetoothDeviceInfo?
    private(set) var connectCallCount = 0
    private(set) var sentFrames: [[UInt8]] = []
    private(set) var disconnectCallCount = 0
    /// Frames the device "answers" with: one is delivered back after each
    /// `send`, front first, until the queue runs dry. Lets a test exercise
    /// the client's wait-for-a-reply gating without hand-timing anything.
    var framesToDeliverAfterSend: [[UInt8]] = []

    func connect(to device: BluetoothDeviceInfo, completion: @escaping (Bool) -> Void) {
        connectedDevice = device
        connectCallCount += 1
        guard !hangsOnConnect else { return }
        completion(connectResult)
    }

    func send(_ bytes: [UInt8]) {
        sentFrames.append(bytes)
        guard !framesToDeliverAfterSend.isEmpty else { return }
        onDataReceived?(framesToDeliverAfterSend.removeFirst())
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
