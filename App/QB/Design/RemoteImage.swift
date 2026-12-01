import SwiftUI
import QBKit

/// How sharp an image should be.
enum ImageQuality {
    /// Smallest TMDB size that covers the display pixels.
    case display
    /// In-row backdrops and the hero: backdrops at w1280, posters capped at w780 (never "original" in lists).
    case row
    /// Hero and full-screen: a small copy first, then TMDB "original" (up to 3840px), decoded to `decodeScale`×screen pixels.
    case original(decodeScale: CGFloat)
}

/// TMDB image at the right size. Shows the cached picture at once, otherwise a quiet placeholder that keeps
/// the same size (no layout jump). Progressive mode paints a small copy first, then cross-fades to the original.
/// Decoding and downsampling happen off the main thread (ImagePipeline).
struct RemoteImage: View {
    let url: URL?
    let lowURL: URL?
    let pixel: Int
    let lowPixel: Int
    var mode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var shownURL: URL?

    init(path: String?, kind: TMDBImage.Kind, width: CGFloat, height: CGFloat? = nil, mode: ContentMode = .fill,
         aspect: CGFloat? = nil, quality: ImageQuality = .display) {
        let ratio: CGFloat
        if let aspect {
            ratio = aspect
        } else {
            switch kind {
            case .poster, .profile: ratio = 2.0 / 3.0
            case .backdrop, .still: ratio = 16.0 / 9.0
            case .logo: ratio = 3.0
            }
        }
        let frameH = height ?? width / ratio
        // Size the image must have to fill (or fit) the frame without upscaling.
        let imgW = mode == .fill ? max(width, frameH * ratio) : min(width, frameH * ratio)
        let imgH = imgW / ratio
        let displayPx = Screen.pixels(max(imgW, imgH))
        let u: URL?, low: URL?, px: Int
        switch quality {
        case .display:
            u = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW))
            low = nil
            px = displayPx
        case .row:
            let need = Screen.pixels(imgW)
            u = TMDBImage.url(path, kind, pixelWidth: kind == .backdrop || kind == .still ? 1280 : min(need, kind == .poster ? 780 : need))
            low = nil
            px = displayPx
        case .original(let scale):
            u = TMDBImage.originalURL(path, kind)
            low = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW / 3))
            px = min(4096, Int((CGFloat(displayPx) * scale).rounded()))
        }
        let lowPx = max(64, displayPx / 3)
        let hit = u.flatMap { ImagePipeline.shared.cached($0, pixel: px) }
        let lowHit = hit == nil ? low.flatMap { ImagePipeline.shared.cached($0, pixel: lowPx) } : nil
        self.url = u
        self.lowURL = low
        self.pixel = px
        self.lowPixel = lowPx
        self.mode = mode
        _image = State(initialValue: hit ?? lowHit)
        _shownURL = State(initialValue: hit != nil ? u : (lowHit != nil ? low : nil))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: mode)
                    .id(shownURL)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; shownURL = nil; return }
        if shownURL == url, image != nil { return }
        if let hit = ImagePipeline.shared.cached(url, pixel: pixel) {
            image = hit; shownURL = url; return
        }
        // Progressive: small copy first (fast), then the original.
        if let lowURL, shownURL != lowURL {
            if let low = await ImagePipeline.shared.image(lowURL, pixel: lowPixel) {
                guard !Task.isCancelled else { return }
                withAnimation(Motion.fade) { image = low; shownURL = lowURL }
            }
        }
        let img = await ImagePipeline.shared.image(url, pixel: pixel)
        guard !Task.isCancelled, let img else { return }
        withAnimation(.easeInOut(duration: 0.3)) { image = img; shownURL = url }
    }
}

extension TMDBImage {
    /// The full-resolution file ("original", or h632 for faces).
    static func originalURL(_ path: String?, _ kind: Kind) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let p = path.hasPrefix("/") ? path : "/" + path
        return URL(string: base + (kind == .profile ? "h632" : "original") + p)
    }
}
