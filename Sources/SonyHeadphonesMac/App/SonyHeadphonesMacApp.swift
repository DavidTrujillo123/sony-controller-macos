import SwiftUI

@main
struct SonyHeadphonesMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            menuBarContent
        } label: {
            MenuBarIconView(store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarContent: some View {
        #if DEBUG
        MenuBarContentView(
            store: appDelegate.store,
            loginItemController: appDelegate.loginItemController,
            volumeController: appDelegate.volumeController,
            sonyProtocolClient: appDelegate.sonyProtocolClient,
            radioController: appDelegate.radioController,
            batteryLevelController: appDelegate.batteryLevelController,
            spotifyController: appDelegate.spotifyController,
            onSelectNoiseCancellingMode: { appDelegate.setNoiseCancellingMode($0) },
            onSelectEqualizerPreset: { appDelegate.selectEqualizerPreset($0) },
            onCommitEqualizerBands: { appDelegate.setEqualizerBands($0) },
            onPreviewHUD: { appDelegate.previewHUD() },
            onProbeSonyProtocol: { appDelegate.probeSonyProtocol() }
        )
        #else
        MenuBarContentView(
            store: appDelegate.store,
            loginItemController: appDelegate.loginItemController,
            volumeController: appDelegate.volumeController,
            sonyProtocolClient: appDelegate.sonyProtocolClient,
            radioController: appDelegate.radioController,
            batteryLevelController: appDelegate.batteryLevelController,
            spotifyController: appDelegate.spotifyController,
            onSelectNoiseCancellingMode: { appDelegate.setNoiseCancellingMode($0) },
            onSelectEqualizerPreset: { appDelegate.selectEqualizerPreset($0) },
            onCommitEqualizerBands: { appDelegate.setEqualizerBands($0) }
        )
        #endif
    }
}
