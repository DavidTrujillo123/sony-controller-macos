import Foundation
import IOBluetooth

/// Real Bluetooth watcher backed by IOBluetooth. Not unit tested directly —
/// it requires paired hardware and the classic-Bluetooth notification runtime,
/// which is not available in a headless test target. Its behaviour is covered
/// indirectly through `SonyDeviceMatcher` (the filtering logic it delegates to)
/// and through manual verification (see README "Manual test checklist").
@MainActor
final class IOBluetoothConnectionWatcher: NSObject, BluetoothConnectionWatching {
    var onDeviceConnected: ((BluetoothDeviceInfo) -> Void)?
    var onDeviceDisconnected: ((BluetoothDeviceInfo) -> Void)?

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    func startWatching() {
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleDeviceConnectedNotification(notification:device:))
        )

        for device in pairedSonyDevices() {
            observeDisconnect(for: device)
            if device.isConnected() {
                notifyConnected(device)
            }
        }
    }

    func stopWatching() {
        connectNotification?.unregister()
        connectNotification = nil
        for notification in disconnectNotifications.values {
            notification.unregister()
        }
        disconnectNotifications.removeAll()
    }

    @objc private func handleDeviceConnectedNotification(notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard isSupported(device) else { return }
        observeDisconnect(for: device)
        notifyConnected(device)
    }

    @objc private func handleDeviceDisconnectedNotification(notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let name = device.name else { return }
        if let address = device.addressString {
            disconnectNotifications[address]?.unregister()
            disconnectNotifications.removeValue(forKey: address)
        }
        onDeviceDisconnected?(BluetoothDeviceInfo(name: name, address: device.addressString ?? ""))
    }

    private func observeDisconnect(for device: IOBluetoothDevice) {
        guard let address = device.addressString, disconnectNotifications[address] == nil else { return }
        disconnectNotifications[address] = device.register(
            forDisconnectNotification: self,
            selector: #selector(handleDeviceDisconnectedNotification(notification:device:))
        )
    }

    private func notifyConnected(_ device: IOBluetoothDevice) {
        guard let name = device.name else { return }
        onDeviceConnected?(BluetoothDeviceInfo(name: name, address: device.addressString ?? ""))
    }

    private func isSupported(_ device: IOBluetoothDevice) -> Bool {
        guard let name = device.name else { return false }
        return SonyDeviceMatcher.isSupportedDevice(name: name)
    }

    private func pairedSonyDevices() -> [IOBluetoothDevice] {
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return paired.filter(isSupported)
    }
}
