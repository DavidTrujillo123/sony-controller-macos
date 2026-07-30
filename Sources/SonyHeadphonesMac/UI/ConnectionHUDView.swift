import SwiftUI

/// Content of the AirPods-style connection HUD.
struct ConnectionHUDView: View {
    let deviceName: String

    @State private var didAppear = false
    @AppStorage("appLanguage") private var appLanguage: AppLanguage = .english

    var body: some View {
        VStack(spacing: 12) {
            HeadphoneModelView()
                .frame(width: 260, height: 260)
                .scaleEffect(didAppear ? 1.0 : 0.6)
                .opacity(didAppear ? 1 : 0)

            VStack(spacing: 2) {
                Text(deviceName)
                    .font(.headline)
                Text(t("Connected", "Conectado", appLanguage))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .opacity(didAppear ? 1 : 0)
            .offset(y: didAppear ? 0 : 6)
        }
        .padding(20)
        .frame(width: 300)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.68)) {
                didAppear = true
            }
        }
    }
}

#Preview {
    ConnectionHUDView(deviceName: "WH-1000XM5")
        .padding()
}
