import SceneKit

/// Pure geometry: given a mesh's bounding box, computes the transform needed
/// to center it at the origin and scale it so its largest dimension equals
/// `targetSize`. Kept free of `SCNView`/rendering so it is unit-testable
/// without a GPU or window server.
enum Model3DFitting {
    struct Transform {
        let scale: CGFloat
        let center: SCNVector3
    }

    static func normalizingTransform(min: SCNVector3, max: SCNVector3, targetSize: CGFloat) -> Transform {
        let size = SCNVector3(max.x - min.x, max.y - min.y, max.z - min.z)
        let largestDimension = Swift.max(size.x, size.y, size.z, .leastNormalMagnitude)
        let scale = targetSize / largestDimension
        let center = SCNVector3(
            (min.x + max.x) / 2,
            (min.y + max.y) / 2,
            (min.z + max.z) / 2
        )
        return Transform(scale: scale, center: center)
    }
}
