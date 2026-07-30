import SwiftUI

/// Segmented "Noise Control" picker, styled after macOS's own AirPods
/// "Listening Mode" widget: same person-silhouette icon family (plain for
/// Off, waves for the ambient/transparency mode, a minus badge for noise
/// cancellation). Icon-only — no label text, no animation, plain
/// background (no Liquid Glass) — the icon shape itself is meant to be
/// self-explanatory, same as Apple's own version of this control.
struct NoiseControlView: View {
    let currentMode: SonyNoiseCancellingMode?
    /// The mode the user just tapped, while its change is still in flight.
    /// Shown with a spinner instead of `currentMode`'s highlight, since
    /// `currentMode` hasn't caught up yet (RFCOMM round-trip takes ~1-2s).
    var pendingMode: SonyNoiseCancellingMode? = nil
    /// Whether *any* operation is in flight — ANC or EQ. The client only
    /// handles one request at a time and silently drops a new one that
    /// arrives while busy (no visible feedback), so this must disable the
    /// picker even when it's the *other* control's change in progress, not
    /// just `pendingMode != nil`. Tapping ANC while an EQ change was still
    /// running (and vice versa) is exactly what made this need 2-3 taps.
    var isBusy: Bool = false
    let onSelect: (SonyNoiseCancellingMode) -> Void

    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english

    private static let options: [(mode: SonyNoiseCancellingMode, en: String, es: String, icon: String)] = [
        (.noiseCancelling, "Noise Cancellation", "Cancelación de ruido", SonyNoiseCancellingMode.noiseCancelling.iconName),
        (.ambientSound, "Ambient Sound", "Sonido ambiental", SonyNoiseCancellingMode.ambientSound.iconName),
        (.off, "Off", "Desactivado", SonyNoiseCancellingMode.off.iconName),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.options, id: \.mode) { option in
                Button {
                    onSelect(option.mode)
                } label: {
                    Group {
                        if option.mode == pendingMode {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: option.icon)
                                .font(.system(size: 15, weight: .medium))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 17)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isHighlighted(option.mode) ? Color.accentColor : Color.clear)
                    )
                    .foregroundStyle(isHighlighted(option.mode) ? .white : .primary)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .help(t(option.en, option.es, appLanguage))
            }
        }
        .padding(4)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func isHighlighted(_ mode: SonyNoiseCancellingMode) -> Bool {
        mode == pendingMode || (pendingMode == nil && mode == currentMode)
    }
}

extension SonyNoiseCancellingMode {
    /// Shared with `MenuBarContentView`. Same person-silhouette family
    /// Apple's own AirPods "Listening Mode" menu uses (plain / waves /
    /// minus-badge), rather than three unrelated waveform glyphs.
    var iconName: String {
        switch self {
        case .noiseCancelling: return "person.fill.badge.minus"
        case .ambientSound: return "person.wave.2.fill"
        case .off: return "person.fill"
        }
    }
}

#Preview {
    VStack(spacing: 12) {
        NoiseControlView(currentMode: .noiseCancelling, onSelect: { _ in })
        NoiseControlView(currentMode: .ambientSound, onSelect: { _ in })
        NoiseControlView(currentMode: .off, pendingMode: .ambientSound, onSelect: { _ in })
        NoiseControlView(currentMode: nil, onSelect: { _ in })
    }
    .padding()
    .frame(width: 220)
}
