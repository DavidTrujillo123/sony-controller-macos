import XCTest
@testable import SonyHeadphonesMac

final class SonyDeviceMatcherTests: XCTestCase {
    func testMatchesExactName() {
        XCTAssertTrue(SonyDeviceMatcher.isSupportedDevice(name: "WH-1000XM5"))
    }

    func testMatchesNameWithOwnerPrefix() {
        XCTAssertTrue(SonyDeviceMatcher.isSupportedDevice(name: "David's WH-1000XM5"))
    }

    func testIsCaseInsensitive() {
        XCTAssertTrue(SonyDeviceMatcher.isSupportedDevice(name: "wh-1000xm5"))
    }

    func testRejectsUnrelatedDevice() {
        XCTAssertFalse(SonyDeviceMatcher.isSupportedDevice(name: "AirPods Pro"))
    }

    func testRejectsOtherSonyModel() {
        XCTAssertFalse(SonyDeviceMatcher.isSupportedDevice(name: "WH-1000XM4"))
    }

    func testRejectsEmptyOrWhitespaceName() {
        XCTAssertFalse(SonyDeviceMatcher.isSupportedDevice(name: ""))
        XCTAssertFalse(SonyDeviceMatcher.isSupportedDevice(name: "   "))
    }
}
