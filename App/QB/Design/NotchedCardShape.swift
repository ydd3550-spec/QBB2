import SwiftUI

/// A rounded card with a notch cut out of its top-left corner (Mix continue cards): every corner, the notch's
/// included, is a rounded fillet of `radius`. `mirrored` puts the notch at the top-right instead.
/// Used for `clipShape` and `contentShape`, so taps in the notch reach the menu button sitting in it.
struct NotchedCardShape: Shape {
    var radius: CGFloat = 14
    var notch = CGSize(width: 60, height: 40)
    var mirrored = false

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = radius
        let nw = notch.width, nh = notch.height
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (mirrored ? w - x : x), y: rect.minY + y)
        }
        // The mock's path: M nw+R 0 H w-R Q w 0 w R V h-R Q w h w-R h H R Q 0 h 0 h-R V nh+R Q 0 nh R nh
        // H nw-R Q nw nh nw nh-R V R Q nw 0 nw+R 0 Z
        p.move(to: pt(nw + r, 0))
        p.addLine(to: pt(w - r, 0))
        p.addQuadCurve(to: pt(w, r), control: pt(w, 0))
        p.addLine(to: pt(w, h - r))
        p.addQuadCurve(to: pt(w - r, h), control: pt(w, h))
        p.addLine(to: pt(r, h))
        p.addQuadCurve(to: pt(0, h - r), control: pt(0, h))
        p.addLine(to: pt(0, nh + r))
        p.addQuadCurve(to: pt(r, nh), control: pt(0, nh))
        p.addLine(to: pt(nw - r, nh))
        p.addQuadCurve(to: pt(nw, nh - r), control: pt(nw, nh))
        p.addLine(to: pt(nw, r))
        p.addQuadCurve(to: pt(nw + r, 0), control: pt(nw, 0))
        p.closeSubpath()
        return p
    }
}
