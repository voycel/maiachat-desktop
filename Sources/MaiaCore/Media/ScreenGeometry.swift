import CoreGraphics

/// Maps a click on the agent's screen, drawn aspect-fit, to the 0…1 point the computer API takes.
public enum ScreenGeometry {
    /// nil when the click lands in the letterbox around the picture.
    public static func normalized(_ point: CGPoint, in container: CGSize, image: CGSize) -> CGPoint? {
        guard image.width > 0, image.height > 0, container.width > 0, container.height > 0 else { return nil }
        let scale = min(container.width / image.width, container.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        let x = (point.x - (container.width - size.width) / 2) / size.width
        let y = (point.y - (container.height - size.height) / 2) / size.height
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }
}
