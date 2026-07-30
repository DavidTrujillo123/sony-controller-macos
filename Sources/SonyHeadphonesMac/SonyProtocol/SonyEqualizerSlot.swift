import Foundation

/// The EQ "slots" the WH-1000XM5 exposes: 8 factory presets, 3 user-writable
/// custom slots, and Off. Raw values and default band curves confirmed
/// against a real packet capture of the official Android app cycling
/// through all of them in this exact order (2026-07-29) — see README
/// "Protocolo Sony".
enum SonyEqualizerSlot: UInt8, CaseIterable {
    case off = 0x00
    case bright = 0x10
    case excited = 0x11
    case mellow = 0x12
    case relaxed = 0x13
    case vocal = 0x14
    case trebleBoost = 0x15
    case bassBoost = 0x16
    case speech = 0x17
    case manual = 0xa0
    case custom1 = 0xa1
    case custom2 = 0xa2

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .bright: return "Bright"
        case .excited: return "Excited"
        case .mellow: return "Mellow"
        case .relaxed: return "Relaxed"
        case .vocal: return "Vocal"
        case .trebleBoost: return "Treble Boost"
        case .bassBoost: return "Bass Boost"
        case .speech: return "Speech"
        case .manual: return "Manual"
        case .custom1: return "Custom 1"
        case .custom2: return "Custom 2"
        }
    }

    /// Whether this slot's bands are user-writable. Factory presets are
    /// fixed curves (writing to them wasn't tested and isn't exposed).
    var isUserEditable: Bool {
        switch self {
        case .manual, .custom1, .custom2: return true
        default: return false
        }
    }

    /// The factory-set curve for built-in presets, as read directly from
    /// the device in the reference capture. Custom slots have no fixed
    /// default — their bands are whatever the user last wrote (or flat,
    /// until written).
    var factoryBands: SonyEqualizerBands? {
        switch self {
        case .off: return .flat
        case .bright: return SonyEqualizerBands(values: [0x09, 0x0a, 0x0f, 0x11, 0x11, 0x13])
        case .excited: return SonyEqualizerBands(values: [0x12, 0x09, 0x0b, 0x0a, 0x0d, 0x0f])
        case .mellow: return SonyEqualizerBands(values: [0x07, 0x09, 0x08, 0x07, 0x06, 0x04])
        case .relaxed: return SonyEqualizerBands(values: [0x01, 0x07, 0x09, 0x07, 0x05, 0x02])
        case .vocal: return SonyEqualizerBands(values: [0x0a, 0x10, 0x0e, 0x0c, 0x0d, 0x09])
        case .trebleBoost: return SonyEqualizerBands(values: [0x0a, 0x0a, 0x0a, 0x0c, 0x10, 0x14])
        case .bassBoost: return SonyEqualizerBands(values: [0x11, 0x0a, 0x0a, 0x0a, 0x0a, 0x0a])
        case .speech: return SonyEqualizerBands(values: [0x00, 0x0e, 0x0d, 0x0b, 0x0c, 0x00])
        case .manual, .custom1, .custom2: return nil
        }
    }
}
