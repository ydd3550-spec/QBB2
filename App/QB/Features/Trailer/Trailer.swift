import SwiftUI
import WebKit
import QBKit

// Trailers play inside the app with every piece of YouTube chrome hidden:
// - IFrame API with controls=0, rel=0, iv_load_policy=3, cc_load_policy=0, disablekb=1, fs=0, playsinline=1;
// - the web view is rendered 1.32× larger than the visible frame and clipped, so the top title bar and the
//   corner watermark sit outside the frame; it never receives touches;
// - our artwork stays on top until clean playback is running (≥1.2 s in, at HD or after 3 s), then cross-fades;
// - playback stops ~3 s before the end, so the end screen never shows.
// Quality: we ask for hd2160 (vq hint + setPlaybackQuality). YouTube treats both as hints and mostly picks the
// quality from the player size and the connection, so the large render size is what really raises it.

/// One trailer's state, shared by the web view and our own controls.
@MainActor
final class TrailerEngine: ObservableObject {
    enum Phase: Equatable { case idle, loading, showing, paused, ended, failed }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var quality = ""
    @Published var muted = true { didSet { if oldValue != muted { js(muted ? "player.mute()" : "player.unMute()") } } }

    fileprivate weak var web: WKWebView?
    private var ready = false
    private var wantPlaying = true
    private var timeout: Task<Void, Never>?

    var visible: Bool { phase == .showing || phase == .paused }

    func start() {
        phase = .loading
        time = 0; duration = 0; ready = false
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            guard !Task.isCancelled, let self, self.phase == .loading else { return }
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
            if s == 0 { finish() }
            if s == 2, phase == .showing { phase = .paused }
            if s == 1, phase == .paused { phase = .showing }
        case "time":
            let t = (body["t"] as? NSNumber)?.doubleValue ?? 0
            let d = (body["d"] as? NSNumber)?.doubleValue ?? 0
            quality = body["q"] as? String ?? quality
            time = t
            duration = d
            if phase == .loading, t >= 1.2, Self.goodQuality(quality) || t >= 3.0 {
                timeout?.cancel()
                phase = .showing
            }
            if d > 8, d - t < 3.2, phase == .showing || phase == .loading { finish() }
        case "quality":
            quality = body["q"] as? String ?? quality
        case "error":
            timeout?.cancel()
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

    static func goodQuality(_ q: String) -> Bool {
        ["hd720", "hd1080", "hd1440", "hd2160", "highres"].contains(q)
    }

    private func js(_ code: String) {
        web?.evaluateJavaScript("try{\(code)}catch(e){}", completionHandler: nil)
    }

    static func html(_ id: String, muted: Bool) -> String {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <style>html,body{margin:0;padding:0;background:#000;overflow:hidden;width:100%;height:100%}
        #p,iframe{position:absolute;top:0;left:0;width:100%;height:100%;border:0;pointer-events:none}</style></head>
        <body><div id="p"></div>
        <script>
        var player,timer;
        function post(m){try{window.webkit.messageHandlers.qb.postMessage(m)}catch(e){}}
        function tick(){try{post({e:'time',t:player.getCurrentTime(),d:player.getDuration(),q:player.getPlaybackQuality()})}catch(e){}}
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('p',{videoId:'\(safe)',host:'https://www.youtube.com',
            playerVars:{autoplay:1,mute:\(muted ? 1 : 0),playsinline:1,controls:0,rel:0,iv_load_policy:3,cc_load_policy:0,
              disablekb:1,fs:0,modestbranding:1,showinfo:0,enablejsapi:1,vq:'hd2160',origin:'https://www.youtube.com'},
            events:{
              onReady:function(e){try{e.target.setPlaybackQuality('hd2160')}catch(x){};\(muted ? "e.target.mute();" : "")e.target.playVideo();post({e:'ready'})},
              onStateChange:function(e){post({e:'state',s:e.data});clearInterval(timer);if(e.data==1){timer=setInterval(tick,250)}},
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
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        engine.web = web
        web.loadHTMLString(TrailerEngine.html(videoID, muted: muted), baseURL: URL(string: "https://www.youtube.com"))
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

/// A trailer filling a frame (aspect-fill, then 1.32× oversize, clipped), invisible until clean playback.
struct TrailerLayer: View {
    let key: String
    @ObservedObject var engine: TrailerEngine
    var muted = true

    var body: some View {
        GeometryReader { g in
            let size = Self.coverSize(g.size)
            YouTubeSurface(videoID: key, engine: engine, muted: muted)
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
    static func coverSize(_ box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0 else { return .zero }
        let ratio: CGFloat = 16 / 9
        var w = box.width, h = box.width / ratio
        if h < box.height { h = box.height; w = h * ratio }
        return CGSize(width: (w * 1.32).rounded(), height: (h * 1.32).rounded())
    }
}

// MARK: - Full-screen trailer with our own controls

struct TrailerScreen: View {
    let request: TrailerRequest
    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = TrailerEngine()
    @State private var controls = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { g in
            let videoH = (g.size.width * 9 / 16).rounded()
            ZStack {
                Color.black.ignoresSafeArea()
                TrailerLayer(key: request.key, engine: engine, muted: false)
                    .frame(width: g.size.width, height: videoH)
                if !engine.visible && engine.phase != .ended && engine.phase != .failed {
                    QRefreshIndicator(pull: 1, refreshing: true)
                }
                if engine.phase == .failed {
                    VStack(spacing: 12) {
                        Image(systemName: "play.slash.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text2)
                        Text(L("ما قدرنا نشغّل الإعلان")).font(Typo.secondary()).foregroundStyle(Theme.text2)
                    }
                }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }
                overlayControls(width: g.size.width, videoH: videoH)
                    .opacity(controls ? 1 : 0)
                    .allowsHitTesting(controls)
                    .animation(Motion.fade, value: controls)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            engine.muted = false
            engine.start()
            scheduleHide()
        }
        .onDisappear { engine.setPlaying(false) }
        .statusBarHidden(!controls)
        .screenID("trailer.screen")
    }

    private func overlayControls(width: CGFloat, videoH: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CircleButton(icon: "xmark", size: 36) { dismiss() }
                    .accessibilityIdentifier("trailer.close")
                    .accessibilityLabel(L("إغلاق"))
                Text(request.title).font(Typo.rowTitle()).foregroundStyle(.white).lineLimit(1)
                Spacer()
                MuteButton(muted: engine.muted) {
                    engine.muted.toggle()
                    scheduleHide()
                }
                .accessibilityIdentifier("trailer.mute")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Spacer()
            Button {
                Haptics.press()
                switch engine.phase {
                case .ended: engine.replay()
                case .paused: engine.setPlaying(true)
                default: engine.setPlaying(false)
                }
                scheduleHide()
            } label: {
                Image(systemName: engine.phase == .ended ? "arrow.counterclockwise" : (engine.phase == .paused ? "play.fill" : "pause.fill"))
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.black)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 64, height: 64)
                    .background(Color.white, in: Circle())
            }
            .buttonStyle(FlatPressStyle())
            .opacity(engine.visible || engine.phase == .ended ? 1 : 0)
            .accessibilityIdentifier("trailer.playpause")
            Spacer()
            scrubber
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .opacity(engine.duration > 0 ? 1 : 0)
        }
    }

    private var scrubber: some View {
        let shown = scrubbing ?? engine.time
        let fraction = engine.duration > 0 ? min(1, shown / engine.duration) : 0
        return VStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 4)
                    Capsule().fill(Color.white).frame(width: max(4, (g.size.width * fraction).rounded()), height: 4)
                    Circle().fill(Color.white).frame(width: 14, height: 14)
                        .offset(x: (g.size.width * fraction - 7).rounded())
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        scrubbing = max(0, min(1, v.location.x / max(1, g.size.width))) * engine.duration
                        hideTask?.cancel()
                    }
                    .onEnded { _ in
                        if let s = scrubbing { engine.seek(s) }
                        scrubbing = nil
                        scheduleHide()
                    })
            }
            .frame(height: 24)
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                Text(Self.clock(shown)).font(Typo.mono(12)).foregroundStyle(Theme.text2)
                Spacer()
                Text(Self.clock(engine.duration)).font(Typo.mono(12)).foregroundStyle(Theme.text2)
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func toggleControls() {
        controls.toggle()
        if controls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, engine.phase == .showing else { return }
            controls = false
        }
    }

    static func clock(_ s: Double) -> String {
        let t = max(0, Int(s.rounded()))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
