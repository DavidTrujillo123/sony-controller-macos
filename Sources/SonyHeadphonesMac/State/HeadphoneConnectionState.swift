import Foundation

enum HeadphoneConnectionState: Equatable {
    case disconnected
    case connected(BluetoothDeviceInfo)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var device: BluetoothDeviceInfo? {
        if case .connected(let device) = self { return device }
        return nil
    }
}
