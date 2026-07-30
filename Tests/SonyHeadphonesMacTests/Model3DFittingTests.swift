import XCTest
import SceneKit
@testable import SonyHeadphonesMac

final class Model3DFittingTests: XCTestCase {
    func testCentersAndScalesToTargetSize() {
        let transform = Model3DFitting.normalizingTransform(
            min: SCNVector3(-2, 0, -4),
            max: SCNVector3(4, 2, 0),
            targetSize: 1.0
        )

        // Largest dimension is X: 4 - (-2) = 6 → scale = 1/6
        XCTAssertEqual(transform.scale, 1.0 / 6.0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.x, 1.0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.y, 1.0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.z, -2.0, accuracy: 0.0001)
    }

    func testHandlesCubicBoundingBox() {
        let transform = Model3DFitting.normalizingTransform(
            min: SCNVector3(-1, -1, -1),
            max: SCNVector3(1, 1, 1),
            targetSize: 2.0
        )

        XCTAssertEqual(transform.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.x, 0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.y, 0, accuracy: 0.0001)
        XCTAssertEqual(transform.center.z, 0, accuracy: 0.0001)
    }

    func testDegenerateBoundingBoxDoesNotProduceInfiniteScale() {
        let transform = Model3DFitting.normalizingTransform(
            min: SCNVector3(0, 0, 0),
            max: SCNVector3(0, 0, 0),
            targetSize: 1.0
        )

        XCTAssertTrue(transform.scale.isFinite)
    }

    func testUsesRealModelBoundingBoxFromBundledAsset() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: HeadphoneModelView.resourceName, withExtension: HeadphoneModelView.resourceExtension)
        )
        let scene = try SCNScene(url: url, options: nil)
        let (min, max) = scene.rootNode.boundingBox

        let transform = Model3DFitting.normalizingTransform(min: min, max: max, targetSize: 1.6)

        XCTAssertGreaterThan(transform.scale, 0)
        XCTAssertTrue(transform.scale.isFinite)
    }
}
