import CoreGraphics

public enum MouthCrop {
    /// Derive the zoom from face width, so opening the mouth does not change the magnification.
    public static func frame(lips: CGRect, faceWidth: CGFloat, in extent: CGRect, aspect: CGFloat) -> CGRect? {
        guard !extent.isEmpty, lips.width > 0, faceWidth > 0, aspect > 0 else { return nil }
        let width = min(max(faceWidth * 0.78, lips.width * 1.6), extent.width, extent.height * aspect)
        let height = width / aspect
        let x = min(max(lips.midX - width / 2, extent.minX), extent.maxX - width)
        let y = min(max(lips.midY - height / 2, extent.minY), extent.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
