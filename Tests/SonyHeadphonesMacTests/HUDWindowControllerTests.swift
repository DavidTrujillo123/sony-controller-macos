import XCTest
import AppKit
import SwiftUI
@testable import SonyHeadphonesMac

/// These tests exercise the HUD window's configuration and visibility
/// lifecycle. They run against a real (offscreen) NSPanel — no snapshot
/// assertions, since pixel-level verification of the animation belongs to
/// manual QA (see README).
@MainActor
final class HUDWindowControllerTests: XCTestCase {
    func testPanelIsConfiguredAsNonActivatingBorderlessHUD() {
        let controller = HUDWindowController()

        guard let panel = controller.window as? NSPanel else {
            return XCTFail("Expected an NSPanel-backed window")
        }

        XCTAssertTrue(panel.styleMask.contains(.borderless))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.isFloatingPanel)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.isOpaque)
    }

    func testShowSetsHostingContentAndOrdersWindowFront() {
        let controller = HUDWindowController()

        controller.show(deviceName: "WH-1000XM5", autoDismissAfter: 10)

        XCTAssertTrue(controller.window?.contentView is NSHostingView<ConnectionHUDView>)
        XCTAssertEqual(controller.window?.isVisible, true)
    }

    func testHideEventuallyOrdersWindowOut() async {
        let controller = HUDWindowController()
        controller.show(deviceName: "WH-1000XM5", autoDismissAfter: 10)

        controller.hide()
        try? await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertEqual(controller.window?.isVisible, false)
    }

    func testAutoDismissHidesWindowAfterTimeout() async {
        let controller = HUDWindowController()

        controller.show(deviceName: "WH-1000XM5", autoDismissAfter: 0.05)
        try? await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertEqual(controller.window?.isVisible, false)
    }
}
