import Foundation

/// Decides whether a Bluetooth device name corresponds to a supported Sony headset.
/// Kept as pure logic (no I/O) so it is trivially unit-testable.
enum SonyDeviceMatcher {
    static let supportedNameFragment = "WH-1000XM5"

    static func isSupportedDevice(name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(of: supportedNameFragment, options: [.caseInsensitive]) != nil
    }
}
