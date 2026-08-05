import Foundation

/// Abstracts talking to the Spotify desktop app, so `SpotifyController` is
/// unit-testable with a fake. Real implementation drives Spotify via
/// AppleScript (its scripting dictionary is stable, public, and doesn't
/// need Spotify's own Web API/OAuth for basic playback control).
///
/// Methods block their caller thread (AppleScript IPC isn't async) —
/// `SpotifyController` is responsible for calling these off the main
/// thread. `Sendable` since they cross into a detached `Task`.
protocol SpotifyClient: Sendable {
    func fetchState() -> SpotifyPlaybackState?
    func playPause()
    func nextTrack()
    func previousTrack()
    /// Jumps to `seconds` into the current track.
    func seek(toSeconds seconds: Double)
}
