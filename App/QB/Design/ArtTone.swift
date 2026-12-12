import SwiftUI
import UIKit
import QBKit

/// The soft colour of a picture, for the colour wash behind the Home hero (and later Details and episode cards).
/// Cheap by design: a tiny copy of the poster (w154, decoded at 48 px) is averaged on a background thread (drawn
/// into an 8 x 8 bitmap), then turned into a deep, slightly saturated tone that white text reads well on. Each
/// picture is measured once per session (cached by path); no live blur anywhere.
enum ArtTone {
    nonisolated(unsafe) private static var tones: [String: UIColor] = [:]
    private static let lock = NSLock()

    /// The tone already measured for `path`, if any (instant, for the first frame).
    static func cached(_ path: String?) -> Color? {
        guard let path else { return nil }
        lock.lock(); defer { lock.unlock() }
        return tones[path].map { Color(uiColor: $0) }
    }

    /// The tone of the poster at `path`: measured once, then cached. Nil when the picture can't be read.
    static func tone(posterPath path: String?) async -> Color? {
        guard let path else { return nil }
        if let hit = cached(path) { return hit }
        guard let url = TMDBImage.url(path, .poster, pixelWidth: 154),
              let small = await ImagePipeline.shared.image(url, pixel: 48, priority: .utility) else { return nil }
        let measured: UIColor? = await Task.detached(priority: .utility) { average(small) }.value
        guard let measured else { return nil }
        let tone = deepen(measured)
        lock.lock()
        tones[path] = tone
        lock.unlock()
        return Color(uiColor: tone)
    }

    /// The mean colour of the picture (its lower two thirds weigh in, where the wash meets it).
    private static func average(_ image: UIImage) -> UIColor? {
        guard let cg = image.cgImage else { return nil }
        let side = 8
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        // Memory row 0 is the top of the picture; the top third is skipped.
        for y in (side / 3)..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); n += 1
            }
        }
        guard n > 0 else { return nil }
        return UIColor(red: r / n / 255, green: g / n / 255, blue: b / n / 255, alpha: 1)
    }

    /// A deep version of the colour: hue kept, saturation lifted a little (capped), brightness pinned low so the
    /// wash stays a tint of black, never a colour block.
    private static func deepen(_ c: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return UIColor(white: 0.12, alpha: 1) }
        let sat = s < 0.08 ? s : min(0.75, s * 1.15 + 0.1)
        let bri = min(0.34, max(0.20, b * 0.5))
        return UIColor(hue: h, saturation: sat, brightness: bri, alpha: 1)
    }
}

/// The current hero slide's tone, shared by the hero (its bottom fade) and the wash behind the first rows. Held in
/// @State by the feed page (not watched there), so a slide change redraws only the two views that draw the colour.
@MainActor
final class HeroWash: ObservableObject {
    @Published private(set) var tone: Color?

    func set(_ c: Color?) {
        guard c != tone else { return }
        if Motion.heavyAllowed {
            withAnimation(Motion.Curve.wash) { tone = c }
        } else {
            tone = c
        }
    }
}

/// The colour wash under the hero: the slide's tone, strongest where the hero ends, fading into the black page over
/// the first shelves. A plain gradient (no blur), drawn behind the rows.
struct HeroWashView: View {
    @ObservedObject var wash: HeroWash
    let height: CGFloat

    var body: some View {
        let tone: Color = wash.tone ?? Color.black
        LinearGradient(stops: [.init(color: tone, location: 0),
                               .init(color: tone.opacity(0.55), location: 0.35),
                               .init(color: tone.opacity(0.18), location: 0.7),
                               .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
