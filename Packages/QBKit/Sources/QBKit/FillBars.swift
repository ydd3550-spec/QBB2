import Foundation

// MARK: - QBB2-20: black bars burned into the film, cut away while "fill" is on

/// QBB2-20 (build 47): with ملء الشاشة on, a film still showed black bars top and bottom (~5 % each) and a black strip
/// on the left. They are part of the video itself (a 2.35:1 film saved inside a 16:9 file, a web/HDTV rip with a
/// dark column), so cutting the file's frame to the screen's shape still left them. While filling, the picture's
/// real area is found on small grey copies of frames and the fill is cut inside it.

/// Share of the frame (0...1) taken by the bar on each side.
public struct FrameInsets: Equatable, Sendable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    public init(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }

    public static let zero = FrameInsets()

    public var isZero: Bool { top <= 0 && bottom <= 0 && left <= 0 && right <= 0 }

    func edgewiseMin(_ o: FrameInsets) -> FrameInsets {
        FrameInsets(top: min(top, o.top), bottom: min(bottom, o.bottom), left: min(left, o.left), right: min(right, o.right))
    }

    func differs(from o: FrameInsets, by d: Double) -> Bool {
        abs(top - o.top) > d || abs(bottom - o.bottom) > d || abs(left - o.left) > d || abs(right - o.right) > d
    }

    func rounded(_ step: Double) -> FrameInsets {
        func r(_ v: Double) -> Double { (max(0, v) / step).rounded() * step }
        return FrameInsets(top: r(top), bottom: r(bottom), left: r(left), right: r(right))
    }
}

/// A part of the frame in the frame's own share (0...1): what a sampled picture shows.
public struct FrameArea: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let whole = FrameArea(x: 0, y: 0, width: 1, height: 1)
}

/// What one sample says about the bars, in shares of the whole frame. An edge marked `bound` was not seen to the
/// frame's edge (the sample showed only the cut picture and found picture right at its edge): the bar there is at
/// most that much, never more.
public struct BarObservation: Equatable, Sendable {
    public var insets: FrameInsets
    public var boundTop = false
    public var boundBottom = false
    public var boundLeft = false
    public var boundRight = false

    public init(insets: FrameInsets, boundTop: Bool = false, boundBottom: Bool = false, boundLeft: Bool = false,
                boundRight: Bool = false) {
        self.insets = insets
        self.boundTop = boundTop
        self.boundBottom = boundBottom
        self.boundLeft = boundLeft
        self.boundRight = boundRight
    }
}

public enum BarScan {
    /// A pixel at or under this (0...255) is black.
    public static let darkPixel: UInt8 = 28
    /// A row/column is bar when this share of its pixels is black and its mean is at most `darkMean`.
    public static let darkShare: Double = 0.97
    public static let darkMean: Double = 24
    /// Bars never take more than this of the height (per side; 2.35:1 in 4:3 is 21.6 %) or the width.
    public static let maxVertical: Double = 0.26
    public static let maxHorizontal: Double = 0.22
    /// Added to a found bar, so the soft line where bar meets picture is cut too.
    public static let margin: Double = 0.004

    /// The bars of one grey picture (`luma` row by row from the top, `width` × `height`). Rows are judged on their
    /// outer parts only (left and right 22 %): subtitles sit in the middle, often inside the bottom bar. Columns
    /// are judged on the picture's rows only. Nil when the picture cannot be trusted (too dark: a fade, a night
    /// scene; or nearly all black).
    public static func insets(luma: [UInt8], width w: Int, height h: Int) -> FrameInsets? {
        guard w >= 32, h >= 24, luma.count >= w * h else { return nil }
        let outer = max(4, w * 22 / 100)
        func dark(_ count: Int, _ sum: Int, _ black: Int) -> Bool {
            count > 0 && Double(black) >= darkShare * Double(count) && Double(sum) <= darkMean * Double(count)
        }
        func rowDark(_ r: Int) -> Bool {
            var sum = 0, black = 0, count = 0
            let base = r * w
            for c in 0..<w where c < outer || c >= w - outer {
                let v = luma[base + c]
                sum += Int(v)
                if v <= darkPixel { black += 1 }
                count += 1
            }
            return dark(count, sum, black)
        }
        let maxRows = Int(Double(h) * maxVertical)
        var top = 0
        while top < maxRows, rowDark(top) { top += 1 }
        var bottom = 0
        while bottom < maxRows, rowDark(h - 1 - bottom) { bottom += 1 }
        // Dark that runs past the largest bar is a dark picture, not bars.
        if top >= maxRows || bottom >= maxRows { return nil }
        let r0 = top, r1 = h - bottom
        func colDark(_ c: Int) -> Bool {
            var sum = 0, black = 0, count = 0
            for r in r0..<r1 {
                let v = luma[r * w + c]
                sum += Int(v)
                if v <= darkPixel { black += 1 }
                count += 1
            }
            return dark(count, sum, black)
        }
        let maxCols = Int(Double(w) * maxHorizontal)
        var left = 0
        while left < maxCols, colDark(left) { left += 1 }
        var right = 0
        while right < maxCols, colDark(w - 1 - right) { right += 1 }
        if left >= maxCols || right >= maxCols { return nil }
        // The picture inside must be bright enough to tell bars from a dark scene.
        var sum = 0, count = 0
        for r in r0..<r1 {
            let base = r * w
            for c in left..<(w - right) { sum += Int(luma[base + c]); count += 1 }
        }
        guard count > 0, Double(sum) / Double(count) >= darkMean + 8 else { return nil }
        func share(_ n: Int, _ of: Int) -> Double { n > 0 ? Double(n) / Double(of) + margin : 0 }
        var t = share(top, h), b = share(bottom, h), l = share(left, w), rr = share(right, w)
        // Real bars come in pairs (letterbox top + bottom, pillarbox left + right); a dark side alone is most often
        // the scene (a night sky, a dark wall). One side may only pass the other by a little; a thin strip on one
        // side alone (a rip's dark column) is allowed up to a few per cent.
        let tv = min(t, max(b + 0.01, 0.02)), bv = min(b, max(t + 0.01, 0.02))
        let lh = min(l, max(rr + 0.01, 0.04)), rh = min(rr, max(l + 0.01, 0.04))
        t = tv; b = bv; l = lh; rr = rh
        return FrameInsets(top: t, bottom: b, left: l, right: rr)
    }

    /// One sample's bars in shares of the whole frame. `shown` is the part of the frame the sampled picture showed
    /// (the whole frame, or the cut VLC was drawing). An edge of `shown` inside the frame with no bar found at it
    /// is only an upper bound.
    public static func observe(_ sample: FrameInsets, shown: FrameArea) -> BarObservation {
        let edge = 0.002
        let top = shown.y, left = shown.x
        let bottom = max(0, 1 - shown.y - shown.height), right = max(0, 1 - shown.x - shown.width)
        var o = BarObservation(insets: FrameInsets(
            top: top + sample.top * shown.height,
            bottom: bottom + sample.bottom * shown.height,
            left: left + sample.left * shown.width,
            right: right + sample.right * shown.width))
        o.boundTop = top > edge && sample.top <= 0
        o.boundBottom = bottom > edge && sample.bottom <= 0
        o.boundLeft = left > edge && sample.left <= 0
        o.boundRight = right > edge && sample.right <= 0
        return o
    }
}

/// QBB2-20: the bars kept from sample to sample. A bigger cut is only taken when the last samples all agree (2-3 of
/// them, about 10 s apart: one dark shot never zooms the film); picture found in a bar gives it back at once.
public struct BarTracker: Sendable {
    public private(set) var accepted = FrameInsets.zero
    private var history: [FrameInsets] = []
    public var needed = 2
    public var keep = 3
    /// Changes smaller than this are not applied (no jitter).
    public var step: Double = 0.004

    public init() {}

    public mutating func reset() {
        accepted = .zero
        history = []
    }

    /// Feeds one sample; true when the cut changed.
    @discardableResult
    public mutating func feed(_ o: BarObservation) -> Bool {
        var v = o.insets
        if o.boundTop { v.top = min(v.top, accepted.top) }
        if o.boundBottom { v.bottom = min(v.bottom, accepted.bottom) }
        if o.boundLeft { v.left = min(v.left, accepted.left) }
        if o.boundRight { v.right = min(v.right, accepted.right) }
        history.append(v)
        if history.count > keep { history.removeFirst(history.count - keep) }
        var next: FrameInsets
        if history.count >= needed {
            next = history.dropFirst().reduce(history[0]) { $0.edgewiseMin($1) }
        } else {
            // Too early to cut more; picture in a bar still gives it back.
            next = accepted.edgewiseMin(v)
        }
        next = next.rounded(0.001)
        guard next.differs(from: accepted, by: step) else { return false }
        accepted = next
        return true
    }
}

/// QBB2-20: VLC's crop for filling a screen: the screen's shape cut, centred, from the picture's real area (the frame
/// without its bars). Pixel rect in the video's own pixels.
public struct FillCropRect: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// VLC's crop geometry "WxH+X+Y".
    public var geometry: String { "\(width)x\(height)+\(x)+\(y)" }

    /// The part of the frame it shows.
    public func area(videoWidth vw: Double, videoHeight vh: Double) -> FrameArea {
        guard vw > 0, vh > 0 else { return .whole }
        return FrameArea(x: Double(x) / vw, y: Double(y) / vh, width: Double(width) / vw, height: Double(height) / vh)
    }

    /// Nil without a screen or a video size.
    public static func make(screenWidth sw: Double, screenHeight sh: Double, videoWidth vw: Double, videoHeight vh: Double,
                            bars: FrameInsets = .zero) -> FillCropRect? {
        guard sw > 0, sh > 0, vw > 0, vh > 0 else { return nil }
        // The real area, never under half the frame either way.
        let l = min(max(0, bars.left), 0.25), r = min(max(0, bars.right), 0.25)
        let t = min(max(0, bars.top), 0.25), b = min(max(0, bars.bottom), 0.25)
        let ax: Double = vw * l, ay: Double = vh * t
        let aw: Double = vw * (1 - l - r), ah: Double = vh * (1 - t - b)
        let target: Double = sw / sh
        var cw: Double = aw, ch: Double = ah
        if aw / ah > target { cw = ah * target } else { ch = aw / target }
        let w = max(2, Int(cw.rounded())), h = max(2, Int(ch.rounded()))
        var x = Int((ax + (aw - Double(w)) / 2).rounded()), y = Int((ay + (ah - Double(h)) / 2).rounded())
        x = min(max(0, x), max(0, Int(vw) - w))
        y = min(max(0, y), max(0, Int(vh) - h))
        return FillCropRect(x: x, y: y, width: min(w, Int(vw)), height: min(h, Int(vh)))
    }
}

/// QBB2-65: where VLC's drawing view goes so the film fills (or, for the bar crop, fits) the screen. VLC always draws
/// the whole frame fitted, centred, in its view; the view is made bigger (same shape as the screen) and moved so the
/// picture's real area (the frame without its burned-in bars) covers the screen with no stretching, centred; the
/// player clips the rest. Replaces libVLC's crop geometry, which MobileVLCKit 3's iOS output did not apply reliably.
public struct FillZoom: Equatable, Sendable {
    /// The drawing view's centre and size, in the player view's own points.
    public var centerX: Double
    public var centerY: Double
    public var width: Double
    public var height: Double
    /// The enlargement (1 = the plain fit).
    public var scale: Double

    public init(centerX: Double, centerY: Double, width: Double, height: Double, scale: Double) {
        self.centerX = centerX
        self.centerY = centerY
        self.width = width
        self.height = height
        self.scale = scale
    }

    /// The plain fit: the view as it is.
    public static func identity(viewWidth vw: Double, viewHeight vh: Double) -> FillZoom {
        FillZoom(centerX: vw / 2, centerY: vh / 2, width: vw, height: vh, scale: 1)
    }

    /// `cover` true: the real area covers the whole view (fill); false: the real area is as big as fits (bar crop).
    /// Nil without a view or a video size. The enlargement is never under 1 and never over `maxScale`.
    public static func make(viewWidth w: Double, viewHeight h: Double, videoWidth vw: Double, videoHeight vh: Double,
                            bars: FrameInsets = .zero, cover: Bool, maxScale: Double = 3) -> FillZoom? {
        guard w > 0, h > 0, vw > 0, vh > 0 else { return nil }
        let a: Double = vw / vh
        // The frame as VLC fits it, centred in the view.
        let fw: Double = min(w, h * a)
        let fh: Double = fw / a
        let fx: Double = (w - fw) / 2, fy: Double = (h - fh) / 2
        // The real area inside it (never under half the frame either way).
        let l = min(max(0, bars.left), 0.25), r = min(max(0, bars.right), 0.25)
        let t = min(max(0, bars.top), 0.25), b = min(max(0, bars.bottom), 0.25)
        let rw: Double = fw * (1 - l - r), rh: Double = fh * (1 - t - b)
        guard rw > 0, rh > 0 else { return nil }
        let rcx: Double = fx + fw * l + rw / 2, rcy: Double = fy + fh * t + rh / 2
        var k: Double = cover ? max(w / rw, h / rh) : min(w / rw, h / rh)
        k = min(max(1, k), max(1, maxScale))
        // Enlarged about the view's centre, then moved so the real area's centre lands on the view's centre.
        let dx: Double = rcx - w / 2, dy: Double = rcy - h / 2
        return FillZoom(centerX: w / 2 - k * dx, centerY: h / 2 - k * dy, width: w * k, height: h * k, scale: k)
    }
}
