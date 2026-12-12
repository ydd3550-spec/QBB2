import SwiftUI
import UIKit
import QBKit

/// Full-screen photos: swipe between them, pinch or double-tap to zoom, drag down to close, save to Photos.
/// Each photo paints a small copy first, then the original (up to 3840px) decoded at 2× screen pixels for zoom.
struct GalleryViewer: View {
    let request: GalleryRequest
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var dragY: CGFloat = 0
    @State private var zoomed = false
    @State private var chrome = true
    /// QBB2-15: set while a flicked photo flies off (the backdrop fades out with it).
    @State private var leaving = false

    init(request: GalleryRequest) {
        self.request = request
        _index = State(initialValue: min(max(0, request.start), max(0, request.images.count - 1)))
    }

    var body: some View {
        let fade = leaving ? 0 : 1 - min(0.7, Double(abs(dragY)) / 500)
        ZStack {
            Color.black.opacity(fade).ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(request.images.enumerated()), id: \.offset) { i, img in
                    ZoomablePhoto(image: img, kind: request.kind, zoomed: $zoomed) { chrome.toggle() }
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .offset(y: dragY)
            .simultaneousGesture(dismissDrag, including: zoomed ? .subviews : .all)

            VStack {
                HStack(spacing: 12) {
                    CircleButton(icon: "xmark", size: Theme.headerIcon) { dismiss() }
                        .accessibilityIdentifier("gallery.close")
                        .accessibilityLabel(L("إغلاق"))
                    Spacer()
                    Text("\(index + 1) / \(request.images.count)")
                        .font(Typo.mono(13))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        // QBB2-19 (Liquid Glass UI Card): a control over a picture is glass on iOS 26; the dark see-through face before.
                        .glassSurface(Capsule(), style: .player) { Capsule().fill(Color.black.opacity(0.55)) }
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityIdentifier("gallery.counter")
                    Spacer()
                    if request.images.indices.contains(index) {
                        SavePhotoButton(url: TMDBImage.originalURL(request.images[index].path, request.kind))
                            .id(index)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                Spacer()
            }
            .opacity(chrome && dragY == 0 ? 1 : 0)
            .allowsHitTesting(chrome)
            .animation(Motion.fade, value: chrome)
        }
        .statusBarHidden(true)
        .screenID("gallery.viewer")
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                guard !zoomed, abs(v.translation.height) > abs(v.translation.width) else { return }
                dragY = v.translation.height
            }
            .onEnded { v in
                guard !zoomed, !leaving else { return }
                let speed = Double(v.velocity.height)
                if abs(dragY) > 120 || abs(v.predictedEndTranslation.height) > 420 {
                    Haptics.press()
                    flyAway(speed: speed, predicted: Double(v.predictedEndTranslation.height))
                } else if dragY != 0 {
                    // QBB2-15: back to the middle from the finger's speed (still moving away = negative).
                    let rel = FlingMotion.relativeVelocity(-speed * (dragY > 0 ? 1 : -1), distance: Double(dragY))
                    withAnimation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(Self.settle, initialVelocity: rel)) { dragY = 0 }
                }
            }
    }

    private static let settle = Spring(duration: 0.3, bounce: 0)

    /// QBB2-15: the photo keeps going the way (and at the speed) it was flicked, off the screen, and only then does
    /// the viewer close (it used to start the system's slide from the drag position, the jump on dismiss).
    private func flyAway(speed: Double, predicted: Double) {
        if Motion.reduceMotion || dragY == 0 { dismiss(); return }
        leaving = true
        let target = FlingMotion.exitTarget(current: Double(dragY), predicted: predicted, offscreen: 1200)
        let toward = speed * (target >= 0 ? 1 : -1)
        let rel = FlingMotion.relativeVelocity(max(0, toward), distance: target - Double(dragY))
        withAnimation(.interpolatingSpring(Self.settle, initialVelocity: rel), completionCriteria: .logicallyComplete) {
            dragY = CGFloat(target)
        } completion: {
            dismiss()
        }
    }
}

/// One photo with pinch, pan and double-tap zoom.
private struct ZoomablePhoto: View {
    let image: GalleryImage
    let kind: TMDBImage.Kind
    @Binding var zoomed: Bool
    let tap: () -> Void
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { g in
            let aspect = CGFloat(image.aspect)
            let fitW = min(g.size.width, g.size.height * aspect)
            let fitH = fitW / aspect
            RemoteImage(path: image.path, kind: kind, width: fitW, height: fitH, mode: .fit, aspect: aspect, quality: .original(decodeScale: 2))
                .frame(width: fitW, height: fitH)
                .scaleEffect(scale)
                .offset(offset)
                .position(x: g.size.width / 2, y: g.size.height / 2)
                .gesture(MagnifyGesture()
                    .onChanged { v in scale = min(4, max(1, base * v.magnification)) }
                    .onEnded { _ in
                        base = scale
                        if scale <= 1.02 { reset() } else { zoomed = true }
                    })
                .simultaneousGesture(DragGesture()
                    .onChanged { v in
                        guard scale > 1 else { return }
                        offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                    }
                    .onEnded { _ in lastOffset = offset }, including: scale > 1 ? .all : .subviews)
                .onTapGesture(count: 2) {
                    Haptics.press()
                    if scale > 1 { reset() } else {
                        withAnimation(Motion.control) { scale = 2.5; base = 2.5 }
                        zoomed = true
                    }
                }
                .onTapGesture { tap() }
        }
        .ignoresSafeArea()
    }

    private func reset() {
        withAnimation(Motion.control) {
            scale = 1; base = 1; offset = .zero; lastOffset = .zero
        }
        zoomed = false
    }
}

/// Save button: the arrow becomes a drawn check when saved, or shakes when it fails. No text appears.
private struct SavePhotoButton: View {
    let url: URL?
    @State private var state = 0          // 0 idle, 1 saving, 2 saved
    @State private var shakes = 0

    var body: some View {
        Button {
            guard state == 0, let url else { return }
            state = 1
            Task {
                let ok = await PhotoSaver.save(url)
                if ok {
                    Haptics.success()
                    withAnimation(Motion.pop) { state = 2 }
                } else {
                    Haptics.error()
                    state = 0
                    shakes += 1
                }
            }
        } label: {
            ZStack {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .opacity(state == 0 ? 1 : 0)
                    .offset(y: state == 1 ? 6 : 0)
                CheckShape()
                    .trim(from: 0, to: state == 2 ? 1 : 0)
                    .stroke(Theme.onAccent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 16, height: 16)
                if state == 1 {
                    Circle()
                        .trim(from: 0, to: 0.7)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 18, height: 18)
                }
            }
            .frame(width: 36, height: 36)
            .background(state == 2 ? Theme.accent : Color.black.opacity(0.55), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: state == 2 ? 0 : 1))
            .frame(width: 44, height: 44)
            .animation(Motion.control, value: state)
        }
        .buttonStyle(FlatPressStyle())
        .shake(shakes)
        .accessibilityLabel(L("حفظ الصورة"))
        .accessibilityValue(state == 2 ? "saved" : "idle")
        .accessibilityIdentifier("gallery.save")
    }
}

enum PhotoSaver {
    /// Downloads the full-resolution file and writes it to Photos (asks for add-only permission the first time).
    static func save(_ url: URL) async -> Bool {
        // Audit 6: through `HTTP` (a status of 300 or more fails); a failure is logged.
        let data: Data
        do {
            data = try await HTTP.data(HTTP.get(url, timeout: 60), accept: 0...299).data
        } catch {
            QBLog.failure("gallery", "save \(url.lastPathComponent)", error)
            return false
        }
        guard let image = UIImage(data: data) else { return false }
        return await withCheckedContinuation { cont in
            let target = SaveTarget(cont)
            UIImageWriteToSavedPhotosAlbum(image, target, #selector(SaveTarget.done(_:error:context:)), nil)
            SaveTarget.keep.append(target)
        }
    }
}

private final class SaveTarget: NSObject {
    nonisolated(unsafe) static var keep: [SaveTarget] = []
    private var cont: CheckedContinuation<Bool, Never>?

    init(_ cont: CheckedContinuation<Bool, Never>) { self.cont = cont }

    @objc func done(_ image: UIImage, error: Error?, context: UnsafeMutableRawPointer?) {
        cont?.resume(returning: error == nil)
        cont = nil
        SaveTarget.keep.removeAll { $0 === self }
    }
}
