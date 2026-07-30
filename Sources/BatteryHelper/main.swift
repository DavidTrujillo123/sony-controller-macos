import Foundation
import IOBluetooth

// Standalone helper, spawned fresh by the main app every time it wants a
// battery reading. This exists because of a confirmed real-hardware bug:
// IOBluetoothDevice's private battery property gets permanently stuck at 0
// within a long-running process after the peripheral does a real
// disconnect/reconnect (headphones physically turned off and back on) —
// confirmed by running a bare polling loop spanning a real power cycle: it
// never recovered on its own even after 4+ minutes, in-process, no matter
// how it re-queried (fresh IOBluetoothDevice(addressString:) construction,
// fresh IOBluetoothDevice.pairedDevices() enumeration, both equally
// stuck). A *brand new process* queried at the exact same moment got the
// correct value immediately, every time. Spawning this on demand is the
// workaround: it always sees a fresh IOBluetooth session, so it never
// accumulates the staleness the long-running menu bar app process does.
//
// Usage: BatteryHelper <bluetooth-address>
// Prints just the battery percentage (0-100) to stdout and exits 0, or
// exits non-zero with nothing printed if unavailable.

let selector = NSSelectorFromString("batteryPercentSingle")
typealias BatteryPercentGetter = @convention(c) (AnyObject, Selector) -> Int32

guard CommandLine.arguments.count > 1 else {
    exit(1)
}
let address = CommandLine.arguments[1]

guard let device = IOBluetoothDevice(addressString: address),
      device.responds(to: selector),
      let objcClass = object_getClass(device),
      let implementation = class_getMethodImplementation(objcClass, selector)
else {
    exit(1)
}

let getter = unsafeBitCast(implementation, to: BatteryPercentGetter.self)
let value = getter(device, selector)
guard (0...100).contains(value) else {
    exit(1)
}

print(value)
exit(0)
