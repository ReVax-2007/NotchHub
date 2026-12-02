import SwiftUI

/// The notch housing: outward-flared top corners that meet the screen edge like the hardware
/// notch, and continuous (squircle-style) bottom corners. Both radii animate.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(topRadius, rect.width / 4, rect.height / 2)
        // A continuous corner starts its curve earlier (1.25r) and pulls control points in,
        // so curvature ramps up instead of jumping like a circular arc.
        let r = min(bottomRadius, (rect.width - 2 * t) / 2.5, (rect.height - t) / 1.25)
        let reach = r * 1.25, pull = r * 0.35
        let left = rect.minX + t, right = rect.maxX - t

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: left, y: rect.minY + t), control: CGPoint(x: left, y: rect.minY))
        p.addLine(to: CGPoint(x: left, y: rect.maxY - reach))
        p.addCurve(to: CGPoint(x: left + reach, y: rect.maxY),
                   control1: CGPoint(x: left, y: rect.maxY - pull),
                   control2: CGPoint(x: left + pull, y: rect.maxY))
        p.addLine(to: CGPoint(x: right - reach, y: rect.maxY))
        p.addCurve(to: CGPoint(x: right, y: rect.maxY - reach),
                   control1: CGPoint(x: right - pull, y: rect.maxY),
                   control2: CGPoint(x: right, y: rect.maxY - pull))
        p.addLine(to: CGPoint(x: right, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
