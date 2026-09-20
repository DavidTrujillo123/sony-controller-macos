# SonyHeadphonesMac

Menu bar app for macOS that connects to a Sony WH-1000XM5 over Bluetooth
and controls it from the status bar: noise cancelling (Off / Ambient /
Noise Cancelling), equalizer (9 factory presets + 3 custom slots, 6 bands
each), volume, and battery level — all over Sony's proprietary RFCOMM
protocol, reverse-engineered from scratch (see
[`docs/PROTOCOL.md`](docs/PROTOCOL.md)). Shows an animated "connected" HUD
similar to AirPods, with the same 3D model at a smaller size inside the
menu itself. Also includes an internet radio section (random stations via
the free Radio Browser API) and Spotify playback controls, both
independent of whether the headphones are connected. Registers itself as
a login item on first launch, so after installing and running it once it
starts on its own every session.

![Menu demo](docs/demo.gif)

## Install (no Xcode required)

```sh
brew tap DavidTrujillo123/sony-controller-macos
brew trust --tap DavidTrujillo123/sony-controller-macos   # unofficial tap, trust it once
brew install --cask sony-controller-macos
```

The app isn't notarized (no Apple Developer account behind it), so
Gatekeeper may flag it as from an "unidentified developer". The Cask
already strips the quarantine attribute after installing, so it normally
opens without a prompt. If macOS still complains, right-click -> Open the
first time.

To uninstall: `brew uninstall --cask sony-controller-macos`.

## Development

Requirements:

- macOS 13+
- Xcode 15+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to regenerate
  `.xcodeproj` from `project.yml` (`brew install xcodegen`)

```sh
xcodegen generate
open SonyHeadphonesMac.xcodeproj
```

The `.xcodeproj` is generated and shouldn't be edited by hand: any config
change goes in `project.yml`, then run `xcodegen generate` again.

Build and test from the command line:

```sh
xcodebuild -project SonyHeadphonesMac.xcodeproj -scheme SonyHeadphonesMac -destination 'platform=macOS' build
xcodebuild -project SonyHeadphonesMac.xcodeproj -scheme SonyHeadphonesMac -destination 'platform=macOS' test
```

144 unit tests, all running without real Bluetooth/audio hardware — see
[`docs/PROTOCOL.md`](docs/PROTOCOL.md) for what's covered and what isn't,
plus the manual test checklist for hardware-dependent behavior.

## Cutting a release

```sh
scripts/release.sh 0.2.0
```

Builds Release, ad-hoc signs, packages the `.app`, uploads it as a GitHub
Release, and updates the Cask in the tap
(`DavidTrujillo123/homebrew-sony-controller-macos`) with the new version
and sha256. Requires `gh` authenticated and a local checkout of the tap at
`../homebrew-sony-controller-macos` (cloned automatically if missing).

## More details

- [`docs/PROTOCOL.md`](docs/PROTOCOL.md) — reverse-engineered Sony
  protocol (RFCOMM channel, framing, handshake, ANC/EQ opcodes,
  calibration notes), battery/Spotify/Radio implementation notes,
  architecture overview, and the manual hardware test checklist.
- [`CREDITS.md`](CREDITS.md) — 3D model license and attribution.
