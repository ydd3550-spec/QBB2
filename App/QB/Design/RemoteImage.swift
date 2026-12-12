import Combine
import SwiftUI
import QBKit

/// How sharp an image should be.
enum ImageQuality {
    /// Smallest TMDB size that covers the display pixels.
    case display
    /// In-row pictures: the smallest of w300 / w500 / w780 / w1280 that covers the frame for backdrops and stills
    /// (a 128 pt thumbnail asks for w500, not w1280), posters capped at w780 (never "original" in lists).
    case row
    /// Hero and the Details header: a small copy first, then TMDB w1280 (about 0.3-0.6 MB, against several MB for
    /// "original"), decoded to `decodeScale`×screen pixels. Posters and backdrops only; other kinds fall back to
    /// the display size.
    case large(decodeScale: CGFloat)
    /// Full-screen photos (gallery, preparing screen): a small copy first, then TMDB "original" (up to 3840px),
    /// decoded to `decodeScale`×screen pixels.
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
    /// Crops a frame painted around the picture (some posters carry a light margin and a thin line on their sides).
    var trimFrame = false

    @State private var image: UIImage?
    @State private var shownURL: URL?
    /// Pixel size the shown picture was decoded at (a frame that grows later loads a sharper copy).
    @State private var shownPixel = 0
    /// QBB2-15: the last load gave nothing (offline, a timeout); it is asked for again when the network comes back.
    @State private var loadFailed = false
    @State private var retry = 0
    /// QBB2-19: automatic retries after a failed or cut-off load (two, after 1.5 s and 4 s).
    @State private var attempts = 0
    /// QBB2-19: faces (profile photos) are cropped from the top, where the face is, not the middle.
    var topAligned = false
    /// Redesign: a dark shimmer fills the frame until the picture lands (not for logos, which sit over other art).
    var showsPlaceholder = true

    /// The sizes TMDB serves for any picture, used to fit in-row backdrops and stills.
    static let rowWidths: [Int] = [300, 500, 780, 1280]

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
        var imgW = mode == .fill ? max(width, frameH * ratio) : min(width, frameH * ratio)
        var imgH = imgW / ratio
        // QBB2-18: a logo whose shape is not known yet (no aspect) is planned for the whole box: a wide logo can take
        // the full width, a tall one the full height. The 3:1 guess asked for a smaller file than a wide logo shows at.
        if kind == .logo, mode == .fit, aspect == nil {
            imgW = width
            imgH = frameH
        }
        let displayPx = Screen.pixels(max(imgW, imgH))
        let u: URL?, low: URL?, px: Int
        switch quality {
        case .display:
            u = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW))
            low = nil
            px = displayPx
        case .row:
            let need = Screen.pixels(imgW)
            if kind == .backdrop || kind == .still {
                // Perf: the smallest served width that covers the frame (it was always w1280).
                u = TMDBImage.sized(path, width: rowWidths.first(where: { $0 >= need }) ?? 1280)
            } else {
                u = TMDBImage.url(path, kind, pixelWidth: min(need, kind == .poster ? 780 : need))
            }
            low = nil
            px = displayPx
        case .large(let scale):
            // Perf: w1280 instead of "original" for the hero and the Details header.
            if kind == .poster || kind == .backdrop {
                u = TMDBImage.sized(path, width: 1280)
            } else {
                u = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW))
            }
            let small = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW / 3))
            low = small == u ? nil : small
            px = min(4096, Int((CGFloat(displayPx) * scale).rounded()))
        case .original(let scale):
            u = TMDBImage.originalURL(path, kind)
            let small = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW / 3))
            // QBB2-44: faces have few sizes, so the "small" copy can be the full file itself (h632). Then it was
            // shown as the first copy with the blur-up softening and never replaced: the blurry album photos.
            low = small == u ? nil : small
            px = min(4096, Int((CGFloat(displayPx) * scale).rounded()))
        }
        return Plan(url: u, lowURL: low, pixel: px, lowPixel: max(64, displayPx / 3))
    }

    init(path: String?, kind: TMDBImage.Kind, width: CGFloat, height: CGFloat? = nil, mode: ContentMode = .fill,
         aspect: CGFloat? = nil, quality: ImageQuality = .display, trimFrame: Bool = false) {
        let p = Self.plan(path: path, kind: kind, width: width, height: height, mode: mode, aspect: aspect, quality: quality)
        let ready = p.pixel >= 64
        let trim = trimFrame
        func cachedHit(_ u: URL, _ px: Int) -> UIImage? {
            trim ? FrameTrimmer.cached(u, pixel: px) : ImagePipeline.shared.cached(u, pixel: px)
        }
        let hit = ready ? p.url.flatMap { cachedHit($0, p.pixel) } : nil
        let lowHit = hit == nil && ready ? p.lowURL.flatMap { cachedHit($0, p.lowPixel) } : nil
        self.url = p.url
        self.lowURL = p.lowURL
        self.pixel = p.pixel
        self.lowPixel = p.lowPixel
        self.mode = mode
        self.trimFrame = trimFrame
        self.topAligned = kind == .profile
        self.showsPlaceholder = kind != .logo
        _image = State(initialValue: hit ?? lowHit)
        _shownURL = State(initialValue: hit != nil ? p.url : (lowHit != nil ? p.lowURL : nil))
        _shownPixel = State(initialValue: hit != nil ? p.pixel : (lowHit != nil ? p.lowPixel : 0))
    }

    /// QBB2-58: a picture from a full link that is not a TMDB path (an add-on's episode thumbnail), filling a
    /// width x height frame; decoded to that frame's pixels, no small first copy.
    init(url: URL?, width: CGFloat, height: CGFloat, mode: ContentMode = .fill) {
        let px = Screen.pixels(max(width, height * 16 / 9))
        let hit = url.flatMap { ImagePipeline.shared.cached($0, pixel: px) }
        self.url = url
        self.lowURL = nil
        self.pixel = px
        self.lowPixel = max(64, px / 3)
        self.mode = mode
        _image = State(initialValue: hit)
        _shownURL = State(initialValue: hit != nil ? url : nil)
        _shownPixel = State(initialValue: hit != nil ? px : 0)
    }

    var body: some View {
        ZStack(alignment: topAligned ? .top : .center) {
            if image == nil && showsPlaceholder && url != nil {
                // The dark placeholder with its two soft sheen sweeps (still with Reduce Motion or Low Power).
                Theme.placeholder.shimmer().transition(.opacity)
            } else {
                Color.clear
            }
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: mode)
                    // QBB2-25 (blur-up): the small first copy is shown softened, then the sharp one fades over it.
                    .blur(radius: lowURL != nil && shownURL == lowURL ? 6 : 0, opaque: true)
                    .id(shownURL)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: topAligned ? .top : .center)
        .clipped()
        // Keyed on the URL and the decode size: a frame measured at 0 first and its real size a moment later
        // used to keep a 64px copy forever (the blurry Details header).
        .task(id: "\(url?.absoluteString ?? "")#\(pixel)#\(retry)") { await load() }
        // QBB2-15: a picture that failed (offline) loads by itself when the network comes back.
        .onReceive(NetPath.shared.$reconnects.dropFirst()) { _ in
            guard ImageRetry.shouldRetry(hasURL: url != nil, lastLoadFailed: loadFailed) else { return }
            loadFailed = false
            retry += 1
        }
    }

    private func load() async {
        guard let url else { image = nil; shownURL = nil; shownPixel = 0; return }
        // No real size yet: wait for layout instead of decoding a tiny copy.
        guard pixel >= 64 else { return }
        if shownURL == url, image != nil, shownPixel >= pixel { return }
        if let hit = ImagePipeline.shared.cached(url, pixel: pixel) {
            let shown = trimFrame ? await FrameTrimmer.trimmed(hit, url: url, pixel: pixel) : hit
            guard !Task.isCancelled else { return }
            image = shown; shownURL = url; shownPixel = pixel; return
        }
        // Progressive: small copy first (fast), then the full one.
        if let lowURL, shownURL != lowURL, image == nil {
            if let low = await ImagePipeline.shared.image(lowURL, pixel: lowPixel) {
                let shown = trimFrame ? await FrameTrimmer.trimmed(low, url: lowURL, pixel: lowPixel) : low
                guard !Task.isCancelled else { return }
                if image == nil { withAnimation(Motion.fade) { image = shown; shownURL = lowURL; shownPixel = lowPixel } }
            }
        }
        var got = await ImagePipeline.shared.image(url, pixel: pixel)
        // QBB2-18: the full-size file failed (a slow or dropped download of a 3840 px original): the big fixed size
        // instead, so the small first copy never stays on screen as the final picture.
        if got == nil, !Task.isCancelled, let fallback = Self.fallback(url) {
            got = await ImagePipeline.shared.image(fallback, pixel: pixel)
        }
        guard let loaded = got else {
            if !Task.isCancelled {
                loadFailed = true
                if attempts < 2 {
                    attempts += 1
                    try? await Task.sleep(nanoseconds: attempts == 1 ? 1_500_000_000 : 4_000_000_000)
                    if !Task.isCancelled { retry += 1 }
                }
            }
            return
        }
        let img = trimFrame ? await FrameTrimmer.trimmed(loaded, url: url, pixel: pixel) : loaded
        guard !Task.isCancelled else { return }
        loadFailed = false
        attempts = 0
        // QBB2-21: a 150 ms cross-fade (was 0.3 s) - the picture never pops in, and never lags behind the scroll.
        // A picture already in the cache is shown in the first frame (init), with no fade at all.
        withAnimation(.easeOut(duration: Motion.Duration.quick)) { image = img; shownURL = url; shownPixel = pixel }
    }
}

extension RemoteImage {
    /// "original" → "w780" (valid for posters, backdrops and logos), "h632" faces → "w185"; nil for anything else.
    static func fallback(_ url: URL) -> URL? {
        let s = url.absoluteString
        if s.contains("/t/p/original/") { return URL(string: s.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w780/")) }
        if s.contains("/t/p/w1280/") { return URL(string: s.replacingOccurrences(of: "/t/p/w1280/", with: "/t/p/w780/")) }
        if s.contains("/t/p/h632/") { return URL(string: s.replacingOccurrences(of: "/t/p/h632/", with: "/t/p/w185/")) }
        return nil
    }
}

/// Crops a frame painted around a picture (ArtFrame finds it on a small grey copy), off the main thread, once per
/// picture and size.
enum FrameTrimmer {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 60 * 1024 * 1024
        return c
    }()

    private static func key(_ url: URL, _ pixel: Int) -> NSString { "\(url.absoluteString)#\(pixel)#trim" as NSString }

    static func cached(_ url: URL, pixel: Int) -> UIImage? { cache.object(forKey: key(url, pixel)) }

    static func trimmed(_ image: UIImage, url: URL, pixel: Int) async -> UIImage {
        let k = key(url, pixel)
        if let hit = cache.object(forKey: k) { return hit }
        let out = await Task.detached(priority: .userInitiated) { trim(image) }.value
        let cost = Int(out.size.width * out.size.height * out.scale * out.scale * 4)
        cache.setObject(out, forKey: k, cost: cost)
        return out
    }

    static func trim(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let W = cg.width, H = cg.height
        guard W >= 64, H >= 64 else { return image }
        let w = 160
        let h = max(16, Int((Double(H) * Double(w) / Double(W)).rounded()))
        var luma = [UInt8](repeating: 0, count: w * h)
        let drawn = luma.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return image }
        let ins = ArtFrame.insets(luma: luma, width: w, height: h)
        guard !ins.isZero else { return image }
        let sx = Double(W) / Double(w), sy = Double(H) / Double(h)
        let x = Double(ins.left) * sx, y = Double(ins.top) * sy
        let cw = Double(W) - Double(ins.left + ins.right) * sx
        let ch = Double(H) - Double(ins.top + ins.bottom) * sy
        guard cw > Double(W) / 2, ch > Double(H) / 2,
              let cropped = cg.cropping(to: CGRect(x: x, y: y, width: cw, height: ch).integral) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }
}

extension TMDBImage {
    /// The picture at one fixed served width ("w500", "w1280"). TMDB serves its whole size list for every picture
    /// type (checked: w1280 posters and w500 backdrops answer 200), so this works for posters, backdrops and stills.
    static func sized(_ path: String?, width: Int) -> URL? {
        guard let p = rasterPath(path) else { return nil }
        return URL(string: base + "w\(width)" + p)
    }

    /// The full-resolution file ("original", or h632 for faces).
    static func originalURL(_ path: String?, _ kind: Kind) -> URL? {
        guard let p = rasterPath(path) else { return nil }
        return URL(string: base + (kind == .profile ? "h632" : "original") + p)
    }
}
