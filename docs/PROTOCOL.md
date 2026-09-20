# Sony protocol & implementation notes

Deep-dive reference split out of the main README to keep that one short.
Covers the reverse-engineered Sony RFCOMM protocol, the equalizer field
layout, battery handling, Spotify/Radio implementation notes, and the
manual test checklist.

## Architecture

```
Sources/SonyHeadphonesMac/
  Bluetooth/
    BluetoothDeviceInfo.swift          — data struct (name, address)
    SonyDeviceMatcher.swift            — pure logic: is this name a WH-1000XM5?
    BluetoothConnectionWatching.swift  — protocol (lets tests inject a fake)
    IOBluetoothConnectionWatcher.swift — real implementation via IOBluetooth
  State/
    HeadphoneConnectionState.swift     — state enum (disconnected / connected)
    HeadphoneStateStore.swift          — ObservableObject: watcher events -> state
    VolumeController.swift             — ObservableObject: ties connection <-> volume, retries lookup
  UI/
    ConnectionHUDView.swift            — animated HUD SwiftUI view
    HUDWindowController.swift          — borderless/non-activating NSPanel hosting the HUD
    MenuBarContentView.swift           — status bar menu content
    NoiseControlView.swift             — ANC segmented control (Control Center style)
    EqualizerControlView.swift         — preset picker + 6 band sliders for custom slots
  App/
    AppDelegate.swift                  — wires store <-> HUD, starts/stops watcher and login item
    SonyHeadphonesMacApp.swift         — entry point (MenuBarExtra)
    LoginItemStatus.swift              — login item state enum
    LoginItemDecision.swift            — pure logic: does it need to register?
    LoginItemRegistering.swift         — protocol (lets tests inject a fake)
    SMAppServiceLoginItem.swift        — real implementation via ServiceManagement
    LoginItemController.swift          — ObservableObject: exposes isEnabled and toggle()
  Audio/
    SonyAudioDeviceLocating.swift      — protocol: find the WH-1000XM5's AudioDeviceID
    CoreAudioSonyDeviceLocator.swift   — real implementation (enumerates CoreAudio devices)
    AudioVolumeControlling.swift       — protocol: read/write/observe volume
    CoreAudioVolumeService.swift       — real implementation (virtual master volume)
  SonyProtocol/
    SonyPacket.swift                   — struct: decoded packet (dataType, seq, payload)
    SonyPacketCodec.swift              — pure framing: delimiters/escaping/checksum (high confidence)
    SonyCommand.swift                  — ANC/EQ opcodes, confirmed against hardware/captures
    SonyNoiseCancellingMode.swift      — enum of the 3 ANC modes
    SonyEqualizerSlot.swift            — enum of the 12 EQ slots + their factory curves
    SonyEqualizerBands.swift           — struct of 6 band values (0-20, clamped)
    SonyEqualizerState.swift           — struct: active slot + its current bands
    SonyRFCOMMChannelConnecting.swift  — protocol (lets tests inject a fake)
    IOBluetoothSonyChannel.swift       — real implementation: SDP query + IOBluetoothRFCOMMChannel
    SonyDeviceProtocolClient.swift     — orchestrator: reusable session + handshake + ack + raw byte log
  Spotify/
    SpotifyPlaybackState.swift         — data struct (state, track, artist, album, position, duration)
    SpotifyClient.swift                — protocol (lets tests inject a fake)
    AppleScriptSpotifyClient.swift     — real implementation: AppleScript against the desktop app
    SpotifyController.swift            — ObservableObject: adaptive polling + locally interpolated position
  Radio/
    RadioStation.swift                 — data struct (name, country, stream URL)
    RadioStationProviding.swift        — protocol (lets tests inject a fake)
    RadioBrowserClient.swift           — real implementation: free radio-browser.info API
    RadioAudioPlaying.swift            — playback protocol (lets tests inject a fake)
    AVPlayerRadioAudioPlayer.swift     — real implementation via AVPlayer
    RadioController.swift             — ObservableObject: fetch/play + simple back/forward history
  Battery/
    SonyBatteryLevelProviding.swift     — protocol (lets tests inject a fake)
    IOBluetoothBatteryLevelReader.swift — real implementation: IOBluetoothDevice private selector
    BatteryLevelController.swift        — ObservableObject: periodic refresh + "not synced yet" 0% handling

Resources/
  Sony_WH-1000XM5.usdz                 — 3D model (see CREDITS.md)
```

All business logic (device matching, state machine, login-item
registration decision) sits behind protocols, so it's tested without real
Bluetooth and without touching the real login item registry. The layers
that do touch external systems — `IOBluetoothConnectionWatcher`
(Bluetooth), `SMAppServiceLoginItem` (ServiceManagement),
`CoreAudioSonyDeviceLocator`/`CoreAudioVolumeService` (CoreAudio), and
`IOBluetoothSonyChannel` (RFCOMM) — have no automated tests since they
need real hardware/daemons; they're validated with the manual checklist
below. All the orchestration around them is covered with injected fakes:
`VolumeController` (lookup retries, 0-1 clamping, disconnection, external
volume changes), `SonyDeviceProtocolClient` (handshake -> battery -> ANC
ordering, sequence numbers, fragmented-frame reassembly, corrupt-frame
handling, disconnection, session reuse and its automatic retry),
`BatteryLevelController` (the "not synced yet" `0` handling, failed reads
that don't wipe the level), and `SpotifyController` (position
interpolation, optimistic command updates, clamped seeking, polling
cadence depending on whether the menu is open). Sony protocol framing
(`SonyPacketCodec`) has exhaustive round-trip tests, including bytes that
collide with the delimiters. The 3D model also has automated coverage:
normalization (centering/scaling) is tested with pure math in
`Model3DFittingTests`, and `HeadphoneModel3DResourceTests` confirms the
`.usdz` is packaged correctly and that SceneKit can parse it — the only
thing left outside CI is visually verifying the render itself.

## Sony protocol

`SonyCommand.swift` implements reading and **writing** the noise
cancelling mode. Tested live against a real WH-1000XM5 on 2026-07-29,
including a real mode change confirmed by the user across all 3 states.

### Confirmed against real hardware

- **Correct channel**: the RFCOMM service named **"Serial HPC"** (not the
  first one listed in the SDP, nor "GSOUND_BT_CONTROL", nor "Airoha_APP" —
  all three were tried and only "Serial HPC" responds).
  `IOBluetoothSonyChannel` already prioritizes it by default.
- **Framing** (`SonyPacketCodec`): confirmed bidirectionally — checksums
  on real device responses validate correctly against our implementation,
  including a real byte-stuffing case (checksum `0x3c` escaped as `3d 01`).
- **Handshake**: the device responds to our init packet (`dataType=0x00`,
  empty payload) with `dataType=0x01, seq=0, payload=[]`.
- **ACK**: the device retransmits its own packets every ~1s if they're not
  acknowledged. `SonyDeviceProtocolClient` replies with an ack
  (`dataType=0x01`, same sequence number, empty payload) to anything it
  receives that isn't already an ack.
- **Noise cancelling field**: field ID `0x17`, with four consecutive
  opcodes — `0x66` GET, `0x67` GET-response, `0x68` SET, `0x69`
  SET-response — confirmed both against a real capture of the official
  Android app's traffic and against direct read/write testing. The value
  (5 bytes) per mode:

  | Value | Mode |
  |---|---|
  | `01 00 00 01 14` | Off |
  | `01 01 01 01 14` | Ambient Sound |
  | `01 01 00 01 14` | Noise Cancelling |

  `SonyCommand.noiseCancellingModeValue(for:)` /
  `decodeNoiseCancellingMode(from:)` encapsulate this table;
  `setNoiseCancellingModePayload(_:)` builds the full SET command.

### How these values were derived (in case another model needs recalibrating)

1. **Real capture of the official app's traffic**: with "Bluetooth HCI
   snoop log" enabled on an Android device (Settings -> Developer options
   -> enable it, or `adb shell settings put global bluetooth_btsnoop_default_mode full`
   + restart Bluetooth), the "Sony | Headphones Connect" app was used to
   change modes a couple of times, the log was extracted with
   `adb bugreport` (contains `FS/data/log/bt/btsnoop_hci.log`), and
   analyzed with `tshark -r btsnoop_hci.log -Y "btrfcomm.channel==9 && btrfcomm.len>0" -T fields -e frame.number -e frame.time_relative -e frame.p2p_dir -e data.data`.
   This confirmed the channel, the framing, and the existence of the
   GET/GET-response/SET/SET-response opcode pattern for field `0x17` —
   but **not** the exact value-to-mode mapping, since it wasn't certain
   which mode the captured cycle started in.
2. **First mapping attempt (wrong)**: assumed the physical button's cycle
   started at NC (factory order NC -> Ambient -> Off), which turned out
   **incorrect** — Off and Ambient were swapped.
3. **How the error was caught**: instead of trusting the assumed order,
   **pure GET reads** were done (no writes) while the user explicitly and
   confidently confirmed which physical mode they were in at that exact
   moment ("ambient mode 100%", then switched with the physical button and
   confirmed "off mode", then "noise cancelling"). Each read was checked
   directly against the user's confirmation, with no write command
   involved — that's what exposed the contradiction and allowed fixing
   the table.
4. **Final validation**: with the corrected table, a real write test was
   repeated (`--set-anc-ambient`) and the user confirmed audibly that the
   mode changed correctly.

Lesson for recalibrating on another model/firmware: **pure GET reads,
cross-checked against an explicit physical confirmation from the user at
the exact moment of the read, are the only reliable source** — any
mapping derived from an "assumed button-cycle order" or from confirmations
made *after* a write command (which might not have worked) should be
treated with suspicion until verified this way.

### Latency of a mode change

A mode change (ANC or EQ) used to take ~1.5-2s (~2.3s for EQ). Almost none
of that was the protocol itself: it was **reconnecting**. Every action
opened a new RFCOMM connection and closed it ~2s later, so every single
one paid the full sequence again: closing the previous channel (0.5s wait
for the Bluetooth stack to actually release it) + SDP query + opening the
channel + 3-frame handshake + a fixed wait before the first command. The
command itself is one round trip.

Two changes, and order matters because the first one is what wins:

1. **The session is reused** (`SonyDeviceProtocolClient.runWithSession`).
   If the channel is already open and handshaken against that same
   device, the action skips SDP, opening, handshake, and the wait, and
   goes straight through. The channel now closes after 2 minutes of
   inactivity instead of 2s after every command, which is what guaranteed
   that *no* action could ever build on the previous one. From the second
   action onward — i.e. the normal case: menu open, user trying different
   modes — it costs one round trip.
2. **The pre-command wait went from fixed to a ceiling**
   (`waitForDeviceReply`). The 800ms calibrated against real hardware are
   still there, but as a limit: if the headphones already answered the
   handshake, there's nothing to wait for and it continues right away.
   This is safer than simply lowering the number (400ms failed 1 in 4
   times in the 2026-07-30 calibration) because it doesn't guess: it waits
   for evidence the device is caught up, and only falls back to the 800ms
   if it says nothing.

Measured against the real WH-1000XM5 (2026-08-03, `--anc-cycle-test`, from
"Requesting X..." to the headphones' confirmation), with the session
already warm:

| Change            | Before    | Now   |
|-------------------|-----------|-------|
| `off`             | ~1.5-1.6s | 54 ms |
| `ambientSound`    | ~1.5-1.6s | 42 ms |
| `noiseCancelling` | ~1.5-1.6s | 43 ms |
| `off`             | ~1.5-1.6s | 49 ms |

4/4 applied on the first try. The first change after connecting (or after
the inactivity close) still pays the cold connection — that can't be
avoided, only stopped from being paid on every single action.

The risk introduced by keeping the channel open is that an RFCOMM channel
can die without `rfcommChannelClosed` ever firing, so it looks alive but
swallows everything written to it. That's why a reused session uses a much
shorter confirmation timeout (2.5s instead of 6s), and if it expires the
app **closes the session and retries the same command cold, once**,
without the user noticing. The retry has no session left to reuse, so it
can't loop.

Side effect also fixed along the way: `rfcommChannelClosed` now verifies
that the channel that closed is the one the app is currently using. Both
an explicit `disconnect()` and the close that precedes a reconnect
deliver that callback for an already-discarded channel, and it could
arrive *after* a new channel was already open — silently invalidating it.

### Unsolved

- **Battery**: `batteryLevelRequestPayload` (`[0x02, 0x02]`) gets no
  response, tried several times in isolation, and doesn't show up as a
  recognizable field in the Android capture either — this path was
  abandoned. **Solved a different way**: see "Battery" below — the
  proprietary protocol wasn't needed for it at all.
- Field `0xc9,0x01` (opcodes `0xc8`/`0xc9`) turned out to be a list of
  configurable options for the custom button (strings `"opNC"`, `"opASM"`,
  `"opNCASMOff"`, `"keyCustomBtn"` were seen) — not useful for reading live
  state, investigated and dropped.

## Equalizer (confirmed)

Field `0x00`, same opcode scheme as ANC but with one quirk: opcode `0x58`
is overloaded depending on payload length.

- **`0x56` / `0x57`** (get / get-response, no parameters): "which slot is
  active right now, and with what bands?" — `57 00 <slot> 06 <6 bands>`.
  This is the real confirmation that a write was applied.
- **`0x58` with a 4-byte payload** (`58 00 <slot> 00`): *previews* a
  factory preset's curve without activating it (what the app does while
  you browse the preset list). Response: `59 00 <slot> 06 <6 bands>`.
- **`0x58` with a 10-byte payload** (`58 00 <slot> 06 <6 bands>`):
  **writes and activates** — used both to save a custom band and (by
  analogy, not independently verified) to activate a factory preset by
  sending it its own known curve.

Verified with two real captures (2026-07-29): one cycling through all 12
slots (confirms the full mapping below), another capturing a real band
drag to its extreme — checksums verified by hand on both.

| Slot | Code | Factory curve (6 bands, 10=flat) |
|---|---|---|
| Off | `0x00` | `0a 0a 0a 0a 0a 0a` |
| Bright | `0x10` | `09 0a 0f 11 11 13` |
| Excited | `0x11` | `12 09 0b 0a 0d 0f` |
| Mellow | `0x12` | `07 09 08 07 06 04` |
| Relaxed | `0x13` | `01 07 09 07 05 02` |
| Vocal | `0x14` | `0a 10 0e 0c 0d 09` |
| Treble Boost | `0x15` | `0a 0a 0a 0c 10 14` |
| Bass Boost | `0x16` | `11 0a 0a 0a 0a 0a` |
| Speech | `0x17` | `00 0e 0d 0b 0c 00` |
| Manual | `0xa0` | (no fixed curve, editable) |
| Custom 1 | `0xa1` | (no fixed curve, editable) |
| Custom 2 | `0xa2` | (no fixed curve, editable) |

**Not independently verified**: whether writing a factory preset's own
curve to its own slot really "activates" it the same way it does for
custom slots — this is a reasonable inference by analogy, not something
tested byte-for-byte like Custom 1 was. If picking a factory preset from
the menu doesn't apply audibly, start there.

### Tools to keep exploring

```sh
# Probe (read-only) with the WH-1000XM5 connected:
APP=$(find ~/Library/Developer/Xcode/DerivedData -maxdepth 1 -iname "SonyHeadphonesMac-*")/Build/Products/Debug/SonyHeadphonesMac.app
"$APP/Contents/MacOS/SonyHeadphonesMac" --probe-sony-anc-only
"$APP/Contents/MacOS/SonyHeadphonesMac" --probe-sony-battery-only

# Change ANC mode (real write):
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-off
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-ambient
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-nc
```

Leave 20-30s between reconnects if you're repeating this — reconnecting
too fast seems to affect response reliability.

## Battery

Doesn't use the Sony proprietary protocol — solved via `IOBluetoothDevice`,
which exposes a private (undocumented, not declared in the public header)
selector `batteryPercentSingle` that returns the real charge percentage.
It's the same internal mechanism macOS already uses to show battery for
compatible Bluetooth accessories (e.g. the left/right/case breakdown for
AirPods in System Settings uses the sibling selectors:
`batteryPercentLeft`/`batteryPercentRight`/`batteryPercentCase`). Confirmed
live against the real WH-1000XM5 (2026-07-30): returns the correct level
without opening any RFCOMM channel. Since it's a private API, access is
cautious: `responds(to:)` is checked before calling, and any value outside
`0...100` is treated as "unavailable" instead of trusted blindly — if
Apple changes or removes the selector in a future macOS version, the app
simply stops showing the data instead of crashing. Refreshed every 60s
while the headphones are connected (battery drains over time, unlike
ANC/EQ which don't change on their own).

### The stuck-at-0%

macOS returns `0` while its own battery handshake with the headphones is
out of sync, and that happens a lot more often than just on connect: also
on waking the Mac, after a power cycle of the headphones, and after
re-pairing. The reported bug ("sometimes stuck at 0%") was exactly that:
that `0` was being published as if it were a real reading.

Now a `0` is treated as **"not known yet"**, not as data, and is only
trusted once it repeats:

- **Nothing is published during warm-up** while it keeps returning `0`.
  Before, it was published on every attempt, so the badge said "0%" for
  the entire minute of retries — exactly the reported symptom. A badge
  that appears a few seconds late reads much better than one that's
  confident and wrong. A `0` that survives all 30 attempts is shown: at
  that point a genuinely dead battery is the most likely explanation.
- **The same rule applies during normal operation**, not just on connect —
  which is where the zeros from waking up or a power cycle land. A `0`
  mid-session doesn't replace a good level until it repeats.
- **A failed read (`nil`) no longer clears the level.** The reader spawns
  a helper process; a single failed `spawn` says nothing about the
  battery, but it used to blank the badge until the next poll, a minute
  later.
- **While there's no reliable reading, it retries every 2s**, not every
  60s. The long interval is for once there's already a good value.
- **Waking the Mac forces a `refreshNow()`** (and re-polls ANC/EQ, and
  drops the RFCOMM session on sleep). None of that arrives as a connection
  event, so it used to go stale until something else shook it loose.

## Spotify

Independent from the Sony section: controls whatever Spotify is doing,
like any other menu bar widget. Via AppleScript (its dictionary is
stable, public, and doesn't need the Web API or OAuth for basic control).

Every read and every write is an Apple Event, too expensive to fire at the
rate a progress bar would need. The solution has three parts:

- **Position is interpolated locally.** Once we know where the track is,
  position is a clock: it advances every 250ms in-process and gets
  re-anchored on every poll. It moves smoothly without asking Spotify
  several times a second.
- **Commands apply immediately and get confirmed later.** What made the
  buttons feel slow wasn't the Apple Event (tens of ms) but the UI showing
  the old state until the next poll. Tapping play/pause changes the icon
  right away; the confirmation poll (200ms later, since Spotify doesn't
  reflect the command instantly) corrects it if needed.
- **Polling cadence adapts.** 1s with the menu open, 15s closed — nobody's
  reading the track name while the menu isn't visible, and the app runs
  all day. Opening the menu forces an immediate poll instead of waiting
  out the long interval.

The progress bar is draggable (`set player position to`). While dragging
it sends the finger's position, not the controller's, so the thumb
doesn't fight the time running underneath; only one seek is sent on
release, not one per pixel.

The detail that's easy to get wrong: Spotify reports
`duration of current track` in **milliseconds** and `player position` in
**seconds**. Both cross the bridge as milliseconds, as integers, on
purpose — formatting a `real` as a string goes through the user's locale,
so a machine with `,` as the decimal separator would return "12,345" and
that would parse as garbage.

## Radio

Independent from the Sony section (doesn't require the headphones to be
connected — it just plays through whatever system audio output is
currently active). Uses the [Radio Browser API](https://api.radio-browser.info/),
free and keyless — it only asks to be identified via `User-Agent`. "Next"
requests a new random station; "Previous" goes back through the already
visited history without hitting the network again; requesting a new
station after going back discards the abandoned "forward" branch (normal
browser-history semantics). Playback via `AVPlayer` over the resolved
stream URL (`url_resolved`, falling back to `url` if it's empty).

## Manual test checklist (with a real WH-1000XM5)

1. Pair the WH-1000XM5 from System Settings > Bluetooth (once).
2. Open the app (`open` the built `.app`, or Run from Xcode). The
   headphones icon should appear in the menu bar, with no Dock icon.
3. Turn on the already-paired WH-1000XM5 (or reconnect from Settings) ->
   the HUD should appear top-center with the device name. The 3D model
   pops in with a small bounce and does a full 360° turn in ~3s (so it
   reads as 3D), and the whole HUD disappears on its own after ~4s.
4. Turn off or disconnect the WH-1000XM5 -> the menu icon should go back
   to "disconnected" (no HUD shown, that's intentional in phase 1).
5. Reconnect -> the HUD should reappear (verifies the watcher
   re-subscribes correctly after a full cycle).
6. Connect some AirPods or any other Bluetooth device -> should **not**
   trigger the HUD or change the menu state (verifies `SonyDeviceMatcher`
   filtering).
7. Quit the app via "Quit" in the menu and reopen it with the WH-1000XM5
   already connected -> the HUD/state should reflect "connected"
   immediately on launch (covers the `pairedDevices()` already-connected
   path).
8. Log out (or restart) and back in -> the app should open on its own,
   with no Dock icon, and detect the headphones if already connected,
   with no action from the user. You can verify the registration without
   restarting with `sfltool dumpbtm | grep -A8 sonyheadphonesmac`: it
   should show `Disposition: [enabled, allowed, notified]`.
9. From the menu, turn off "Start at login" and back on -> confirm with
   `sfltool dumpbtm` that the disposition changes to `disabled` and back
   to `enabled`.
10. With the WH-1000XM5 connected, open the menu -> a volume slider should
    appear below "Connected", already showing the headphones' current
    volume (not 0 or a default value).
11. Move the slider -> the WH-1000XM5's real volume should change
    immediately (test it while playing audio).
12. Change the volume from elsewhere (Control Center, volume keys, System
    Settings) while the menu is open -> the slider should reflect the
    external change without you touching it (confirms the CoreAudio
    listener is working).
13. Disconnect the WH-1000XM5 with the menu open -> the slider should
    disappear (not stay frozen at the last value).
14. Reconnect it -> the slider should reappear with the correct volume.
    If it takes 1-2s to show up right after reconnecting, that's expected:
    CoreAudio takes a moment to enumerate the newly connected Bluetooth
    device (`VolumeController` retries the lookup automatically).
15. With the WH-1000XM5 connected, trigger "Probe Sony protocol (debug)"
    from the menu (or `--probe-sony-protocol`) -> the app must not crash
    no matter what happens with the protocol itself. Check the log
    against the calibration guide above.
16. Without the WH-1000XM5 connected, trigger the same probe -> it should
    log that no device is connected and not attempt anything else (must
    not crash or hang).
17. With the WH-1000XM5 connected, open the menu -> the active EQ slot
    name should be visible (not "—") within a few seconds of connecting
    (automatic read).
18. Pick "Custom 1" (or whichever slot is active) -> 6 vertical sliders
    should appear. Move one and release -> a spinner should appear next
    to "Equalizer", and once the headphones confirm, the spinner
    disappears and the value stays at its new position.
19. Confirm audibly that the band change is heard (the corresponding
    treble/bass goes up).
20. Pick a factory preset (e.g. "Bass Boost") from the menu -> no sliders
    should appear (not editable), and the preset should apply audibly.
    **This is the least verified step — see the "Equalizer" section above
    if it doesn't apply.**
21. Tap several buttons/sliders quickly in a row (ANC and EQ mixed) ->
    each one should take effect without needing multiple attempts (this
    was a real bug, see the confirmation fix section above).
22. **Reused session latency**: with the menu open, change the ANC mode
    and wait for confirmation; then switch to another mode. The first one
    takes ~1s (cold connection), the second should feel nearly instant.
    In the debug log the second action should say "Reusing already open
    channel" and **not** show the handshake again. Same when mixing ANC
    and EQ.
23. Leave the menu closed for more than 2 minutes and change the mode
    again -> should work the same (reconnects cold after the inactivity
    close), just with the first-change latency again.
24. Turn off the headphones with the app running and back on -> ANC/EQ
    should reload on their own, and battery should go from empty to the
    real value (never stuck showing "0%"). See `--battery-test` to follow
    it with timestamps.
25. Sleep the Mac with the headphones connected and wake it -> battery
    should re-sync within seconds, and an ANC change should still work on
    the first try (the RFCOMM session is dropped on sleep).
26. **Spotify**: with Spotify open and playing something, open the menu ->
    you should see track, artist, a smoothly advancing progress bar, and
    elapsed/total times. Verify the total matches the track's real
    duration — if it came out 1000x too big or too small, the `duration`
    unit changed (see the units note in the "Spotify" section).
27. Tap play/pause -> the icon should change immediately, with no wait.
    Same with next/previous (the bar should jump back to 0 right away).
28. Drag the progress bar and release -> Spotify should jump to that
    position, and the bar should stay there (not snap back on the next
    poll).
29. Close Spotify with the menu open -> the section should switch to
    "Spotify isn't open" with no bar or controls. Reopen it -> it should
    reappear on its own.
30. With Spotify playing and the menu **closed**, check that the app
    isn't firing Apple Events every second (the cadence drops to 15s).
    Can be followed with `--spotify-test`, which forces the fast cadence
    on purpose.

## Permission notes

`Info.plist` includes `NSBluetoothAlwaysUsageDescription` /
`NSBluetoothPeripheralUsageDescription`. The app runs without App Sandbox
for now (phase 1, development build); if it's later distributed outside
the Mac App Store with Hardened Runtime, or gets sandboxed, the
`com.apple.security.device.bluetooth` entitlement will need a look.

## Next phases

- **Verify factory preset activation**: confirm (or fix) whether writing a
  preset's own curve really activates it — see the note in "Equalizer".
- **Sony protocol robustness**: better handle unrelated notification noise
  (`0xc9,0x01` and similar) that sometimes competes with the response
  being waited on.
- **Album art in the Spotify section**: `artwork url of current track` is
  available, but it means downloading and caching the image, so it's out
  of scope for now.
- **Separate left/right battery**: the sibling selectors
  (`batteryPercentLeft`/`batteryPercentRight`) exist; still need to
  confirm whether the WH-1000XM5 answers them or only the aggregate.
