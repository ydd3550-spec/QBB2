import SwiftUI
import WebKit
import QBKit

// Trailers play inside the app with every piece of YouTube chrome hidden:
// - the privacy-enhanced player (youtube-nocookie.com), as on the website, through the IFrame API with controls=0,
//   rel=0, iv_load_policy=3, cc_load_policy=0, disablekb=1, fs=0, playsinline=1;
// - the page is loaded from the app's own https origin (https://<bundle id>), which YouTube's embed rules ask of an
//   app: the player then gets a proper Referer and origin. Loading it as youtube.com (as before) made YouTube refuse
//   every video (error 152/153), which is why every film said لا يوجد إعلان;
// - the web view is rendered a little larger than the visible frame and clipped, so the top title bar and the
//   corner watermark sit outside the frame; it never receives touches;
// - our artwork stays on top until clean playback is running (≥1.2 s in, at HD or after 3 s), then cross-fades;
// - playback stops ~3 s before the end, so the end screen never shows.
// Quality: we ask for hd2160 (vq hint + setPlaybackQuality + setPlaybackQualityRange). YouTube treats these as hints
// and mostly picks the quality from the player size and the connection, so the Home hero draws the player at twice
// its size and scales it down (YouTube then believes it fills a much larger screen).
//
// Two kinds (QBB2-7):
// - Home hero (`interactive == false`): no YouTube control ever shows. A style sheet injected into every frame
//   (the YouTube frame included) hides YouTube's buttons, bars, spinner, pause overlay and watermark, and nothing
//   can be touched (pointer-events none, the web view takes no touches).
// - The trailer window on a title's page (`interactive == true`): the same youtube-nocookie embed and parameters as
//   the website's Details.jsx. Tapping the video pauses and plays it, and YouTube's own red play button shows on its
//   cover and when paused (the only red allowed in the app).

/// One trailer's state, shared by the web view and our own controls.
@MainActor
final class TrailerEngine: ObservableObject {
    enum Phase: Equatable { case idle, loading, showing, paused, ended, failed }

    @Published private(set) var phase: Phase = .idle
    // QBB2-13: time, duration and quality are not @Published. They change 4 times a second while a trailer plays,
    // and publishing them redrew the whole Home hero for nothing (no Home view reads them). The trailer window
    // (`interactive`) still shows them in its accessibility value (`status`, read by the UI tests), so there a change
    // is still announced; no view reads `duration`.
    private(set) var time: Double = 0 { willSet { if interactive, newValue != time { objectWillChange.send() } } }
    private(set) var duration: Double = 0
    private(set) var quality = "" { willSet { if interactive, newValue != quality { objectWillChange.send() } } }
    /// YouTube's error code when it refused the video (shown to UI tests only).
    @Published private(set) var errorCode: Int?
    @Published var muted = true { didSet { if oldValue != muted { js(muted ? "player.mute()" : "player.unMute()") } } }

    fileprivate weak var web: WKWebView?
    /// The trailer window (taps reach YouTube, which pauses and plays); false for the Home hero.
    var interactive = false
    /// The YouTube player is in the page (its own cover shows from here on).
    @Published private(set) var ready = false
    private var wantPlaying = true
    private var timeout: Task<Void, Never>?

    var visible: Bool { phase == .showing || phase == .paused }

    /// One line for UI tests: what the trailer is doing ("showing t=4.2 q=hd1080").
    var status: String {
        let t = String(format: "%.1f", time)
        return "\(phase) t=\(t) q=\(quality.isEmpty ? "-" : quality)" + (errorCode.map { " e=\($0)" } ?? "") + (ready ? " r=1" : "")
    }

    func start() {
        phase = .loading
        errorCode = nil
        time = 0; duration = 0; ready = false
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            guard !Task.isCancelled, let self, self.phase == .loading, !(self.interactive && self.ready) else { return }
            self.phase = .failed
        }
    }

    func setPlaying(_ on: Bool) {
        wantPlaying = on
        guard ready, phase != .ended, phase != .failed else { return }
        js(on ? "player.playVideo()" : "player.pauseVideo()")
    }

    func seek(_ t: Double) {
        guard ready else { return }
        js("player.seekTo(\(max(0, t)), true)")
        time = t
    }

    func replay() {
        guard ready else { return }
        phase = .loading
        js("player.seekTo(0, true); player.playVideo()")
    }

    fileprivate func handle(_ body: [String: Any]) {
        guard let e = body["e"] as? String else { return }
        switch e {
        case "ready":
            ready = true
            js(muted ? "player.mute()" : "player.unMute()")
            js(wantPlaying ? "player.playVideo()" : "player.pauseVideo()")
        case "state":
            let s = (body["s"] as? NSNumber)?.intValue ?? -1
            if s == 0 { if interactive { timeout?.cancel(); phase = .paused } else { finish() } }
            if interactive, s == 1, phase == .loading || phase == .ended { timeout?.cancel(); phase = .showing }
            if s == 2, phase == .showing { phase = .paused }
            if s == 1, phase == .paused { phase = .showing }
        case "time":
            let t = (body["t"] as? NSNumber)?.doubleValue ?? 0
            let d = (body["d"] as? NSNumber)?.doubleValue ?? 0
            quality = body["q"] as? String ?? quality
            time = t
            duration = d
            // QBB2-20: the hero starts past the opening (heroStart), so "played cleanly" is counted from there.
            let from = interactive ? 0 : Self.heroStart
            if phase == .loading, t >= from + 1.2, Self.goodQuality(quality) || t >= from + 3.0 {
                timeout?.cancel()
                phase = .showing
            }
            if !interactive, d > 8, d - t < 3.2, phase == .showing || phase == .loading { finish() }
        case "quality":
            quality = body["q"] as? String ?? quality
        case "error":
            timeout?.cancel()
            errorCode = (body["c"] as? NSNumber)?.intValue
            phase = .failed
        default:
            break
        }
    }

    private func finish() {
        js("player.pauseVideo()")
        timeout?.cancel()
        phase = .ended
    }

    /// QBB2-20: where the Home hero's muted trailer starts (seconds). A trailer's first seconds are usually a black
    /// card with a studio or distributor logo (المتحدة UNITED, rating cards); faded in over the hero they read as the
    /// poster turning black with only a logo left. Starting past them, the poster stays until real footage shows.
    static let heroStart: Double = 8

    static func goodQuality(_ q: String) -> Bool {
        ["hd720", "hd1080", "hd1440", "hd2160", "highres"].contains(q)
    }

    private func js(_ code: String) {
        web?.evaluateJavaScript("try{\(code)}catch(e){}", completionHandler: nil)
    }

    /// The app's own https origin, which the page is loaded from (YouTube's rules for apps: Referer = https://<bundle id>).
    static var origin: String { "https://" + (Bundle.main.bundleIdentifier ?? "com.y.qbb2").lowercased() }

    /// Hides every piece of YouTube's own chrome (Home hero only). Injected into every frame, YouTube's included.
    static let hideChromeCSS = """
    .ytp-chrome-top,.ytp-chrome-bottom,.ytp-chrome-controls,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-large-play-button,\
    .ytp-pause-overlay,.ytp-pause-overlay-container,.ytp-watermark,.ytp-bezel,.ytp-bezel-text-wrapper,.ytp-spinner,\
    .ytp-cued-thumbnail-overlay,.ytp-show-cards-title,.ytp-title,.ytp-title-channel,.ytp-youtube-button,.ytp-ce-element,\
    .ytp-endscreen-content,.ytp-autonav-endscreen,.ytp-paid-content-overlay,.ytp-impression-link,.ytp-contextmenu,\
    .ytp-overflow-button,.ytp-share-button,.ytp-mobile-a11y-hidden-seek-button,.ytp-unmute,.ytp-unmute-inner,\
    .ytmCuedOverlayHost,.ytmCuedOverlayPlayButton,.ytmCuedOverlayGradient,.player-controls-background,\
    .player-controls-content,.player-controls-top,.player-controls-bottom,.ytm-autonav-bar,.iv-branding,.branding-img,\
    .annotation,.ytp-cards-teaser,.ytp-iv-player-content{display:none!important;opacity:0!important;visibility:hidden!important}
    html,body,*{pointer-events:none!important;-webkit-user-select:none!important;cursor:none!important}
    """

    static func hideChromeScript() -> WKUserScript {
        let css = hideChromeCSS.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "")
        let js = "(function(){var s=document.createElement('style');s.textContent=`\(css)`;(document.head||document.documentElement).appendChild(s);})();"
        return WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
    }

    static func html(_ id: String, muted: Bool, interactive: Bool) -> String {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let lang = L10n.language.rawValue
        // Hero: drawn at twice its size and scaled down (higher quality), and untouchable.
        // Trailer window: the website's frame, full size, touchable.
        let frameCSS = interactive
            ? "#p,iframe{position:absolute;top:0;left:0;width:100%;height:100%;border:0}"
            : "#p,iframe{position:absolute;top:0;left:0;width:200%;height:200%;border:0;transform:scale(.5);transform-origin:0 0;pointer-events:none}"
        let mute = muted ? 1 : 0
        let vars = interactive
            ? "autoplay:1,rel:0,modestbranding:1,playsinline:1,controls:0,fs:0,iv_load_policy:3,disablekb:1,vq:'hd2160',hl:'\(lang)',mute:\(mute),enablejsapi:1,origin:'\(origin)',widget_referrer:'\(origin)'"
            : "autoplay:1,start:\(Int(heroStart)),mute:\(mute),playsinline:1,controls:0,rel:0,iv_load_policy:3,cc_load_policy:0,disablekb:1,fs:0,modestbranding:1,showinfo:0,enablejsapi:1,vq:'hd2160',origin:'\(origin)',widget_referrer:'\(origin)'"
        return """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;padding:0;background:#000;overflow:hidden;width:100%;height:100%}
        \(frameCSS)</style></head>
        <body><div id="p"></div>
        <script>
        var player,timer;
        function post(m){try{window.webkit.messageHandlers.qb.postMessage(m)}catch(e){}}
        function tick(){try{post({e:'time',t:player.getCurrentTime(),d:player.getDuration(),q:player.getPlaybackQuality()})}catch(e){}}
        function best(p){try{p.setPlaybackQualityRange&&p.setPlaybackQualityRange('hd2160','hd2160')}catch(x){};try{p.setPlaybackQuality('hd2160')}catch(x){}}
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('p',{videoId:'\(safe)',host:'https://www.youtube-nocookie.com',
            playerVars:{\(vars)},
            events:{
              onReady:function(e){best(e.target);\(muted ? "e.target.mute();" : "")e.target.playVideo();post({e:'ready'})},
              onStateChange:function(e){post({e:'state',s:e.data});clearInterval(timer);if(e.data==1){best(e.target);timer=setInterval(tick,250)}},
              onPlaybackQualityChange:function(e){post({e:'quality',q:e.data})},
              onError:function(e){post({e:'error',c:e.data})}}});
        }
        </script><script src="https://www.youtube.com/iframe_api"></script></body></html>
        """
    }
}

/// Bridges script messages to the engine (plain NSObject so WebKit can retain it without cycles).
private final class ScriptBridge: NSObject, WKScriptMessageHandler {
    weak var engine: TrailerEngine?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let engine = self.engine
        Task { @MainActor in engine?.handle(body) }
    }
}

/// The invisible-chrome YouTube web view.
struct YouTubeSurface: UIViewRepresentable {
    let videoID: String
    let engine: TrailerEngine
    let muted: Bool
    var interactive = false

    func makeCoordinator() -> ScriptBridgeHolder { ScriptBridgeHolder() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = false
        config.allowsAirPlayForMediaPlayback = false
        let bridge = ScriptBridge()
        bridge.engine = engine
        context.coordinator.bridge = bridge
        config.userContentController.add(bridge, name: "qb")
        if !interactive { config.userContentController.addUserScript(TrailerEngine.hideChromeScript()) }
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = interactive
        web.accessibilityElementsHidden = true
        engine.interactive = interactive
        engine.web = web
        // Loaded from the app's own origin (never as youtube.com): YouTube then plays the video instead of refusing it.
        web.loadHTMLString(TrailerEngine.html(videoID, muted: muted, interactive: interactive), baseURL: URL(string: TrailerEngine.origin + "/"))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: ScriptBridgeHolder) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "qb")
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }
}

final class ScriptBridgeHolder {
    fileprivate var bridge: ScriptBridge?
}

/// A trailer filling a frame (aspect-fill, then oversized a little, clipped), invisible until clean playback.
struct TrailerLayer: View {
    let key: String
    @ObservedObject var engine: TrailerEngine
    var muted = true
    /// How much larger than the frame the player is drawn (its title bar and watermark fall outside).
    var oversize: CGFloat = 1.32

    var body: some View {
        GeometryReader { g in
            let size = Self.coverSize(g.size, oversize: oversize)
            YouTubeSurface(videoID: key, engine: engine, muted: muted, interactive: false)
                .frame(width: size.width, height: size.height)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .clipped()
        .allowsHitTesting(false)
        .opacity(engine.visible ? 1 : 0)
        .animation(.easeInOut(duration: 0.6), value: engine.visible)
        .accessibilityHidden(true)
    }

    /// 16:9 video covering `box`, then enlarged so YouTube's edges fall outside it.
    static func coverSize(_ box: CGSize, oversize: CGFloat = 1.32) -> CGSize {
        guard box.width > 0, box.height > 0 else { return .zero }
        let ratio: CGFloat = 16 / 9
        var w = box.width, h = box.width / ratio
        if h < box.height { h = box.height; w = h * ratio }
        return CGSize(width: (w * oversize).rounded(), height: (h * oversize).rounded())
    }
}

// MARK: - The trailer window (as on the website: شاهد الإعلان opens a dark glass window titled الإعلان)

/// The website's Glisse modal, natively: a dark glass card over the page with the same spring (in: stiffness 520,
/// damping 42; out: 900, 60; the card grows from 0.92 and fades in over the first 60% while the scrim darkens),
/// a 48 pt bar with الإعلان and a close button, and the 16:9 trailer with rounded corners. YouTube's own controls are
/// hidden; one small button opens it full screen. Sound plays (he opened it). Close with the X, a tap outside or a
/// swipe down. Reduce Motion: fades only.
struct TrailerModal: View {
    let request: TrailerRequest
    let onClose: () -> Void
    @StateObject private var engine = TrailerEngine()
    @State private var progress: Double = 0
    @State private var drag: CGFloat = 0
    @State private var full = false
    @State private var closing = false
    /// Which of the title's trailers is playing (the next one is tried when YouTube refuses one).
    @State private var keyIndex = 0
    /// Bug fix (stage 2): the window gives a trailer one fresh load before it gives up on it (see the phase handler).
    @State private var reloads = 0

    private static let radius: CGFloat = 16
    private static let frameRadius: CGFloat = 12
    private static let bar: CGFloat = 48
    private static let pad: CGFloat = 20

    var body: some View {
        GeometryReader { geo in
            let inset = geo.safeAreaInsets
            let screen = CGSize(width: geo.size.width + inset.leading + inset.trailing,
                                height: geo.size.height + inset.top + inset.bottom)
            let cardW = min(screen.width - 32, 560)
            let videoW = cardW - Self.pad * 2
            let videoH = (videoW * 9 / 16).rounded()
            let cardH = Self.bar + Self.pad + videoH + Self.pad
            let cardX = (screen.width - cardW) / 2
            let cardY = ((screen.height - cardH) / 2).rounded()
            let videoRect = CGRect(x: cardX + Self.pad, y: cardY + Self.bar + Self.pad, width: videoW, height: videoH)
            let dragFade = Double(max(0, min(1, drag / 400)))

            ZStack(alignment: .topLeading) {
                // Scrim: the site's (black 62%), darkening as the window rises; solid black while full screen.
                Color.black
                    .opacity(full ? 1 : 0.62 * progress * (1 - dragFade))
                    .contentShape(Rectangle())
                    .onTapGesture { if !full { close() } }
                    .accessibilityHidden(true)

                ZStack(alignment: .topLeading) {
                    card(width: cardW, height: cardH)
                        .offset(x: cardX, y: cardY)
                        .opacity(full ? 0 : 1)
                    video(rect: videoRect, screen: screen, inset: inset)
                }
                .frame(width: screen.width, height: screen.height, alignment: .topLeading)
                .modifier(GlisseRise(progress: full ? 1 : progress, reduce: Motion.reduceMotion))
                .offset(y: full ? 0 : drag)
                .gesture(swipeDown, including: full ? .none : .all)
            }
            .frame(width: screen.width, height: screen.height, alignment: .topLeading)
            .offset(x: -inset.leading, y: -inset.top)
            // Placed in screen points; the card's own content keeps his language's direction.
            .environment(\.layoutDirection, .leftToRight)
        }
        .statusBarHidden(full)
        .persistentSystemOverlays(full ? .hidden : .automatic)
        .onAppear {
            engine.muted = false
            engine.start()
            withAnimation(Motion.reduceMotion ? .easeOut(duration: 0.2) : .interpolatingSpring(mass: 1, stiffness: 520, damping: 42)) {
                progress = 1
            }
        }
        .onDisappear {
            engine.setPlaying(false)
            if full { Orientation.set(.portrait) }
        }
        .onChange(of: engine.phase) { _, phase in
            guard phase == .failed, !closing else { return }
            // YouTube refused this video (or it never loaded): the next trailer of the title, else the window closes
            // by itself. Nothing is written on screen.
            let keys = request.keys
            // QBB2-15: only a refusal by YouTube tries the next trailer; YouTube not loading at all closes at once
            // (each extra trailer used to add 14 s of black window).
            if TrailerRetry.tryNext(errorCode: engine.errorCode, hasNext: keyIndex + 1 < keys.count) {
                keyIndex += 1
                engine.start()
            } else if reloads == 0 {
                // Bug fix (stage 2): opened from a title's page, the window closed again at once. The page's own
                // muted copy of the same trailer was still loaded under the window, and the window's player could
                // report an error straight away - with no other trailer to try, that closed the window before it
                // showed anything. Now the page lets go of its copy first (DetailsView), and a first failure gets
                // one fresh load of the same trailer instead of closing.
                reloads += 1
                engine.start()
            } else {
                close()
            }
        }
        .screenID("trailer.modal")
        .accessibilityValue(engine.status + " k=\(keyIndex + 1)/\(request.keys.count)")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    // MARK: card: dark glass, bar with the title and the close button

    private func card(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("الإعلان"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.12), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.13), lineWidth: Theme.hair))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("trailer.close")
            }
            .padding(.leading, Self.pad)
            .padding(.trailing, 4)
            .frame(height: Self.bar)
            Spacer(minLength: 0)
        }
        .environment(\.layoutDirection, L10n.language.direction)
        .frame(width: width, height: height)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.Site.window.opacity(Theme.Site.windowAlpha)
            }
            .environment(\.colorScheme, .dark)
        }
        // As on the website: no drop shadow and no rim line on windows.
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    // MARK: the trailer: one view that moves between the card and the full screen (never reloaded)

    private func video(rect: CGRect, screen: CGSize, inset: EdgeInsets) -> some View {
        // Full screen: the app turns to landscape (as the player does) and the trailer fills it at 16:9, the shrink
        // button in the top corner. In the window: YouTube's own embed, as on the website (tap pauses and plays,
        // its red play button on the cover and when paused).
        let fit: CGSize = {
            let h = min(screen.height, screen.width * 9 / 16)
            return CGSize(width: (h * 16 / 9).rounded(), height: h.rounded())
        }()
        let size = full ? fit : rect.size
        let center = full ? CGPoint(x: screen.width / 2, y: screen.height / 2) : CGPoint(x: rect.midX, y: rect.midY)
        let corner = full ? 0 : Self.frameRadius
        return ZStack {
            Color.black
            let keys = request.keys
            YouTubeSurface(videoID: keys[min(keyIndex, keys.count - 1)], engine: engine, muted: false, interactive: true)
                .id("\(keyIndex)-\(reloads)")
                .accessibilityHidden(true)
            if !engine.ready || engine.phase == .failed {
                SiteSpinner(size: .lg)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .position(center)
        .overlay(alignment: full ? .topTrailing : .topLeading) {
            // Window: bottom corner of the video. Full screen: top corner of the screen.
            fullButton
                .padding(.top, full ? max(10, inset.top) : 0)
                .padding(.trailing, full ? max(16, inset.trailing) : 0)
                .offset(x: full ? 0 : rect.maxX - 44 - 6, y: full ? 0 : rect.maxY - 44 - 6)
                .opacity(engine.phase == .failed ? 0 : 1)
        }
        .animation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(mass: 1, stiffness: 300, damping: 32), value: full)
        .animation(Motion.fade, value: engine.phase)
    }

    /// The video's own still (YouTube's 16:9 frame) until clean playback begins.
    private func poster(_ size: CGSize) -> some View {
        // QBB2-18: the 1280 px still first (hqdefault is 480 px with black bands, blown up 2.5x it looked pixelated),
        // then the 640 px one, then hqdefault only when the video has nothing bigger.
        URLImage(url: URL(string: "https://i.ytimg.com/vi/\(request.key)/maxresdefault.jpg"), pixel: Screen.pixels(max(size.width, size.height)),
                 fallbacks: ["sddefault", "hqdefault"].compactMap { URL(string: "https://i.ytimg.com/vi/\(request.key)/\($0).jpg") })
            .frame(width: size.width, height: size.height)
            .clipped()
            .accessibilityHidden(true)
    }

    /// The one control on the trailer: small, dark, sharp.
    private var fullButton: some View {
        Button {
            Haptics.press()
            let going = !full
            Orientation.set(going ? .landscape : .portrait)
            withAnimation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(mass: 1, stiffness: 300, damping: 32)) { full = going }
        } label: {
            Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28)
                // QBB2-19 (Liquid Glass UI Card): a control over a picture is glass on iOS 26; the dark see-through face before.
                .glassSurface(Circle(), style: .player) { Circle().fill(Color.black.opacity(0.55)) }
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: Theme.hair))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(full ? L("تصغير") : L("ملء الشاشة"))
        .accessibilityIdentifier("trailer.fullscreen")
    }

    // MARK: closing

    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard !closing else { return }
                drag = max(0, v.translation.height)
            }
            .onEnded { v in
                guard !closing else { return }
                let projected = v.predictedEndTranslation.height
                let speed = Double(v.velocity.height)
                if drag > 120 || projected > 320 {
                    close(flick: speed, projected: Double(projected))
                } else {
                    // QBB2-15: springs back from the finger's speed (still moving down = away from the rest spot).
                    let rel = FlingMotion.relativeVelocity(-speed, distance: Double(drag))
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 520, damping: 42, initialVelocity: rel)) { drag = 0 }
                }
            }
    }

    /// `flick`: the finger's downward speed when the swipe closed it (nil for the X, a tap outside, a failed load).
    private func close(flick: Double? = nil, projected: Double = 0) {
        guard !closing else { return }
        closing = true
        Haptics.press()
        engine.setPlaying(false)
        if full { Orientation.set(.portrait) }
        let reduce = Motion.reduceMotion
        // QBB2-15: a swipe that closes it lets the window keep going down at the finger's speed while it fades
        // (it used to stop where the finger let go).
        if let flick, !reduce, drag > 0 {
            let target = FlingMotion.exitTarget(current: Double(drag), predicted: max(projected, Double(drag)), offscreen: Double(drag) + 240)
            let rel = FlingMotion.relativeVelocity(max(0, flick), distance: target - Double(drag))
            withAnimation(.interpolatingSpring(mass: 1, stiffness: 900, damping: 60, initialVelocity: rel)) { drag = CGFloat(target) }
        }
        let anim: Animation = reduce ? .easeIn(duration: 0.15) : .interpolatingSpring(mass: 1, stiffness: 900, damping: 60)
        withAnimation(anim, completionCriteria: .logicallyComplete) {
            progress = 0
            full = false
        } completion: {
            onClose()
        }
    }
}

/// The Glisse card motion: scale 0.92 → 1 and opacity over the first 60% of the spring.
private struct GlisseRise: ViewModifier, Animatable {
    var progress: Double
    let reduce: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = max(0, min(1, progress))
        content
            .scaleEffect(reduce ? 1 : 0.92 + 0.08 * progress)
            .opacity(min(1, t / 0.6))
    }
}

/// A picture from any https link (not a TMDB path), decoded to the size it is shown at.
struct URLImage: View {
    let url: URL?
    let pixel: Int
    /// Tried in order when the link above answers with nothing (QBB2-18).
    var fallbacks: [URL] = []
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            }
        }
        .clipped()
        .task(id: url) {
            guard let url else { return }
            if let hit = ImagePipeline.shared.cached(url, pixel: pixel) { image = hit; return }
            var img = await ImagePipeline.shared.image(url, pixel: pixel)
            for next in fallbacks where img == nil && !Task.isCancelled {
                img = await ImagePipeline.shared.image(next, pixel: pixel)
            }
            guard !Task.isCancelled, let img else { return }
            withAnimation(Motion.fade) { image = img }
        }
    }
}
