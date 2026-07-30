import SwiftUI

struct MenuBarIconView: View {
    @ObservedObject var store: HeadphoneStateStore

    var body: some View {
        Image(systemName: store.connectionState.isConnected ? "headphones" : "headphones.circle")
    }
}

struct MenuBarContentView: View {
    @ObservedObject var store: HeadphoneStateStore
    @ObservedObject var loginItemController: LoginItemController
    @ObservedObject var volumeController: VolumeController
    @ObservedObject var sonyProtocolClient: SonyDeviceProtocolClient
    @ObservedObject var radioController: RadioController
    @ObservedObject var batteryLevelController: BatteryLevelController
    @ObservedObject var spotifyController: SpotifyController
    var onSelectNoiseCancellingMode: (SonyNoiseCancellingMode) -> Void = { _ in }
    var onSelectEqualizerPreset: (SonyEqualizerSlot) -> Void = { _ in }
    var onCommitEqualizerBands: (SonyEqualizerBands) -> Void = { _ in }
    var onPreviewHUD: (() -> Void)? = nil
    @AppStorage("showRadioSection") private var showRadioSection = true
    @AppStorage("showSpotifySection") private var showSpotifySection = true
    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english
    #if DEBUG
    var onProbeSonyProtocol: (() -> Void)? = nil
    /// Persisted independently of the DEBUG-only buttons themselves so a
    /// developer can hide them for day-to-day use without losing the
    /// preference across relaunches.
    @AppStorage("showHUDTestButton") private var showHUDTestButton = true
    @AppStorage("showProbeButton") private var showProbeButton = true
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeadphoneModelView()
                .frame(width: 150, height: 150)
                .frame(maxWidth: .infinity)

            switch store.connectionState {
            case .connected(let device):
                Label(device.name, systemImage: "headphones")
                    .font(.headline)

                HStack(spacing: 4) {
                    Text(t("Connected", "Conectado", appLanguage))
                    Spacer()
                    if let batteryLevel = batteryLevelController.batteryLevel {
                        Label("\(batteryLevel)%", systemImage: batteryIconName(for: batteryLevel))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let volume = volumeController.volume, volumeController.isAvailable {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { Double(volume) },
                                set: { volumeController.setVolume(Float($0)) }
                            ),
                            in: 0...1
                        )
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                NoiseControlView(
                    currentMode: sonyProtocolClient.noiseCancellingMode,
                    pendingMode: sonyProtocolClient.pendingNoiseCancellingMode,
                    isBusy: sonyProtocolClient.isBusy,
                    onSelect: onSelectNoiseCancellingMode
                )

                Divider()

                EqualizerControlView(
                    equalizer: sonyProtocolClient.equalizer,
                    // Global isBusy, not just "an EQ change is pending" —
                    // the client only handles one request at a time, so
                    // this must also disable while an ANC change (or the
                    // initial connect probe) is in flight, or that tap
                    // gets silently dropped with no feedback.
                    isBusy: sonyProtocolClient.isBusy,
                    onSelectPreset: onSelectEqualizerPreset,
                    onCommitBands: onCommitEqualizerBands
                )
            case .disconnected:
                Label(t("Not connected", "Sin conexión", appLanguage), systemImage: "headphones.circle")
                    .font(.headline)
                Text(t("Waiting for WH-1000XM5…", "Esperando WH-1000XM5…", appLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Both are independent of the Sony protocol (Radio plays over
            // whatever the system output is, Spotify controls itself) but
            // still gated on the headphones being connected — with nothing
            // connected there's no reason to show either.
            if store.connectionState.isConnected {
                if showRadioSection {
                    Divider()

                    RadioControlView(radioController: radioController)
                }

                if showSpotifySection {
                    Divider()

                    SpotifyControlView(spotifyController: spotifyController)
                }
            }

            Divider()

            Menu(t("Options", "Opciones", appLanguage)) {
                Toggle(
                    t("Start at login", "Iniciar al iniciar sesión", appLanguage),
                    isOn: Binding(
                        get: { loginItemController.isEnabled },
                        set: { _ in loginItemController.toggle() }
                    )
                )

                Toggle(t("Show radio", "Mostrar radio", appLanguage), isOn: $showRadioSection)
                Toggle(t("Show Spotify", "Mostrar Spotify", appLanguage), isOn: $showSpotifySection)

                Picker(t("Language", "Idioma", appLanguage), selection: $appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }

                #if DEBUG
                Toggle(t("Show test HUD button", "Mostrar botón de HUD de prueba", appLanguage), isOn: $showHUDTestButton)
                Toggle(t("Show protocol probe button", "Mostrar botón de sondeo de protocolo", appLanguage), isOn: $showProbeButton)
                #endif
            }
            .font(.caption)

            #if DEBUG
            if showHUDTestButton, let onPreviewHUD {
                Divider()
                Button(t("Show test HUD", "Mostrar HUD de prueba", appLanguage)) {
                    onPreviewHUD()
                }
                .font(.caption)
            }

            if showProbeButton, let onProbeSonyProtocol {
                Divider()
                Button(t("Probe Sony protocol (debug)", "Sondear protocolo Sony (debug)", appLanguage)) {
                    onProbeSonyProtocol()
                }
                .font(.caption)
                .disabled(!store.connectionState.isConnected)

                if !sonyProtocolClient.connectionLog.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(sonyProtocolClient.connectionLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                    .frame(height: 100)
                }
            }
            #endif

            Divider()

            Button(t("Quit", "Salir", appLanguage)) {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(12)
        .frame(width: 220)
    }

    private func batteryIconName(for level: Int) -> String {
        switch level {
        case ..<10: return "battery.0"
        case ..<35: return "battery.25"
        case ..<60: return "battery.50"
        case ..<85: return "battery.75"
        default: return "battery.100"
        }
    }
}
