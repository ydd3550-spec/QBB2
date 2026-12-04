import SwiftUI
import UIKit

/// Stops the rubber-band bounce of the scroll view it sits in (his rule: pages stay still at their edges; no pull
/// to refresh on the new screens). Placed inside the scroll content; it finds the scroll view above it once.
private struct NoBounceFinder: UIViewRepresentable {
    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                var v = self?.superview
                while let s = v {
                    if let scroll = s as? UIScrollView {
                        scroll.bounces = false
                        scroll.alwaysBounceVertical = false
                        scroll.alwaysBounceHorizontal = false
                        return
                    }
                    v = s.superview
                }
            }
        }
    }

    func makeUIView(context: Context) -> Finder {
        let v = Finder()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: Finder, context: Context) {}
}

extension View {
    func noBounce() -> some View {
        background(alignment: .topLeading) {
            NoBounceFinder().frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }
}
