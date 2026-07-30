import Foundation

/// Framing for Sony's proprietary headphone protocol (sent over RFCOMM).
///
/// This envelope — start/end delimiter bytes, byte-stuffing escape for
/// bytes that collide with the delimiters, and a simple additive checksum —
/// is documented consistently across multiple independent community
/// reverse-engineering write-ups of Sony's "Headphones Connect" protocol
/// (used across several WH-1000X generations), so confidence in this layer
/// is reasonably high. What's genuinely unverified for this specific
/// WH-1000XM5 unit is which `dataType`/payload bytes mean what — see
/// `SonyCommand`.
///
/// Frame layout (before escaping): `[dataType][sequenceNumber][size: 4 bytes BE][payload][checksum]`
/// wrapped as: `startByte + escape(frame) + endByte`.
enum SonyPacketCodec {
    static let startByte: UInt8 = 0x3e
    static let endByte: UInt8 = 0x3c
    static let escapeByte: UInt8 = 0x3d
    private static let escapeXOR: UInt8 = 0x3d

    static func encode(_ packet: SonyPacket) -> [UInt8] {
        var body: [UInt8] = [packet.dataType, packet.sequenceNumber]
        let size = UInt32(packet.payload.count)
        body.append(UInt8((size >> 24) & 0xff))
        body.append(UInt8((size >> 16) & 0xff))
        body.append(UInt8((size >> 8) & 0xff))
        body.append(UInt8(size & 0xff))
        body.append(contentsOf: packet.payload)
        body.append(checksum(of: body))

        var framed: [UInt8] = [startByte]
        framed.append(contentsOf: escape(body))
        framed.append(endByte)
        return framed
    }

    /// Decodes a single complete frame (must start with `startByte` and end
    /// with `endByte`). Returns `nil` on any structural mismatch or
    /// checksum failure rather than throwing — malformed/unrecognized bytes
    /// are an expected occurrence while the protocol is being calibrated
    /// against real hardware.
    static func decode(_ framedBytes: [UInt8]) -> SonyPacket? {
        guard framedBytes.count >= 2,
              framedBytes.first == startByte,
              framedBytes.last == endByte else { return nil }

        let body = unescape(Array(framedBytes.dropFirst().dropLast()))
        // dataType(1) + sequenceNumber(1) + size(4) + checksum(1) = 7 minimum.
        guard body.count >= 7 else { return nil }

        let dataType = body[0]
        let sequenceNumber = body[1]
        let size = (UInt32(body[2]) << 24) | (UInt32(body[3]) << 16) | (UInt32(body[4]) << 8) | UInt32(body[5])

        let payloadStart = 6
        let payloadEnd = payloadStart + Int(size)
        guard payloadEnd < body.count, body.count == payloadEnd + 1 else { return nil }

        let payload = Array(body[payloadStart..<payloadEnd])
        let receivedChecksum = body[payloadEnd]
        guard receivedChecksum == checksum(of: Array(body[0..<payloadEnd])) else { return nil }

        return SonyPacket(dataType: dataType, sequenceNumber: sequenceNumber, payload: payload)
    }

    private static func checksum(of bytes: [UInt8]) -> UInt8 {
        bytes.reduce(UInt8(0)) { $0 &+ $1 }
    }

    private static func escape(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        for byte in bytes {
            if byte == startByte || byte == endByte || byte == escapeByte {
                result.append(escapeByte)
                result.append(byte ^ escapeXOR)
            } else {
                result.append(byte)
            }
        }
        return result
    }

    private static func unescape(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var iterator = bytes.makeIterator()
        while let byte = iterator.next() {
            if byte == escapeByte, let next = iterator.next() {
                result.append(next ^ escapeXOR)
            } else {
                result.append(byte)
            }
        }
        return result
    }
}
