import Foundation

/// Drives the real Spotify desktop app via AppleScript. Not unit tested
/// directly — it requires Spotify actually installed/running and the
/// user's one-time Automation permission grant; covered by manual
/// verification (see README). `SpotifyController`'s tests use a fake.
struct AppleScriptSpotifyClient: SpotifyClient {
    private static let fieldSeparator = "|||"

    func fetchState() -> SpotifyPlaybackState? {
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                set playerState to player state as string
                try
                    set trackName to name of current track
                    set trackArtist to artist of current track
                on error
                    set trackName to ""
                    set trackArtist to ""
                end try
                return playerState & "\(Self.fieldSeparator)" & trackName & "\(Self.fieldSeparator)" & trackArtist
            end tell
        else
            return "not_running"
        end if
        """
        guard let result = run(script) else { return nil }
        if result == "not_running" { return .notRunning }

        let parts = result.components(separatedBy: Self.fieldSeparator)
        guard parts.count == 3 else { return nil }
        return SpotifyPlaybackState(
            isRunning: true,
            isPlaying: parts[0] == "playing",
            trackName: parts[1].isEmpty ? nil : parts[1],
            artistName: parts[2].isEmpty ? nil : parts[2]
        )
    }

    func playPause() {
        runIfRunning("playpause")
    }

    func nextTrack() {
        runIfRunning("next track")
    }

    func previousTrack() {
        runIfRunning("previous track")
    }

    /// Sending an Apple Event to an app by name launches it if it isn't
    /// already running — guard every write action so tapping a control
    /// while Spotify is closed doesn't unexpectedly launch it.
    private func runIfRunning(_ command: String) {
        _ = run("""
        if application "Spotify" is running then
            tell application "Spotify" to \(command)
        end if
        """)
    }

    @discardableResult
    private func run(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        guard errorInfo == nil else { return nil }
        return result.stringValue
    }
}
