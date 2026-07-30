import XCTest
@testable import SonyHeadphonesMac

private struct StubError: Error {}

@MainActor
final class LoginItemControllerTests: XCTestCase {
    func testEnsureRegisteredAtLaunchRegistersWhenNotRegistered() {
        let service = FakeLoginItemRegistering(status: .notRegistered)
        let controller = LoginItemController(service: service)

        controller.ensureRegisteredAtLaunch()

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertTrue(controller.isEnabled)
    }

    func testEnsureRegisteredAtLaunchDoesNothingWhenAlreadyEnabled() {
        let service = FakeLoginItemRegistering(status: .enabled)
        let controller = LoginItemController(service: service)

        controller.ensureRegisteredAtLaunch()

        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertTrue(controller.isEnabled)
    }

    func testEnsureRegisteredAtLaunchDoesNothingWhenRequiresApproval() {
        let service = FakeLoginItemRegistering(status: .requiresApproval)
        let controller = LoginItemController(service: service)

        controller.ensureRegisteredAtLaunch()

        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertTrue(controller.isEnabled)
    }

    func testToggleFromEnabledUnregisters() {
        let service = FakeLoginItemRegistering(status: .enabled)
        let controller = LoginItemController(service: service)

        controller.toggle()

        XCTAssertEqual(service.unregisterCallCount, 1)
        XCTAssertFalse(controller.isEnabled)
    }

    func testToggleFromDisabledRegisters() {
        let service = FakeLoginItemRegistering(status: .notRegistered)
        let controller = LoginItemController(service: service)

        controller.toggle()

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertTrue(controller.isEnabled)
    }

    func testToggleSwallowsRegistrationErrors() {
        let service = FakeLoginItemRegistering(status: .notRegistered)
        service.registerError = StubError()
        let controller = LoginItemController(service: service)

        controller.toggle()

        XCTAssertFalse(controller.isEnabled)
    }
}
