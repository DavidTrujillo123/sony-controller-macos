import Foundation

/// Sony's headphone control protocol: an opcode/field addressing scheme
/// where most fields expose four consecutive opcodes —
/// `get`, `get-response`, `set`, `set-response` — each followed by the
/// field ID and, for responses, the field's current value.
///
/// Confidence, roughly:
///  - `initDataType`, `ackDataType`, `commandDataType`: **confirmed**
///    against a real WH-1000XM5 on the "Serial HPC" RFCOMM channel
///    (2026-07-29).
///  - Noise-cancelling field (`noiseCancellingFieldID` and the
///    get/get-response/set/set-response opcodes): **confirmed** against a
///    real packet capture of the official "Sony | Headphones Connect"
///    Android app. The specific value-per-mode mapping below is
///    **confirmed against real hardware via read-only GET requests**,
///    each cross-checked against the physical NC button state reported
///    directly by the user (2026-07-29) — this is the trustworthy source;
///    an earlier attempt at mapping values by correlating the Android
///    capture's cycle order was wrong (off and ambientSound were swapped)
///    and was caught precisely because the GET-only re-test contradicted
///    it. See README "Protocolo Sony" for the full story.
///  - `batteryLevelRequestPayload`: **unresolved**. Tested in isolation,
///    got zero replies, and doesn't appear as a recognizable field in the
///    Android capture either — battery is very likely reported through a
///    standard Bluetooth mechanism (e.g. HFP battery reporting) rather
///    than this custom protocol, not through a payload we're missing here.
///  - Equalizer field (`equalizerFieldID` and its opcodes): **confirmed**
///    against two real packet captures (2026-07-29) — one cycling through
///    all 12 slots (mapping each to its factory band curve), one capturing
///    an actual band write while the user dragged one slider to its
///    extreme value (checksums verified by hand). See README
///    "Protocolo Sony" for the byte-level walkthrough. Two related but
///    distinct request/response pairs exist for this field:
///     - `0x56`/`0x57` (get/get-response): parameterless "what's active
///       right now" — this is what confirms a write actually landed.
///     - `0x58`/`0x59` (set/set-response): overloaded by payload length —
///       **this was gotten wrong once already, see below.**
///       A 4-byte payload (`58 00 <slot> 00`) *selects/activates* a slot
///       without touching its bands — this is what the real app sends for
///       **every** preset pick, including switching to Manual/Custom1/
///       Custom2/Off (confirmed against the capture of cycling all 12
///       slots — every single one used this 4-byte shape, factory presets
///       included). A 10-byte payload (`58 00 <slot> 06 <6 bands>`)
///       *writes band values* — confirmed only for live slider edits on a
///       custom slot (the capture of dragging one band to its extreme).
///       The two are NOT interchangeable: an earlier version of this code
///       used the 10-byte write to "activate" factory presets too (reusing
///       their known factory curve as the band values), which does write
///       real, audible band values, but the device then reports the
///       *active slot* as Manual rather than the intended preset — this
///       was reported as "picking a preset never updates the EQ label,
///       it's always stuck on Manual, but the sound does change" and
///       traced to exactly this. Use `selectEqualizerSlotPayload` for
///       preset selection and `setEqualizerPayload` only for actual band
///       writes.
enum SonyCommand {
    static let initDataType: UInt8 = 0x00
    static let ackDataType: UInt8 = 0x01
    static let commandDataType: UInt8 = 0x0c

    /// First step of the real app's connect handshake, sent via
    /// `commandDataType` (not the raw `initDataType` frame — that's a
    /// separate, lower-level packet sent before this one). Confirmed
    /// present at the very start of every real capture, before any
    /// feature field gets a reply.
    static let connectRequestPayload: [UInt8] = [0x00, 0x00]
    /// Second handshake step — a MAC-address query (`02 00`), answered
    /// with the device's MAC as an ASCII string via opcode `0x03`. Its
    /// response is irrelevant to us; sending it appears to be a
    /// precondition for the device answering the EQ field — the ANC field
    /// replied even when this preamble was skipped, but the EQ status GET
    /// (`0x56`) got no reply at all until this was added. See README
    /// "Protocolo Sony".
    static let deviceInfoRequestPayload: [UInt8] = [0x02, 0x00]

    static let batteryLevelRequestPayload: [UInt8] = [0x02, 0x02]

    // MARK: - Noise Cancelling field (confirmed)

    static let noiseCancellingFieldID: UInt8 = 0x17
    static let noiseCancellingGetOpcode: UInt8 = 0x66
    static let noiseCancellingGetResponseOpcode: UInt8 = 0x67
    static let noiseCancellingSetOpcode: UInt8 = 0x68
    static let noiseCancellingSetResponseOpcode: UInt8 = 0x69

    static var noiseCancellingStatusRequestPayload: [UInt8] {
        [noiseCancellingGetOpcode, noiseCancellingFieldID]
    }

    static func setNoiseCancellingModePayload(_ mode: SonyNoiseCancellingMode) -> [UInt8] {
        [noiseCancellingSetOpcode, noiseCancellingFieldID] + noiseCancellingModeValue(for: mode)
    }

    static func noiseCancellingModeValue(for mode: SonyNoiseCancellingMode) -> [UInt8] {
        switch mode {
        case .off: return [0x01, 0x00, 0x00, 0x01, 0x14]
        case .ambientSound: return [0x01, 0x01, 0x01, 0x01, 0x14]
        case .noiseCancelling: return [0x01, 0x01, 0x00, 0x01, 0x14]
        }
    }

    static func decodeNoiseCancellingMode(from value: [UInt8]) -> SonyNoiseCancellingMode? {
        for mode in SonyNoiseCancellingMode.allCases where noiseCancellingModeValue(for: mode) == value {
            return mode
        }
        return nil
    }

    // MARK: - Equalizer field (confirmed)

    static let equalizerFieldID: UInt8 = 0x00
    static let equalizerGetOpcode: UInt8 = 0x56
    static let equalizerGetResponseOpcode: UInt8 = 0x57
    static let equalizerSetOpcode: UInt8 = 0x58
    static let equalizerSetResponseOpcode: UInt8 = 0x59
    /// Byte count prefix a real write/activate payload carries — this is
    /// what distinguishes it from a preview-only probe (see type doc).
    static let equalizerBandCountByte: UInt8 = UInt8(SonyEqualizerBands.bandCount)

    /// Parameterless "what's active right now" request.
    static let equalizerStatusRequestPayload: [UInt8] = [equalizerGetOpcode, equalizerFieldID]

    /// Selects/activates `slot` without touching its bands — the real
    /// app's payload shape for every preset pick (see type doc).
    static func selectEqualizerSlotPayload(slot: SonyEqualizerSlot) -> [UInt8] {
        [equalizerSetOpcode, equalizerFieldID, slot.rawValue, 0x00]
    }

    /// Writes `bands` to `slot` and activates it. Only confirmed for
    /// actual custom band edits (dragging a slider) — see type doc for why
    /// this must not be used to "select" a factory preset.
    static func setEqualizerPayload(slot: SonyEqualizerSlot, bands: SonyEqualizerBands) -> [UInt8] {
        [equalizerSetOpcode, equalizerFieldID, slot.rawValue, equalizerBandCountByte] + bands.values
    }

    /// Decodes a full packet payload shaped like
    /// `[opcode, fieldID, slot, bandCount, band0...band5]` — i.e.
    /// `57 00 <slot> 06 <bands>` or `59 00 <slot> 06 <bands>`. Caller is
    /// expected to have already checked `payload[0]` is one of the
    /// equalizer response opcodes.
    static func decodeEqualizerState(from payload: [UInt8]) -> SonyEqualizerState? {
        guard payload.count == 4 + SonyEqualizerBands.bandCount,
              payload[1] == equalizerFieldID,
              payload[3] == equalizerBandCountByte,
              let slot = SonyEqualizerSlot(rawValue: payload[2])
        else { return nil }
        let bands = SonyEqualizerBands(values: Array(payload[4...]))
        return SonyEqualizerState(slot: slot, bands: bands)
    }
}
