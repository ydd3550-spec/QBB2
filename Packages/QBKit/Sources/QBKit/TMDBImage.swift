import Foundation

/// Builds TMDB image URLs at the smallest size that still covers the display pixels,
/// so images are crisp but never heavier than needed.
public enum TMDBImage {
    public enum Kind: Sendable {
        case poster, backdrop, profile, logo, still

        var widths: [Int] {
            switch self {
            case .poster: [92, 154, 185, 342, 500, 780]
            case .backdrop: [300, 780, 1280]
            case .profile: [45, 185]
            case .logo: [92, 154, 185, 300, 500]
            case .still: [92, 185, 300]
            }
        }
    }

    public static let base = "https://image.tmdb.org/t/p/"

    /// The size segment ("w342" or "original") for a needed pixel width.
    public static func size(for kind: Kind, pixelWidth: Int) -> String {
        if let w = kind.widths.first(where: { $0 >= pixelWidth }) { return "w\(w)" }
        // Bigger than the largest fixed size (full-screen hero art): the original file, never an upscale.
        return kind == .profile ? "h632" : "original"
    }

    public static func url(_ path: String?, _ kind: Kind, pixelWidth: Int) -> URL? {
        guard let p = rasterPath(path) else { return nil }
        return URL(string: base + size(for: kind, pixelWidth: pixelWidth) + p)
    }

    /// QBB2-18: the path with a leading slash, and an SVG logo asked for as PNG (TMDB renders any ".svg" file as a
    /// ".png" on request). ImageIO cannot decode SVG, so a title whose only logo was an SVG showed no logo at all.
    public static func rasterPath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        var p = path.hasPrefix("/") ? path : "/" + path
        if p.lowercased().hasSuffix(".svg") { p = String(p.dropLast(4)) + ".png" }
        return p
    }
}
