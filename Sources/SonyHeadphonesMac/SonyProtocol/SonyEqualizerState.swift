import Foundation

/// The currently-active EQ slot and its band values, as last confirmed by
/// the device.
struct SonyEqualizerState: Equatable {
    let slot: SonyEqualizerSlot
    let bands: SonyEqualizerBands
}
