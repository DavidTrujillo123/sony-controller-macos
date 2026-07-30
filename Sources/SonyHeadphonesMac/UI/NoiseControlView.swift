import SwiftUI

/// Segmented "Noise Control" picker, styled after macOS's own AirPods
/// noise-control widget in Control Center: three pill buttons with an
/// icon and label, the active one highlighted.
///
/// Visual style: real Liquid Glass (`glassEffect`) on macOS 26+, since
/// that's what this is modeled after — Control Center's own equivalent
/// widget uses it. Falls back to a plain material fill on older macOS
/// versions, where `glassEffect` doesn't exist. The icons themselves
/// animate on every OS version back to 14 (`symbolEffect` doesn't need
/// Liquid Glass): a bounce when a mode becomes active, plus a subtle
/// continuous ripple on the currently-active icon so it doesn't look
/// static while connected.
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
        (.noiseCancelling, "Cancelación", SonyNoiseCancellingMode.noiseCancelling.iconName),
        (.ambientSound, "Ambiente", SonyNoiseCancellingMode.ambientSound.iconName),
        (.off, "Desactivado", SonyNoiseCancellingMode.off.iconName),
    ]

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 4) {
                    buttonRow
                }
            } else {
                buttonRow
                    .padding(4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var buttonRow: some View {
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
                                .symbolEffect(.bounce, value: isHighlighted(option.mode))
                                .symbolEffect(
                                    .variableColor.iterative,
                                    options: .repeating,
                                    isActive: isHighlighted(option.mode) && pendingMode == nil
                                )
                        }
                        Text(option.label)
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .modifier(SegmentBackground(isHighlighted: isHighlighted(option.mode)))
                    .foregroundStyle(isHighlighted(option.mode) ? .white : .primary)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
        }
    }

    private func isHighlighted(_ mode: SonyNoiseCancellingMode) -> Bool {
        mode == pendingMode || (pendingMode == nil && mode == currentMode)
    }
}

/// Real Liquid Glass on macOS 26+ (tinted when the segment is active,
/// `.interactive()` so it responds to press like Control Center's own
/// widgets do); a plain rounded fill on older systems, matching what this
/// view looked like before Liquid Glass existed.
private struct SegmentBackground: ViewModifier {
    let isHighlighted: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                isHighlighted ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        } else {
            content.background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHighlighted ? Color.accentColor : Color.clear)
            )
        }
    }
}

extension SonyNoiseCancellingMode {
    /// Shared with `MenuBarContentView`'s blurred background icon, so the
    /// glyph behind the 3D model always matches the one lit up in the
    /// picker below it.
    var iconName: String {
        switch self {
        case .noiseCancelling: return "waveform.badge.minus"
        case .ambientSound: return "waveform.badge.plus"
        case .off: return "waveform"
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
