import Foundation
import IOBluetooth

/// Real RFCOMM channel to the Sony headset. Not unit tested directly — it
/// requires a real paired device, an SDP query, and opening a live RFCOMM
/// channel, none of which are available in the test sandbox. Covered by
/// manual verification (see README).
///
/// This does an SDP query and opens an RFCOMM service picked by name.
/// Real-device SDP dumps (see README) show Bluetooth headsets exposing a
/// dozen+ RFCOMM services — most are standard profiles (Hands-Free,
/// Headset) or unrelated vendor extras (Spotify Connect, Fast Pair). We
/// prefer service names that look like the actual control channel; this
/// list gets refined as we learn what a given unit actually exposes.
///
/// "Serial HPC" is **confirmed** to be the right channel on a real
/// WH-1000XM5 (2026-07-29) — the device responds on it. The other two
/// remain as fallbacks in case a different unit/firmware names it
/// differently.
@MainActor
final class IOBluetoothSonyChannel: NSObject, SonyRFCOMMChannelConnecting {
    /// Case-insensitive, in priority order. First match wins; if none
    /// match, we fall back to the first RFCOMM service found at all.
    static var preferredServiceNames = [
        "Serial HPC",
        "GSOUND_BT_CONTROL",
        "Airoha_APP",
    ]

    var onDataReceived: (([UInt8]) -> Void)?
    var onClosed: (() -> Void)?
    var onLog: ((String) -> Void)?

    private var device: IOBluetoothDevice?
    private var rfcommChannel: IOBluetoothRFCOMMChannel?
    private var connectCompletion: ((Bool) -> Void)?

    func connect(to deviceInfo: BluetoothDeviceInfo, completion: @escaping (Bool) -> Void) {
        // Guard against leaking a still-open channel from a previous call
        // (e.g. the user tapping the ANC picker again before the last
        // connection finished tearing down). Since probe sessions
        // deliberately stay open until the *next* action connects (see
        // SonyDeviceProtocolClient), this is the common case, not an edge
        // case — every action after the first hits it.
        let hadOpenChannel = rfcommChannel != nil
        disconnect()

        guard let device = IOBluetoothDevice(addressString: deviceInfo.address) else {
            completion(false)
            return
        }

        func startSDPQuery() {
            self.device = device
            self.connectCompletion = completion
            if device.performSDPQuery(self) != kIOReturnSuccess {
                self.failConnect()
            }
        }

        if hadOpenChannel {
            // Closing and immediately reopening a channel to the same
            // device back-to-back was observed, against real hardware, to
            // silently fail: SDP succeeds, "Eligiendo ..." logs, but the
            // RFCOMM channel never finishes opening and nothing further is
            // ever sent or received. Give the Bluetooth stack a moment to
            // actually tear the old channel down first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                startSDPQuery()
            }
        } else {
            startSDPQuery()
        }
    }

    func send(_ bytes: [UInt8]) {
        guard let rfcommChannel, !bytes.isEmpty else { return }
        var mutableBytes = bytes
        _ = mutableBytes.withUnsafeMutableBytes { pointer in
            rfcommChannel.writeSync(pointer.baseAddress, length: UInt16(bytes.count))
        }
    }

    func disconnect() {
        rfcommChannel?.close()
        rfcommChannel = nil
        device = nil
    }

    private func failConnect() {
        connectCompletion?(false)
        connectCompletion = nil
    }

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard status == kIOReturnSuccess, let services = device.services as? [IOBluetoothSDPServiceRecord] else {
            onLog?("SDP query falló o no devolvió servicios (status=\(status))")
            failConnect()
            return
        }

        onLog?("SDP encontró \(services.count) servicio(s):")
        var candidates: [(name: String, channelID: BluetoothRFCOMMChannelID)] = []
        for (index, service) in services.enumerated() {
            let name = service.getServiceName() ?? "(sin nombre)"
            var channelID: BluetoothRFCOMMChannelID = 0
            if service.getRFCOMMChannelID(&channelID) == kIOReturnSuccess {
                candidates.append((name, channelID))
                onLog?("  [\(index)] \"\(name)\" — RFCOMM channel \(channelID)")
            } else {
                onLog?("  [\(index)] \"\(name)\" — sin canal RFCOMM")
            }
        }

        guard !candidates.isEmpty else {
            onLog?("Ningún servicio expone un canal RFCOMM")
            failConnect()
            return
        }

        var chosen = candidates[0]
        for preferredName in Self.preferredServiceNames {
            if let match = candidates.first(where: { $0.name.caseInsensitiveCompare(preferredName) == .orderedSame }) {
                chosen = match
                break
            }
        }
        let channelID = chosen.channelID
        onLog?("Eligiendo \"\(chosen.name)\" — RFCOMM channel \(channelID)")

        var newChannel: IOBluetoothRFCOMMChannel?
        if device.openRFCOMMChannelAsync(&newChannel, withChannelID: channelID, delegate: self) != kIOReturnSuccess {
            failConnect()
        }
    }

    @objc func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        if status == kIOReturnSuccess {
            self.rfcommChannel = rfcommChannel
            connectCompletion?(true)
        } else {
            connectCompletion?(false)
        }
        connectCompletion = nil
    }

    @objc func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        onDataReceived?(bytes)
    }

    @objc func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        // Only react to the channel we're currently using. Both an explicit
        // `disconnect()` and the teardown a cold `connect()` does first
        // deliver this callback for a channel we've already let go of — and
        // it can arrive *after* a replacement channel is open. Acting on it
        // blindly would nil out the live channel (silently breaking every
        // later `send`) and report a closure that, from the caller's point
        // of view, never happened. `SonyDeviceProtocolClient` now keeps a
        // session open across actions, so that stale callback is no longer
        // a theoretical race — it lands in the middle of normal use.
        guard rfcommChannel === self.rfcommChannel else { return }
        self.rfcommChannel = nil
        onClosed?()
    }
}
