import Foundation
import Combine

/// Central observable state for the app. Consumes a `BluetoothConnectionWatching`
/// (real or fake) and turns raw connect/disconnect callbacks into a small,
/// testable state machine.
@MainActor
final class HeadphoneStateStore: ObservableObject {
    struct ConnectionEvent: Equatable {
        enum Kind: Equatable {
            case connected
            case disconnected
        }

        let kind: Kind
        let device: BluetoothDeviceInfo
    }

    @Published private(set) var connectionState: HeadphoneConnectionState = .disconnected
    @Published private(set) var lastConnectionEvent: ConnectionEvent?

    private let watcher: BluetoothConnectionWatching

    init(watcher: BluetoothConnectionWatching) {
        self.watcher = watcher
        watcher.onDeviceConnected = { [weak self] device in
            self?.handleConnected(device)
        }
        watcher.onDeviceDisconnected = { [weak self] device in
            self?.handleDisconnected(device)
        }
    }

    func start() {
        watcher.startWatching()
    }

    func stop() {
        watcher.stopWatching()
    }

    private func handleConnected(_ device: BluetoothDeviceInfo) {
        connectionState = .connected(device)
        lastConnectionEvent = ConnectionEvent(kind: .connected, device: device)
    }

    private func handleDisconnected(_ device: BluetoothDeviceInfo) {
        connectionState = .disconnected
        lastConnectionEvent = ConnectionEvent(kind: .disconnected, device: device)
    }
}
