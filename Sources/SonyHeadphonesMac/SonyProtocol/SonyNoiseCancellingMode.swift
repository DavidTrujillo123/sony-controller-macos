import Foundation

/// The three noise-control states the WH-1000XM5's physical NC button
/// cycles through. Byte encodings confirmed 2026-07-29 against a real
/// packet capture of the official "Sony | Headphones Connect" Android app
/// (see README "Protocolo Sony").
enum SonyNoiseCancellingMode: Equatable, CaseIterable {
    case off
    case noiseCancelling
    case ambientSound
}
