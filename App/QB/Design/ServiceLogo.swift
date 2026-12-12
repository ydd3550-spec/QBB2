import SwiftUI
import UIKit
import QBKit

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
    /// An app's icon from the App Store (looked up once by its id, then kept).
    var appStoreID: String? = nil
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    /// QBB2-19: the app-icon squircle (22.37% of the side).
    private var radius: CGFloat { Squircle.radius(size) }

    var body: some View {
        ZStack {
            if let image {
                let w = image.size.width, h = image.size.height
                // QBB2-18: never blown up. A small bitmap (a 32 px favicon) is drawn at most at its own pixel size,
                // centred in the tile, instead of being stretched into a blurry square.
                // QBB2-19: always fitted whole (a square icon fills the tile, cropped only by the squircle corners
                // it was drawn for); anything else sits inset with air around it.
                let sharpEnough = w >= size * scale * 0.85
                let square = sharpEnough && h > 0 && abs(w / h - 1) < 0.06
                Theme.cardHigh
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: square ? nil : min(size * 0.76, w / scale), maxHeight: square ? nil : min(size * 0.76, h / scale))
                    // QBB2-20: a smaller logo inside the tile gets soft corners of its own too (never a hard edge).
                    .clipShape(RoundedRectangle(cornerRadius: square ? 0 : (size * CGFloat(0.12)).rounded(), style: .continuous))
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
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: Theme.hair))
        .task(id: (url?.absoluteString ?? "") + (appStoreID ?? "")) { await load() }
        .accessibilityHidden(true)
    }

    private func load() async {
        var link = url
        if link == nil, let id = appStoreID { link = await AppIconLookup.url(id) }
        guard let url = link, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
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

extension ServiceLogo {
    /// A site's own icon (a debrid service), from the favicon service at 256 px, cached like any logo.
    static func siteIcon(_ host: String?) -> URL? {
        guard let host, !host.isEmpty else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=256")
    }

    /// An add-on's manifest logo by the add-on's id (source rows, the loading pill).
    @MainActor
    static func addonLogo(_ addonID: String) -> URL? {
        guard let s = AddonsStore.current?.items.first(where: { $0.manifest.id == addonID })?.manifest.logo else { return nil }
        return URL(string: s)
    }
}

/// QBB2-16: an App Store app's icon link, asked once from Apple's lookup and kept on the phone.
enum AppIconLookup {
    static func url(_ id: String) async -> URL? {
        let key = "appicon.\(id)"
        if let s = UserDefaults.standard.string(forKey: key) { return URL(string: s) }
        guard let api = URL(string: "https://itunes.apple.com/lookup?id=\(id)") else { return nil }
        // Audit 6: typed lookup answer through `HTTP`; a failure is logged.
        let art: String
        do {
            guard let a = try await HTTP.decode(AppStoreLookup.self, HTTP.get(api, timeout: 60)).artwork else { return nil }
            art = a
        } catch {
            QBLog.failure("appicon", "lookup \(id)", error)
            return nil
        }
        UserDefaults.standard.set(art, forKey: key)
        return URL(string: art)
    }
}
