import SwiftUI

/// Authentic macOS hardware-style notch silhouette with outward concave top ears
/// and rounded bottom corners.
///
/// The top outward wings take `topCornerRadius` on both left and right, so callers
/// must pad horizontal width by `2 * topCornerRadius` when using `NotchShape` as a background.
struct NotchShape: Shape {
    static let closedEarFillet: CGFloat = 10
    static let expandedEarFillet: CGFloat = 12

    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    init(
        topCornerRadius: CGFloat = Self.closedEarFillet,
        bottomCornerRadius: CGFloat = 18
    ) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }

        let limit = min(rect.width / 2, rect.height)
        let rawTop = topCornerRadius.isFinite ? max(0, topCornerRadius) : 0
        let rawBottom = bottomCornerRadius.isFinite ? max(0, bottomCornerRadius) : 0
        let top = min(rawTop, limit)
        let bottom = min(rawBottom, max(0, limit - top))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top, y: rect.minY + top),
            control: CGPoint(x: rect.minX + top, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
            control: CGPoint(x: rect.minX + top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
            control: CGPoint(x: rect.maxX - top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - top, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}
