import SwiftUI
import QBKit

/// TMDB image at the exact display size. Shows the cached picture at once, otherwise a quiet placeholder
/// that keeps the same size (no layout jump), then fades the image in.
struct RemoteImage: View {
    let url: URL?
    let pixel: Int
    var mode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var loadedURL: URL?

    init(path: String?, kind: TMDBImage.Kind, width: CGFloat, height: CGFloat? = nil, mode: ContentMode = .fill, aspect: CGFloat? = nil) {
        // Natural aspect (width / height) of each TMDB image kind.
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
        let u = TMDBImage.url(path, kind, pixelWidth: Screen.pixels(imgW))
        let px = Screen.pixels(max(imgW, imgH))
        self.url = u
        self.pixel = px
        self.mode = mode
        let hit = u.flatMap { ImagePipeline.shared.cached($0, pixel: px) }
        _image = State(initialValue: hit)
        _loadedURL = State(initialValue: hit == nil ? nil : u)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: mode)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            guard let url else { image = nil; return }
            if loadedURL == url, image != nil { return }
            if let hit = ImagePipeline.shared.cached(url, pixel: pixel) {
                image = hit; loadedURL = url; return
            }
            let img = await ImagePipeline.shared.image(url, pixel: pixel)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { image = img; loadedURL = url }
        }
    }
}
