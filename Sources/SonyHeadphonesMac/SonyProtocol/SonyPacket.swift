import Foundation

/// A decoded Sony vendor-protocol packet: a command/notification type, a
/// sequence number, and an opaque payload whose meaning depends on
/// `dataType` (see `SonyCommand`).
struct SonyPacket: Equatable {
    let dataType: UInt8
    let sequenceNumber: UInt8
    let payload: [UInt8]
}
