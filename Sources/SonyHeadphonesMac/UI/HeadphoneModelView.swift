import AppKit
import SceneKit
import SwiftUI

/// SceneKit-backed 3D view of the WH-1000XM5, used inside the connection HUD.
///
/// The model is a community asset (CC BY 4.0, by Zalanekee on Sketchfab —
/// see CREDITS.md); attribution is shown in the menu bar UI.
struct HeadphoneModelView: NSViewRepresentable {
    static let resourceName = "Sony_WH-1000XM5"
    static let resourceExtension = "usdz"
    static let targetSize: CGFloat = 1.6

    func makeNSView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.backgroundColor = .clear
        scnView.autoenablesDefaultLighting = true
        scnView.antialiasingMode = .multisampling4X

        let scene = Self.makeScene()
        scnView.scene = scene
        scnView.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)

        if let modelNode = scene.rootNode.childNode(withName: "model", recursively: false) {
            Self.animateIn(modelNode)
        }

        return scnView
    }

    func updateNSView(_ nsView: SCNView, context: Context) {}

    /// Pops in with a small bounce, then does one full 360° turntable spin
    /// over ~3s so the model unmistakably reads as 3D before the HUD closes.
    private static func animateIn(_ node: SCNNode) {
        node.scale = SCNVector3(0.001, 0.001, 0.001)

        let scaleUp = SCNAction.scale(to: 1.06, duration: 0.45)
        scaleUp.timingMode = .easeOut
        let scaleSettle = SCNAction.scale(to: 1.0, duration: 0.3)
        scaleSettle.timingMode = .easeInEaseOut
        let scaleSequence = SCNAction.sequence([scaleUp, scaleSettle])

        let spin = SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 3.0)
        spin.timingMode = .easeInEaseOut

        node.runAction(.group([scaleSequence, spin]))
    }

    private static func makeScene() -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear

        let cameraNode = SCNNode()
        cameraNode.name = "camera"
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 32
        cameraNode.position = SCNVector3(0, 0, 3.2)
        scene.rootNode.addChildNode(cameraNode)

        let modelNode = SCNNode()
        modelNode.name = "model"
        if let modelURL = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension),
           let modelScene = try? SCNScene(url: modelURL, options: nil) {
            let container = modelScene.rootNode.clone()
            fit(container, targetSize: targetSize)
            modelNode.addChildNode(container)
        }
        // The raw asset's own "front" (0°) is a side profile — rotating
        // 90° around Y brings it to a dead-on frontal view (both ear cups,
        // headband arching over the top), confirmed by rendering the model
        // at 0/90/180/270° and comparing against the reference frontal shot.
        modelNode.eulerAngles.y = .pi / 2
        scene.rootNode.addChildNode(modelNode)

        return scene
    }

    private static func fit(_ node: SCNNode, targetSize: CGFloat) {
        let (min, max) = node.boundingBox
        let transform = Model3DFitting.normalizingTransform(min: min, max: max, targetSize: targetSize)
        node.pivot = SCNMatrix4MakeTranslation(transform.center.x, transform.center.y, transform.center.z)
        node.scale = SCNVector3(transform.scale, transform.scale, transform.scale)
    }
}
