import SwiftUI
import UIKit

/// QBB2-16: one small logo for the start of a row (an add-on's manifest logo, a debrid service, an outside player,
/// a subtitle service, a source). Loaded and kept like the platform logos (PlatformLogo: the image pipeline's disk
/// cache plus the in-memory logo cache), drawn in its own colours in a rounded tile, never stretched; while it loads
/// or when there is none, the first-letter badge the rows had before.
struct ServiceLogo: View {
    let url: URL?
    let letter: String
    var size: CGFloat = 40
    /// The letter badge's look: white when on (a connected service), dim otherwise.
    var on = false
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    private var radius: CGFloat { (size * 0.3).rounded() }

    var body: some View {
        ZStack {
            if let image {
                let w = image.size.width, h = image.size.height
                let square = h > 0 && abs(w / h - 1) < 0.06
                Theme.cardHigh
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: square ? .fill : .fit)
                    .padding(square ? 0 : size * 0.12)
                    .transition(.opacity)
            } else {
                (on ? Color.white : Color.white.opacity(0.12))
                Text(String(letter.prefix(2)).uppercased())
                    .font(.system(size: (size * 0.35).rounded(), weight: .heavy))
                    .foregroundStyle(on ? Color.black : Theme.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: url) { await load() }
        .accessibilityHidden(true)
    }

    private func load() async {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            image = nil
            return
        }
        let pixel = Int((size * scale).rounded())
        let key = "\(url.absoluteString)#\(pixel)#service"
        if let hit = LogoTone.cached(key) { image = hit; return }
        guard let raw = await ImagePipeline.shared.image(url, pixel: pixel) else { return }
        guard !Task.isCancelled else { return }
        LogoTone.store(raw, key)
        withAnimation(Motion.fade) { image = raw }
    }
}
