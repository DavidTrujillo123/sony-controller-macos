import Foundation

/// Abstraction over a raw byte-stream RFCOMM connection to a paired
/// Bluetooth device. Kept as a protocol so `SonyDeviceProtocolClient` is
/// unit-testable with a fake, without opening a real Bluetooth channel.
@MainActor
protocol SonyRFCOMMChannelConnecting: AnyObject {
    var onDataReceived: (([UInt8]) -> Void)? { get set }
    var onClosed: (() -> Void)? { get set }
    /// Diagnostic messages (e.g. SDP service discovery details) that don't
    /// fit the connected/data/closed lifecycle but are useful for
    /// calibrating the protocol against real hardware.
    var onLog: ((String) -> Void)? { get set }

    func connect(to device: BluetoothDeviceInfo, completion: @escaping (Bool) -> Void)
    func send(_ bytes: [UInt8])
    func disconnect()
}
