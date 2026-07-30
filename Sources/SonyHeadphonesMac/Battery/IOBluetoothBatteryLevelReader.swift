import Foundation

/// Reads battery level by spawning `BatteryHelper` (embedded in
/// `Contents/MacOS/`) fresh for every read, rather than querying
/// `IOBluetoothDevice`'s private `batteryPercentSingle` selector directly
/// in this (long-running) process.
///
/// This indirection exists because of a confirmed real-hardware bug, not
/// as extra caution: `IOBluetoothDevice`'s private battery property gets
/// permanently stuck at 0 within a long-running process after the
/// headphones do a real disconnect/reconnect (physically turned off and
/// back on) — reproduced with a bare polling loop spanning a real power
/// cycle, in a process separate from this app, using both a freshly
/// constructed `IOBluetoothDevice(addressString:)` and a fresh
/// `IOBluetoothDevice.pairedDevices()` enumeration each time: neither
/// recovered even after 4+ minutes. A brand new process queried at the
/// same moment got the correct value immediately, every single time. This
/// app is itself long-running (a menu bar app), so it hits the exact
/// scenario that gets stuck — hence spawning a fresh helper process for
/// every read instead of querying in-process.
///
/// Not unit tested directly — it requires the actual compiled helper on
/// disk and a real paired device; covered by manual verification (see
/// README). `BatteryLevelController`'s tests use a fake.
struct IOBluetoothBatteryLevelReader: SonyBatteryLevelProviding {
    func batteryLevel(for device: BluetoothDeviceInfo) -> Int? {
        guard let helperURL = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("BatteryHelper")
        else { return nil }

        let process = Process()
        process.executableURL = helperURL
        process.arguments = [device.address]

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = Pipe() // discard

        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()

        guard process.terminationStatus == 0 else { return nil }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let value = Int(output),
              (0...100).contains(value)
        else { return nil }

        return value
    }
}
