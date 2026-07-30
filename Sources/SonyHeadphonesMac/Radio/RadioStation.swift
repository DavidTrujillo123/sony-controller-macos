import Foundation

/// A single internet radio station, as surfaced by the Radio Browser API.
struct RadioStation: Equatable, Identifiable {
    let id: String
    let name: String
    let country: String
    let streamURL: URL
}
