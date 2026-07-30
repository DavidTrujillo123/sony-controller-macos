import Foundation

struct SpotifyPlaybackState: Equatable {
    let isRunning: Bool
    let isPlaying: Bool
    let trackName: String?
    let artistName: String?

    static let notRunning = SpotifyPlaybackState(isRunning: false, isPlaying: false, trackName: nil, artistName: nil)
}
