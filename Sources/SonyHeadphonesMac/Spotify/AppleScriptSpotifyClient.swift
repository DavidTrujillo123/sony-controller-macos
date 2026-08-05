import Foundation

/// Drives the real Spotify desktop app via AppleScript. Not unit tested
/// directly — it requires Spotify actually installed/running and the
/// user's one-time Automation permission grant; covered by manual
/// verification (see README). `SpotifyController`'s tests use a fake.
struct AppleScriptSpotifyClient: SpotifyClient {
    private static let fieldSeparator = "|||"

    /// Both time values cross the bridge as **integer milliseconds**, and
    /// are converted here. Formatting a `real` with `as string` would go
    /// through the user's locale, so a machine using `,` as the decimal
    /// separator would hand back "12,345" and parse as garbage; integers
    /// have no separator to disagree about.
    ///
    /// `duration` is already in milliseconds — that's Spotify's own unit
    /// for it, unlike `player position`, which is in seconds.
    func fetchState() -> SpotifyPlaybackState? {
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                set playerState to player state as string
                try
                    set positionMs to (player position * 1000) as integer
                on error
                    set positionMs to 0
                end try
                try
                    set trackName to name of current track
                    set trackArtist to artist of current track
                    set trackAlbum to album of current track
                    set durationMs to (duration of current track) as integer
                on error
                    set trackName to ""
                    set trackArtist to ""
                    set trackAlbum to ""
                    set durationMs to 0
                end try
                return playerState & "\(Self.fieldSeparator)" & trackName & "\(Self.fieldSeparator)" & trackArtist & "\(Self.fieldSeparator)" & trackAlbum & "\(Self.fieldSeparator)" & (positionMs as string) & "\(Self.fieldSeparator)" & (durationMs as string)
            end tell
        else
            return "not_running"
        end if
        """
        guard let result = run(script) else { return nil }
        if result == "not_running" { return .notRunning }

        let parts = result.components(separatedBy: Self.fieldSeparator)
        guard parts.count == 6 else { return nil }
        let durationSeconds = (Double(parts[5]) ?? 0) / 1000
        return SpotifyPlaybackState(
            isRunning: true,
            isPlaying: parts[0] == "playing",
            trackName: parts[1].isEmpty ? nil : parts[1],
            artistName: parts[2].isEmpty ? nil : parts[2],
            albumName: parts[3].isEmpty ? nil : parts[3],
            position: (Double(parts[4]) ?? 0) / 1000,
            duration: durationSeconds > 0 ? durationSeconds : nil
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

    /// `player position` is assigned in seconds (the one place Spotify
    /// doesn't use milliseconds). Sent with the decimal point spelled out
    /// via string interpolation from Swift, so it never depends on the
    /// AppleScript side's locale.
    func seek(toSeconds seconds: Double) {
        runIfRunning("set player position to \(String(format: "%.3f", max(seconds, 0)))")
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

    /// A fresh `NSAppleScript` per call, deliberately: it isn't thread-safe
    /// and this is called from a detached task, so a cached instance would
    /// be shared across threads. Compiling these few lines costs a
    /// fraction of the Apple Event round trip that dominates either way.
    @discardableResult
    private func run(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        guard errorInfo == nil else { return nil }
        return result.stringValue
    }
}
