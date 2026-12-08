import SwiftUI
import QBKit

// MARK: - Swipe a full-screen page down to close (QBB2-21)
//
// Settings and the add-ons page are full-screen covers. Dragging their title bar down now moves the whole page with the
// finger 1:1 (it shrinks a hair as it goes); letting go closes it on a flick or a long pull,
// otherwise it springs back on the unified spring, starting at the finger's speed. The drag is measured in screen
// space (the bar moves with the page, so its own space would feed back into itself). Sideways drags are left alone.
// Reduce Motion: the page does not follow the finger; a clear swipe down still closes it.

enum FlickDown {
    /// Pulled this far (pt), or flung so it would travel this far, the page closes.
    static let closeDistance: CGFloat = 120
    static let closeFling: CGFloat = 320

    /// The drag for a page's title bar. `drag` is the page's offset; `onClose` closes it.
    static func gesture(drag: Binding<CGFloat>, onClose: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { v in
                let down: CGFloat = v.translation.height
                // Only a mostly-vertical drag starts it; once it moves the page it keeps following.
                guard drag.wrappedValue > 0 || down > abs(v.translation.width) else { return }
                guard !Motion.reduceMotion else { return }
                let next: CGFloat = max(CGFloat(0), down)
                if next != drag.wrappedValue { drag.wrappedValue = next }
            }
            .onEnded { v in
                let down: CGFloat = v.translation.height
                let vertical: Bool = down > abs(v.translation.width)
                let flung: CGFloat = v.predictedEndTranslation.height
                if vertical && (down > closeDistance || flung > closeFling) {
                    onClose()
                } else if drag.wrappedValue > 0 {
                    let speed: Double = Double(v.velocity.height)
                    let rel: Double = FlingMotion.relativeVelocity(-speed, distance: Double(drag.wrappedValue))
                    withAnimation(.interpolatingSpring(Motion.Springs.modalSpring, initialVelocity: rel)) {
                        drag.wrappedValue = 0
                    }
                }
            }
    }
}

/// The page that follows the drag: moves down 1:1 and shrinks up to 6 % as it goes. (No clip: the page's background
/// runs under the status bar, outside its frame, and a clip would cut it off at rest.)
struct FlickDownPage: ViewModifier {
    let drag: CGFloat

    func body(content: Content) -> some View {
        let p: CGFloat = min(CGFloat(1), drag / CGFloat(600))
        return content
            .scaleEffect(CGFloat(1) - CGFloat(0.06) * p, anchor: .top)
            .offset(y: drag)
    }
}

extension View {
    func flickDownPage(_ drag: CGFloat) -> some View { modifier(FlickDownPage(drag: drag)) }
}
