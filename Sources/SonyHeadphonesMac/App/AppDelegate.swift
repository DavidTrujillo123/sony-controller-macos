import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watcher = IOBluetoothConnectionWatcher()
    private let hudController = HUDWindowController()
    private var cancellables = Set<AnyCancellable>()

    lazy var store = HeadphoneStateStore(watcher: watcher)
    lazy var loginItemController = LoginItemController(service: SMAppServiceLoginItem())
    lazy var volumeController = VolumeController(
        locator: CoreAudioSonyDeviceLocator(),
        audioService: CoreAudioVolumeService()
    )
    lazy var sonyProtocolClient = SonyDeviceProtocolClient(channel: IOBluetoothSonyChannel())
    lazy var batteryLevelController = BatteryLevelController(reader: IOBluetoothBatteryLevelReader())
    lazy var radioController = RadioController(
        provider: RadioBrowserClient(),
        player: AVPlayerRadioAudioPlayer()
    )
    lazy var spotifyController = SpotifyController(client: AppleScriptSpotifyClient())

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.$lastConnectionEvent
            .compactMap { $0 }
            .filter { $0.kind == .connected }
            .sink { [weak self] event in
                self?.hudController.show(deviceName: event.device.name)
            }
            .store(in: &cancellables)

        store.$connectionState
            .sink { [weak self] state in
                switch state {
                case .connected(let device):
                    self?.volumeController.deviceConnected()
                    self?.batteryLevelController.deviceConnected(device)
                    // Populate the current ANC mode + EQ state right away
                    // so the pickers show the right selection immediately
                    // instead of nothing until the user picks something.
                    self?.probeUntilLoaded(device: device)
                case .disconnected:
                    self?.volumeController.deviceDisconnected()
                    self?.batteryLevelController.deviceDisconnected()
                    self?.sonyProtocolClient.disconnect()
                }
            }
            .store(in: &cancellables)

        observeSystemSleepAndWake()
        loginItemController.ensureRegisteredAtLaunch()
        store.start()
        spotifyController.start()

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-hud") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.previewHUD()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--probe-sony-protocol") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.probeSonyProtocol()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--probe-sony-battery-only") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.probeSonyProtocol(commands: [.battery])
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--probe-sony-anc-only") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.probeSonyProtocol(commands: [.noiseCancellingStatus])
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--probe-sony-eq-only") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.probeSonyProtocol(commands: [.equalizerStatus])
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--set-anc-off") {
            Task { [weak self] in
                for _ in 0..<30 {
                    guard let self else { return }
                    if !self.sonyProtocolClient.isBusy { break }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.setNoiseCancellingMode(.off)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--set-anc-ambient") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.setNoiseCancellingMode(.ambientSound)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--set-anc-nc") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.setNoiseCancellingMode(.noiseCancelling)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--anc-cycle-test") {
            Task { [weak self] in
                guard let self else { return }
                @MainActor func waitUntilIdle() async {
                    for _ in 0..<30 {
                        if !self.sonyProtocolClient.isBusy { return }
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
                await waitUntilIdle()
                for mode in [SonyNoiseCancellingMode.off, .ambientSound, .noiseCancelling, .off] {
                    try? await Task.sleep(nanoseconds: 1_000_000_000) // pause like a real user, not a poll
                    print("[CycleTest] Pidiendo \(mode)…")
                    self.setNoiseCancellingMode(mode)
                    await waitUntilIdle()
                    let landed = self.sonyProtocolClient.noiseCancellingMode == mode
                    print("[CycleTest] \(mode) -> \(landed ? "OK en el primer intento" : "NO SE APLICÓ")")
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--select-eq-bright") {
            Task { [weak self] in
                // Wait out the automatic connect-triggered probe (it also
                // grabs isBusy) rather than racing it.
                for _ in 0..<30 {
                    guard let self else { return }
                    if !self.sonyProtocolClient.isBusy { break }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.selectEqualizerPreset(.bright)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--radio-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                Task {
                    await self.radioController.next().value
                    print("[RadioTest] estación: \(self.radioController.currentStation?.name ?? "nil") — \(self.radioController.currentStation?.country ?? "?")")
                    print("[RadioTest] reproduciendo: \(self.radioController.isPlaying)")
                    print("[RadioTest] error: \(self.radioController.errorMessage ?? "ninguno")")
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--battery-test") {
            Task { [weak self] in
                for i in 0..<20 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self else { return }
                    print("[BatteryTest] t=\(i*3)s nivel: \(self.batteryLevelController.batteryLevel.map(String.init) ?? "nil")")
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--spotify-test") {
            Task { [weak self] in
                guard let self else { return }
                // The menu isn't open in this mode, so ask for the fast
                // poll rate explicitly — otherwise this reads the idle
                // cadence and looks broken.
                self.spotifyController.setMenuVisible(true)
                for i in 0..<6 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    print("[SpotifyTest] t=\(i * 2)s corriendo: \(self.spotifyController.isRunning) reproduciendo: \(self.spotifyController.isPlaying)")
                    print("[SpotifyTest]   canción: \(self.spotifyController.trackName ?? "nil") — \(self.spotifyController.artistName ?? "nil") [\(self.spotifyController.albumName ?? "nil")]")
                    let duration = self.spotifyController.duration.map { String(format: "%.1f", $0) } ?? "nil"
                    print("[SpotifyTest]   posición: \(String(format: "%.1f", self.spotifyController.position))s / \(duration)s")
                }
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
        spotifyController.stop()
        // Close the RFCOMM channel cleanly on quit — leaving it dangling
        // risks the device replaying/retransmitting a stale message into
        // the next launch's fresh session.
        sonyProtocolClient.disconnect()
    }

    /// Sleeping breaks things quietly, which is the problem: the Bluetooth
    /// link goes down without the headphones "disconnecting" as far as the
    /// app is concerned, and macOS's battery property comes back out of
    /// sync on the other side. Neither shows up as an event the rest of the
    /// app already listens for, so both used to persist until something
    /// else happened to shake them loose — a stale battery reading for up
    /// to a refresh interval, and (now that the RFCOMM session is kept open
    /// across actions) a session that looks live but isn't.
    private func observeSystemSleepAndWake() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sonyProtocolClient.disconnect()
            }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.batteryLevelController.refreshNow()
                if let device = self.store.connectionState.device {
                    self.probeUntilLoaded(device: device)
                }
            }
        }
    }

    /// Probes ANC + EQ status on connect, and retries a few times if
    /// either is still missing afterwards. Against real hardware the
    /// device occasionally stalls retransmitting for many seconds before
    /// ever answering a request (see `SonyDeviceProtocolClient`'s ack/
    /// handshake docs) — without a retry, that one slow/unlucky window
    /// left the menu permanently showing neither ANC nor EQ state until
    /// the user changed something manually, even though the device was
    /// connected the whole time.
    private func probeUntilLoaded(device: BluetoothDeviceInfo, attempt: Int = 1, maxAttempts: Int = 4) {
        sonyProtocolClient.connectAndProbe(device: device, commands: [.noiseCancellingStatus, .equalizerStatus])
        Task { [weak self] in
            guard let self else { return }
            for _ in 0..<30 {
                if !self.sonyProtocolClient.isBusy { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            // Bail if the device disconnected, or a different one connected,
            // while we were waiting — this retry is only for `device`.
            guard self.store.connectionState.device == device else { return }
            let stillMissing = self.sonyProtocolClient.noiseCancellingMode == nil || self.sonyProtocolClient.equalizer == nil
            guard stillMissing, attempt < maxAttempts else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self.probeUntilLoaded(device: device, attempt: attempt + 1, maxAttempts: maxAttempts)
        }
    }

    func setNoiseCancellingMode(_ mode: SonyNoiseCancellingMode) {
        guard let device = store.connectionState.device else {
            print("[SonyProtocol] No hay WH-1000XM5 conectado — no se puede cambiar el modo ANC.")
            return
        }
        sonyProtocolClient.connectAndSetNoiseCancellingMode(device: device, mode: mode)
    }

    func selectEqualizerPreset(_ slot: SonyEqualizerSlot) {
        guard let device = store.connectionState.device else {
            print("[SonyProtocol] No hay WH-1000XM5 conectado — no se puede cambiar el EQ.")
            return
        }
        // Selecting a preset — factory or custom — never touches bands;
        // that's only for live slider edits (see connectAndSetEqualizer's
        // doc comment for why using a band write to "select" a factory
        // preset is wrong: the device applies the bands but then reports
        // the active slot as Manual instead of the intended preset).
        sonyProtocolClient.connectAndSelectEqualizerSlot(device: device, slot: slot)
    }

    func setEqualizerBands(_ bands: SonyEqualizerBands) {
        guard let device = store.connectionState.device else {
            print("[SonyProtocol] No hay WH-1000XM5 conectado — no se puede cambiar el EQ.")
            return
        }
        let slot = sonyProtocolClient.equalizer?.slot ?? .custom1
        sonyProtocolClient.connectAndSetEqualizer(device: device, slot: slot, bands: bands)
    }

    #if DEBUG
    func previewHUD() {
        hudController.show(deviceName: "WH-1000XM5 (prueba)")
    }

    func probeSonyProtocol(commands: [SonyProbeCommand] = [.battery, .noiseCancellingStatus]) {
        guard let device = store.connectionState.device else {
            print("[SonyProtocol] No hay WH-1000XM5 conectado — no se puede sondear.")
            return
        }
        sonyProtocolClient.connectAndProbe(device: device, commands: commands)
    }
    #endif
}
