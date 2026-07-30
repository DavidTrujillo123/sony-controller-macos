import XCTest
import SceneKit
@testable import SonyHeadphonesMac

/// Smoke test: confirms the bundled USDZ asset is present and parses into
/// real geometry. Doesn't render anything (no GPU/window needed) — just
/// verifies the resource is correctly bundled and SceneKit can read it.
final class HeadphoneModel3DResourceTests: XCTestCase {
    func testBundledModelLoadsAndHasGeometry() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: HeadphoneModelView.resourceName, withExtension: HeadphoneModelView.resourceExtension),
            "Expected \(HeadphoneModelView.resourceName).\(HeadphoneModelView.resourceExtension) to be bundled with the test target"
        )

        let scene = try SCNScene(url: url, options: nil)

        XCTAssertTrue(sceneHasGeometry(scene.rootNode), "Expected the model to contain at least one mesh")
    }

    private func sceneHasGeometry(_ node: SCNNode) -> Bool {
        if node.geometry != nil { return true }
        return node.childNodes.contains { sceneHasGeometry($0) }
    }
}
