import UIKit
import ImageIO

/// Loads images visible-first and keeps them crisp:
/// - decoded and downsampled off the main thread to the exact display pixels (no stretching, no pixelation)
/// - memory cache of decoded images, disk cache through URLCache
/// - the same image requested twice shares one download
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 400 * 1024 * 1024,
                                   directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                                       .appendingPathComponent("images", isDirectory: true))
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        // QBB2-25: decoded pictures are let go when the phone is short of memory (they come back from the disk cache).
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                               queue: nil) { [memory] _ in memory.removeAllObjects() }
    }

    private func key(_ url: URL, _ pixel: Int) -> String { "\(url.absoluteString)#\(pixel)" }

    /// Already decoded image, for instant display with no flash.
    func cached(_ url: URL, pixel: Int) -> UIImage? {
        memory.object(forKey: key(url, pixel) as NSString)
    }

    func image(_ url: URL, pixel: Int, priority: TaskPriority = .userInitiated) async -> UIImage? {
        let k = key(url, pixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        let task = shared(k) {
            Task.detached(priority: priority) { [session, memory] in
                guard let result = try? await session.data(from: url) else { return nil }
                if let http = result.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
                // QBB2-19: a cut-off download (fewer bytes than announced, or an image ImageIO calls incomplete) is
                // never shown half-drawn; its cached copy is dropped so the retry fetches it again.
                let expected = result.1.expectedContentLength
                guard expected <= 0 || Int64(result.0.count) >= expected,
                      let img = ImagePipeline.downsample(result.0, maxPixel: pixel) else {
                    session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
                    return nil
                }
                let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
                memory.setObject(img, forKey: k as NSString, cost: cost)
                return img
            }
        }
        let result = await task.value
        done(k)
        return result
    }

    /// Low-priority warm-up of images that are about to scroll into view.
    func prefetch(_ urls: [URL], pixel: Int) {
        let list = urls.filter { cached($0, pixel: pixel) == nil }
        guard !list.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in list.prefix(8) { _ = await self.image(url, pixel: pixel, priority: .utility) }
        }
    }

    private func shared(_ k: String, make: () -> Task<UIImage?, Never>) -> Task<UIImage?, Never> {
        lock.lock(); defer { lock.unlock() }
        if let t = inflight[k] { return t }
        let t = make()
        inflight[k] = t
        return t
    }

    private func done(_ k: String) {
        lock.lock(); defer { lock.unlock() }
        inflight[k] = nil
    }

    /// ImageIO thumbnail: decodes straight to the target size (fast, low memory, sharp).
    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts),
              CGImageSourceGetStatus(src) == .statusComplete,
              CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete else { return nil }
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel)
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts) else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }
}

@MainActor
enum Screen {
    /// Display scale (3 on most iPhones).
    /// QBB2-18: never below the phone's real screen scale. `UITraitCollection.current` is only meaningful while UIKit
    /// lays out or draws; read from a SwiftUI init or a task it can be an unspecified or 1x collection, which planned
    /// a 1x picture for a 3x screen (soft posters and logos).
    static var scale: CGFloat {
        let s = UITraitCollection.current.displayScale
        return max(s > 0 ? s : 0, deviceScale)
    }
    static let deviceScale: CGFloat = {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let s = scene?.screen.scale ?? UIScreen.main.scale
        return s > 0 ? s : 3
    }()
    static func pixels(_ points: CGFloat) -> Int { Int((points * scale).rounded()) }
}
