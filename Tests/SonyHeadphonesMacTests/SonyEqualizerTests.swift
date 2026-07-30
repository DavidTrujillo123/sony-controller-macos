import XCTest
@testable import SonyHeadphonesMac

final class SonyEqualizerBandsTests: XCTestCase {
    func testClampsValuesAboveMax() {
        let bands = SonyEqualizerBands(values: [255, 0, 10, 21, 20, 5])
        XCTAssertEqual(bands.values, [20, 0, 10, 20, 20, 5])
    }

    func testFlatIsAllCenterValues() {
        XCTAssertEqual(SonyEqualizerBands.flat.values, [10, 10, 10, 10, 10, 10])
    }
}

final class SonyEqualizerSlotTests: XCTestCase {
    func testRawValuesMatchConfirmedCapture() {
        // Confirmed 2026-07-29 against a real capture cycling through all
        // 12 slots in this exact order. See README "Protocolo Sony".
        XCTAssertEqual(SonyEqualizerSlot.off.rawValue, 0x00)
        XCTAssertEqual(SonyEqualizerSlot.bright.rawValue, 0x10)
        XCTAssertEqual(SonyEqualizerSlot.excited.rawValue, 0x11)
        XCTAssertEqual(SonyEqualizerSlot.mellow.rawValue, 0x12)
        XCTAssertEqual(SonyEqualizerSlot.relaxed.rawValue, 0x13)
        XCTAssertEqual(SonyEqualizerSlot.vocal.rawValue, 0x14)
        XCTAssertEqual(SonyEqualizerSlot.trebleBoost.rawValue, 0x15)
        XCTAssertEqual(SonyEqualizerSlot.bassBoost.rawValue, 0x16)
        XCTAssertEqual(SonyEqualizerSlot.speech.rawValue, 0x17)
        XCTAssertEqual(SonyEqualizerSlot.manual.rawValue, 0xa0)
        XCTAssertEqual(SonyEqualizerSlot.custom1.rawValue, 0xa1)
        XCTAssertEqual(SonyEqualizerSlot.custom2.rawValue, 0xa2)
    }

    func testOnlyCustomSlotsAreUserEditable() {
        XCTAssertTrue(SonyEqualizerSlot.manual.isUserEditable)
        XCTAssertTrue(SonyEqualizerSlot.custom1.isUserEditable)
        XCTAssertTrue(SonyEqualizerSlot.custom2.isUserEditable)
        for slot in SonyEqualizerSlot.allCases where !slot.isUserEditable {
            XCTAssertNotNil(slot.factoryBands, "Factory preset \(slot) should have a known default curve")
        }
    }

    func testCustomSlotsHaveNoFixedFactoryBands() {
        XCTAssertNil(SonyEqualizerSlot.manual.factoryBands)
        XCTAssertNil(SonyEqualizerSlot.custom1.factoryBands)
        XCTAssertNil(SonyEqualizerSlot.custom2.factoryBands)
    }
}

final class SonyCommandEqualizerTests: XCTestCase {
    func testSetEqualizerPayloadMatchesConfirmedWireFormat() {
        // Confirmed byte-for-byte (checksum verified by hand) against a
        // real capture of the user dragging Custom 1's band[1] to max.
        let payload = SonyCommand.setEqualizerPayload(
            slot: .custom1,
            bands: SonyEqualizerBands(values: [0x0a, 0x14, 0x0a, 0x0a, 0x0a, 0x0a])
        )
        XCTAssertEqual(payload, [0x58, 0x00, 0xa1, 0x06, 0x0a, 0x14, 0x0a, 0x0a, 0x0a, 0x0a])
    }

    func testEqualizerStatusRequestPayloadIsGetOpcodePlusFieldID() {
        XCTAssertEqual(SonyCommand.equalizerStatusRequestPayload, [0x56, 0x00])
    }

    /// Confirmed against the capture of cycling through all 12 slots —
    /// every single preset pick (factory presets included) used this exact
    /// 4-byte shape, never the 6-band write. Regression coverage for the
    /// "preset picker always ends up on Manual" bug.
    func testSelectEqualizerSlotPayloadMatchesConfirmedWireFormat() {
        XCTAssertEqual(SonyCommand.selectEqualizerSlotPayload(slot: .bright), [0x58, 0x00, 0x10, 0x00])
        XCTAssertEqual(SonyCommand.selectEqualizerSlotPayload(slot: .manual), [0x58, 0x00, 0xa0, 0x00])
        XCTAssertEqual(SonyCommand.selectEqualizerSlotPayload(slot: .off), [0x58, 0x00, 0x00, 0x00])
    }

    func testDecodeEqualizerStateRoundTripsThroughSetPayload() {
        let bands = SonyEqualizerBands(values: [1, 2, 3, 4, 5, 6])
        let setPayload = SonyCommand.setEqualizerPayload(slot: .custom2, bands: bands)
        // A get-response for the same slot echoes the same shape, just
        // with the get-response opcode instead of set.
        let responsePayload = [SonyCommand.equalizerGetResponseOpcode] + setPayload.dropFirst()

        let decoded = SonyCommand.decodeEqualizerState(from: responsePayload)

        XCTAssertEqual(decoded, SonyEqualizerState(slot: .custom2, bands: bands))
    }

    func testDecodeEqualizerStateRejectsWrongBandCount() {
        let malformed: [UInt8] = [0x57, 0x00, 0xa1, 0x06, 0x0a, 0x0a] // only 2 bands instead of 6
        XCTAssertNil(SonyCommand.decodeEqualizerState(from: malformed))
    }

    func testDecodeEqualizerStateRejectsUnknownSlot() {
        let unknownSlot: [UInt8] = [0x57, 0x00, 0xff, 0x06, 0x0a, 0x0a, 0x0a, 0x0a, 0x0a, 0x0a]
        XCTAssertNil(SonyCommand.decodeEqualizerState(from: unknownSlot))
    }
}
