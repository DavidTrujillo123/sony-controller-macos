import Foundation

/// The six-band graphic EQ levels the WH-1000XM5 protocol works with.
/// Values are clamped to `0...20`, where `10` is the flat/center point —
/// confirmed against a real capture of a band being dragged to its
/// extreme (2026-07-29): `10 -> 9 -> 20` as the slider moved down then to
/// max. See README "Protocolo Sony".
struct SonyEqualizerBands: Equatable {
    static let bandCount = 6
    static let minValue: UInt8 = 0
    static let maxValue: UInt8 = 20
    static let centerValue: UInt8 = 10
    static let flat = SonyEqualizerBands(values: Array(repeating: centerValue, count: bandCount))

    let values: [UInt8]

    init(values: [UInt8]) {
        precondition(values.count == Self.bandCount, "SonyEqualizerBands needs exactly \(Self.bandCount) values")
        self.values = values.map { min(Self.maxValue, max(Self.minValue, $0)) }
    }
}
