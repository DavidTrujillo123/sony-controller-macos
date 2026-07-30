import SwiftUI

/// EQ control for the menu: a preset picker plus, when a user-writable
/// slot (Manual/Custom 1/Custom 2) is active, six live band sliders.
struct EqualizerControlView: View {
    let equalizer: SonyEqualizerState?
    let isBusy: Bool
    let onSelectPreset: (SonyEqualizerSlot) -> Void
    let onCommitBands: (SonyEqualizerBands) -> Void

    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(t("Equalizer", "Ecualizador", appLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Menu(equalizer?.slot.displayName ?? "—") {
                ForEach(SonyEqualizerSlot.allCases.filter { !$0.isUserEditable }, id: \.self) { slot in
                    Button(slot.displayName) { onSelectPreset(slot) }
                }
                Divider()
                ForEach(SonyEqualizerSlot.allCases.filter { $0.isUserEditable }, id: \.self) { slot in
                    Button(slot.displayName) { onSelectPreset(slot) }
                }
            }
            .disabled(isBusy || equalizer == nil)

            if let equalizer, equalizer.slot.isUserEditable {
                EqualizerBandSlidersView(bands: equalizer.bands, isBusy: isBusy, onCommit: onCommitBands)
            }
        }
    }
}

/// Six vertical sliders (0...20, 10 = flat) for a custom EQ slot. Values
/// commit as one batch when a drag ends — not continuously — since each
/// commit is a full RFCOMM round trip (see README "Protocolo Sony").
struct EqualizerBandSlidersView: View {
    let bands: SonyEqualizerBands
    let isBusy: Bool
    let onCommit: (SonyEqualizerBands) -> Void

    @State private var draftValues: [Double]

    init(bands: SonyEqualizerBands, isBusy: Bool, onCommit: @escaping (SonyEqualizerBands) -> Void) {
        self.bands = bands
        self.isBusy = isBusy
        self.onCommit = onCommit
        _draftValues = State(initialValue: bands.values.map(Double.init))
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<SonyEqualizerBands.bandCount, id: \.self) { index in
                Slider(
                    value: Binding(
                        get: { draftValues[index] },
                        set: { draftValues[index] = $0 }
                    ),
                    in: Double(SonyEqualizerBands.minValue)...Double(SonyEqualizerBands.maxValue),
                    step: 1,
                    onEditingChanged: { editing in
                        if !editing { commit() }
                    }
                )
                .frame(width: 70)
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 70)
            }
        }
        .disabled(isBusy)
        .onChange(of: bands) { newBands in
            draftValues = newBands.values.map(Double.init)
        }
    }

    private func commit() {
        let clamped = draftValues.map { UInt8($0.rounded()) }
        onCommit(SonyEqualizerBands(values: clamped))
    }
}

#Preview {
    EqualizerControlView(
        equalizer: SonyEqualizerState(slot: .custom1, bands: SonyEqualizerBands(values: [10, 20, 10, 5, 10, 15])),
        isBusy: false,
        onSelectPreset: { _ in },
        onCommitBands: { _ in }
    )
    .padding()
    .frame(width: 220)
}
