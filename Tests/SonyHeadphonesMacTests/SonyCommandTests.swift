import XCTest
@testable import SonyHeadphonesMac

final class SonyCommandTests: XCTestCase {
    func testNoiseCancellingModeValuesMatchConfirmedHardwareReadings() {
        // Confirmed via read-only GET requests against a real WH-1000XM5,
        // each cross-checked against the physical NC button state reported
        // directly by the user (2026-07-29). See SonyCommand's doc comment
        // for why this — not the Android capture's cycle order — is the
        // trustworthy source.
        XCTAssertEqual(SonyCommand.noiseCancellingModeValue(for: .off), [0x01, 0x00, 0x00, 0x01, 0x14])
        XCTAssertEqual(SonyCommand.noiseCancellingModeValue(for: .ambientSound), [0x01, 0x01, 0x01, 0x01, 0x14])
        XCTAssertEqual(SonyCommand.noiseCancellingModeValue(for: .noiseCancelling), [0x01, 0x01, 0x00, 0x01, 0x14])
    }

    func testDecodeNoiseCancellingModeRoundTripsForAllModes() {
        for mode in SonyNoiseCancellingMode.allCases {
            let value = SonyCommand.noiseCancellingModeValue(for: mode)
            XCTAssertEqual(SonyCommand.decodeNoiseCancellingMode(from: value), mode)
        }
    }

    func testDecodeNoiseCancellingModeReturnsNilForUnrecognizedValue() {
        XCTAssertNil(SonyCommand.decodeNoiseCancellingMode(from: [0xff, 0xff]))
    }

    func testSetNoiseCancellingModePayloadStartsWithSetOpcodeAndFieldID() {
        let payload = SonyCommand.setNoiseCancellingModePayload(.ambientSound)

        XCTAssertEqual(payload[0], SonyCommand.noiseCancellingSetOpcode)
        XCTAssertEqual(payload[1], SonyCommand.noiseCancellingFieldID)
        XCTAssertEqual(Array(payload[2...]), SonyCommand.noiseCancellingModeValue(for: .ambientSound))
    }

    func testNoiseCancellingStatusRequestPayloadIsGetOpcodePlusFieldID() {
        XCTAssertEqual(
            SonyCommand.noiseCancellingStatusRequestPayload,
            [SonyCommand.noiseCancellingGetOpcode, SonyCommand.noiseCancellingFieldID]
        )
    }
}
