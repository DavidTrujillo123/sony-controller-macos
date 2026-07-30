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
    var onSelectNoiseCancellingMode: (SonyNoiseCancellingMode) -> Void = { _ in }
    var onSelectEqualizerPreset: (SonyEqualizerSlot) -> Void = { _ in }
    var onCommitEqualizerBands: (SonyEqualizerBands) -> Void = { _ in }
    var onPreviewHUD: (() -> Void)? = nil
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
                Text("Conectado")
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
                Label("Sin conexión", systemImage: "headphones.circle")
                    .font(.headline)
                Text("Esperando WH-1000XM5…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            RadioControlView(radioController: radioController)

            Divider()

            Text("Opciones")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Toggle(
                "Iniciar al iniciar sesión",
                isOn: Binding(
                    get: { loginItemController.isEnabled },
                    set: { _ in loginItemController.toggle() }
                )
            )
            .font(.caption)

            #if DEBUG
            Toggle("Mostrar botón de HUD de prueba", isOn: $showHUDTestButton)
                .font(.caption)
            Toggle("Mostrar botón de sondeo de protocolo", isOn: $showProbeButton)
                .font(.caption)

            if showHUDTestButton, let onPreviewHUD {
                Divider()
                Button("Mostrar HUD de prueba") {
                    onPreviewHUD()
                }
                .font(.caption)
            }

            if showProbeButton, let onProbeSonyProtocol {
                Divider()
                Button("Sondear protocolo Sony (debug)") {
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

            Button("Salir") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")

            Divider()

            Text("Modelo 3D: Zalanekee · Sketchfab · CC BY 4.0")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(width: 220)
    }
}
