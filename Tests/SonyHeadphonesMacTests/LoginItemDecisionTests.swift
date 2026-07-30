import XCTest
@testable import SonyHeadphonesMac

final class LoginItemDecisionTests: XCTestCase {
    func testRegistersWhenNotRegistered() {
        XCTAssertTrue(LoginItemDecision.shouldRegister(currentStatus: .notRegistered))
    }

    func testRegistersWhenNotFound() {
        XCTAssertTrue(LoginItemDecision.shouldRegister(currentStatus: .notFound))
    }

    func testDoesNotReRegisterWhenAlreadyEnabled() {
        XCTAssertFalse(LoginItemDecision.shouldRegister(currentStatus: .enabled))
    }

    func testDoesNotReRegisterWhenRequiresApproval() {
        XCTAssertFalse(LoginItemDecision.shouldRegister(currentStatus: .requiresApproval))
    }
}
