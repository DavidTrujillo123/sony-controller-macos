import Foundation

struct SpotifyPlaybackState: Equatable {
    let isRunning: Bool
    let isPlaying: Bool
    let trackName: String?
    let artistName: String?
    let albumName: String?
    /// How far into the current track playback is, in seconds.
    let position: Double
    /// Length of the current track in seconds, `nil` when Spotify has no
    /// track loaded (or reported something unusable).
    let duration: Double?

    init(
        isRunning: Bool,
        isPlaying: Bool,
        trackName: String?,
        artistName: String?,
        albumName: String? = nil,
        position: Double = 0,
        duration: Double? = nil
    ) {
        self.isRunning = isRunning
        self.isPlaying = isPlaying
        self.trackName = trackName
        self.artistName = artistName
        self.albumName = albumName
        self.position = position
        self.duration = duration
    }

    static let notRunning = SpotifyPlaybackState(isRunning: false, isPlaying: false, trackName: nil, artistName: nil)
}
