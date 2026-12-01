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
    /// Pixel size the shown picture was decoded at (a frame that grows later loads a sharper copy).
    @State private var shownPixel = 0

    /// What to load for a frame: the URL at the right TMDB size, an optional small first copy, and the pixel
    /// size to decode to. Shared with prefetching so a warmed image is the exact one the view asks for.
    struct Plan: Equatable {
        let url: URL?
        let lowURL: URL?
        let pixel: Int
        let lowPixel: Int
    }

    @MainActor
    static func plan(path: String?, kind: TMDBImage.Kind, width: CGFloat, height: CGFloat? = nil, mode: ContentMode = .fill,
                     aspect: CGFloat? = nil, quality: ImageQuality = .display) -> Plan {
        let ratio: CGFloat
        if let aspect, aspect > 0 {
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
        return Plan(url: u, lowURL: low, pixel: px, lowPixel: max(64, displayPx / 3))
    }

    init(path: String?, kind: TMDBImage.Kind, width: CGFloat, height: CGFloat? = nil, mode: ContentMode = .fill,
         aspect: CGFloat? = nil, quality: ImageQuality = .display) {
        let p = Self.plan(path: path, kind: kind, width: width, height: height, mode: mode, aspect: aspect, quality: quality)
        let ready = p.pixel >= 64
        let hit = ready ? p.url.flatMap { ImagePipeline.shared.cached($0, pixel: p.pixel) } : nil
        let lowHit = hit == nil && ready ? p.lowURL.flatMap { ImagePipeline.shared.cached($0, pixel: p.lowPixel) } : nil
        self.url = p.url
        self.lowURL = p.lowURL
        self.pixel = p.pixel
        self.lowPixel = p.lowPixel
        self.mode = mode
        _image = State(initialValue: hit ?? lowHit)
        _shownURL = State(initialValue: hit != nil ? p.url : (lowHit != nil ? p.lowURL : nil))
        _shownPixel = State(initialValue: hit != nil ? p.pixel : (lowHit != nil ? p.lowPixel : 0))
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
        // Keyed on the URL and the decode size: a frame measured at 0 first and its real size a moment later
        // used to keep a 64px copy forever (the blurry Details header).
        .task(id: "\(url?.absoluteString ?? "")#\(pixel)") { await load() }
    }

    private func load() async {
        guard let url else { image = nil; shownURL = nil; shownPixel = 0; return }
        // No real size yet: wait for layout instead of decoding a tiny copy.
        guard pixel >= 64 else { return }
        if shownURL == url, image != nil, shownPixel >= pixel { return }
        if let hit = ImagePipeline.shared.cached(url, pixel: pixel) {
            image = hit; shownURL = url; shownPixel = pixel; return
        }
        // Progressive: small copy first (fast), then the full one.
        if let lowURL, shownURL != lowURL, image == nil {
            if let low = await ImagePipeline.shared.image(lowURL, pixel: lowPixel) {
                guard !Task.isCancelled else { return }
                if image == nil { withAnimation(Motion.fade) { image = low; shownURL = lowURL; shownPixel = lowPixel } }
            }
        }
        let img = await ImagePipeline.shared.image(url, pixel: pixel)
        guard !Task.isCancelled, let img else { return }
        withAnimation(.easeInOut(duration: 0.3)) { image = img; shownURL = url; shownPixel = pixel }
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
