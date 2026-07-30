import AppKit
import SwiftUI

/// Owns the borderless, non-activating panel used as the "connected" HUD,
/// positioned top-center like the AirPods pairing popup.
@MainActor
final class HUDWindowController: NSWindowController {
    private var dismissTask: Task<Void, Never>?

    convenience init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 360),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        self.init(window: panel)
    }

    func show(deviceName: String, autoDismissAfter seconds: TimeInterval = 4.0) {
        dismissTask?.cancel()

        guard let window else { return }
        window.contentView = NSHostingView(rootView: ConnectionHUDView(deviceName: deviceName))
        window.layoutIfNeeded()
        positionTopCenter()

        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            window.animator().alphaValue = 1
        }

        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        guard let window else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            window.animator().alphaValue = 0
        } completionHandler: {
            window.orderOut(nil)
        }
    }

    private func positionTopCenter() {
        guard let window, let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame
        let origin = NSPoint(
            x: screenFrame.midX - window.frame.width / 2,
            y: screenFrame.maxY - window.frame.height - 12
        )
        window.setFrameOrigin(origin)
    }
}
