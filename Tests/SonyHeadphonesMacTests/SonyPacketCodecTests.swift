import XCTest
@testable import SonyHeadphonesMac

final class SonyPacketCodecTests: XCTestCase {
    func testRoundTripsSimplePayload() {
        let packet = SonyPacket(dataType: 0x0c, sequenceNumber: 3, payload: [0x01, 0x02, 0x03])

        let encoded = SonyPacketCodec.encode(packet)
        let decoded = SonyPacketCodec.decode(encoded)

        XCTAssertEqual(decoded, packet)
    }

    func testRoundTripsEmptyPayload() {
        let packet = SonyPacket(dataType: 0x00, sequenceNumber: 0, payload: [])

        let encoded = SonyPacketCodec.encode(packet)
        let decoded = SonyPacketCodec.decode(encoded)

        XCTAssertEqual(decoded, packet)
    }

    func testEncodedFrameStartsAndEndsWithDelimiters() {
        let packet = SonyPacket(dataType: 0x01, sequenceNumber: 5, payload: [0xaa])
        let encoded = SonyPacketCodec.encode(packet)

        XCTAssertEqual(encoded.first, SonyPacketCodec.startByte)
        XCTAssertEqual(encoded.last, SonyPacketCodec.endByte)
    }

    func testRoundTripsPayloadContainingDelimiterBytes() {
        // Payload deliberately contains bytes that collide with the frame
        // delimiters/escape byte, to exercise byte-stuffing.
        let payload: [UInt8] = [
            SonyPacketCodec.startByte,
            SonyPacketCodec.endByte,
            SonyPacketCodec.escapeByte,
            0x00,
            0xff,
        ]
        let packet = SonyPacket(dataType: 0x0c, sequenceNumber: 9, payload: payload)

        let encoded = SonyPacketCodec.encode(packet)
        let decoded = SonyPacketCodec.decode(encoded)

        XCTAssertEqual(decoded, packet)
        // Between the outer delimiters, start/end bytes must only appear escaped.
        let interior = encoded.dropFirst().dropLast()
        let rawStartOccurrences = interior.filter { $0 == SonyPacketCodec.startByte }.count
        XCTAssertEqual(rawStartOccurrences, 0)
    }

    func testDecodeRejectsMissingDelimiters() {
        XCTAssertNil(SonyPacketCodec.decode([0x01, 0x02, 0x03]))
    }

    func testDecodeRejectsCorruptedChecksum() {
        let packet = SonyPacket(dataType: 0x0c, sequenceNumber: 1, payload: [0x10])
        var encoded = SonyPacketCodec.encode(packet)
        // Flip a bit in the last interior byte (the checksum) without updating it.
        let corruptIndex = encoded.count - 2
        encoded[corruptIndex] ^= 0xff

        XCTAssertNil(SonyPacketCodec.decode(encoded))
    }

    func testDecodeRejectsTruncatedFrame() {
        let packet = SonyPacket(dataType: 0x0c, sequenceNumber: 1, payload: [0x10, 0x20, 0x30])
        let encoded = SonyPacketCodec.encode(packet)
        let truncated = Array(encoded.dropLast(3)) + [SonyPacketCodec.endByte]

        XCTAssertNil(SonyPacketCodec.decode(truncated))
    }

    func testDifferentPayloadsProduceDifferentEncodings() {
        let a = SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 0, payload: [0x01]))
        let b = SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 0, payload: [0x02]))

        XCTAssertNotEqual(a, b)
    }
}
