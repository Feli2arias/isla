import CoreGraphics

public enum NotchGeometry {
    /// Width used to draw a pretend notch on screens that have none.
    public static let fallbackWidth: CGFloat = 200

    /// The notch is whatever sits between the two auxiliary top areas macOS reports.
    public static func notchSize(
        screenWidth: CGFloat,
        leftAuxWidth: CGFloat?,
        rightAuxWidth: CGFloat?,
        safeTop: CGFloat,
        menuBarHeight: CGFloat
    ) -> CGSize {
        if let left = leftAuxWidth, let right = rightAuxWidth, safeTop > 0 {
            return CGSize(width: max(screenWidth - left - right, 0), height: safeTop)
        }
        return CGSize(width: fallbackWidth, height: max(menuBarHeight, 24))
    }
}
