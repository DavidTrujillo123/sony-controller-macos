import IOBluetooth

/// Reads battery level via `IOBluetoothDevice`'s private `batteryPercentSingle`
/// selector — not public API, but it's the same mechanism macOS itself uses
/// to show battery for Bluetooth accessories (confirmed live: it returns
/// the real charge level for a paired WH-1000XM5, matching what System
/// Settings shows). Not unit tested directly — it requires a real paired
/// device and undocumented runtime behavior; covered by manual verification
/// (see README) and by `BatteryLevelController`'s tests via a fake.
///
/// This was chosen over Sony's own custom protocol (see `SonyProtocol/`)
/// because the custom protocol's battery field was never identified (see
/// `SonyCommand`'s doc comment — battery is flagged "unresolved" there),
/// while this selector just works, requires no reverse engineering, and is
/// exactly the same private mechanism already relied on for the AirPods
/// left/right/case battery readout in Bluetooth preferences.
struct IOBluetoothBatteryLevelReader: SonyBatteryLevelProviding {
    private static let selector = NSSelectorFromString("batteryPercentSingle")
    private typealias BatteryPercentGetter = @convention(c) (AnyObject, Selector) -> Int32

    func batteryLevel(for device: BluetoothDeviceInfo) -> Int? {
        guard let ioDevice = IOBluetoothDevice(addressString: device.address),
              ioDevice.responds(to: Self.selector),
              let objcClass = object_getClass(ioDevice),
              let implementation = class_getMethodImplementation(objcClass, Self.selector)
        else { return nil }

        let getter = unsafeBitCast(implementation, to: BatteryPercentGetter.self)
        let value = getter(ioDevice, Self.selector)
        guard (0...100).contains(value) else { return nil }
        return Int(value)
    }
}
