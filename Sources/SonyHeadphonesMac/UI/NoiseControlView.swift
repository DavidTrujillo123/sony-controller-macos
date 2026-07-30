import SwiftUI

/// Segmented "Noise Control" picker, styled after macOS's own AirPods
/// noise-control widget in Control Center: three pill buttons with an
/// icon and label, the active one highlighted with a filled background.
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

    private static let options: [(mode: SonyNoiseCancellingMode, label: String, icon: String)] = [
        (.noiseCancelling, "Cancelación", "waveform.badge.minus"),
        (.ambientSound, "Ambiente", "waveform.badge.plus"),
        (.off, "Desactivado", "waveform"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.options, id: \.mode) { option in
                Button {
                    onSelect(option.mode)
                } label: {
                    VStack(spacing: 4) {
                        if option.mode == pendingMode {
                            ProgressView()
                                .controlSize(.small)
                                .frame(height: 17)
                        } else {
                            Image(systemName: option.icon)
                                .font(.system(size: 15, weight: .medium))
                                .frame(height: 17)
                        }
                        Text(option.label)
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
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
            }
        }
        .padding(4)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func isHighlighted(_ mode: SonyNoiseCancellingMode) -> Bool {
        mode == pendingMode || (pendingMode == nil && mode == currentMode)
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
