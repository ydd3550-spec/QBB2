import SwiftUI
import QBKit

// QBB2-31: the content-advisory card at the start of a film. Asked of IMDb beside the film (never before it),
// cached on the phone for 30 days per title, shown once when the film first plays. Not a feedback toast: the user
// asked for it, and Settings › التشغيل › «التصنيف العمري عند البداية» turns it off.

/// IMDb Parents Guide for one title: from the disk cache, else IMDb's GraphQL (3 s), else the parental-guide page
/// (3 s). Nil on any failure (the card then shows the age rating alone, or nothing).
enum ParentsGuideProvider {
    static let timeout: TimeInterval = 3

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieAcceptPolicy = .never
        return URLSession(configuration: c)
    }()

    private static var cache: ParentsGuideCache {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return ParentsGuideCache(directory: base.appendingPathComponent("ParentsGuide", isDirectory: true))
    }

    static func rows(imdb: String) async -> [AdvisoryRow]? {
        guard ParentsGuideRequest.validID(imdb) != nil else { return nil }
        let store = cache
        if let saved = store.load(imdb) { return saved }
        if let req = ParentsGuideRequest.graphQL(imdb: imdb, timeout: timeout),
           let result = try? await session.data(for: req),
           let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
           let rows = ParentsGuideParse.graphQL(result.0) {
            store.save(rows, for: imdb)
            return rows
        }
        guard !Task.isCancelled else { return nil }
        if let req = ParentsGuideRequest.page(imdb: imdb, timeout: timeout),
           let result = try? await session.data(for: req),
           let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
           let rows = ParentsGuideParse.html(String(decoding: result.0, as: UTF8.self)) {
            store.save(rows, for: imdb)
            return rows
        }
        return nil
    }
}

extension AdvisoryCategory {
    var title: String {
        switch self {
        case .violence: return L("عنف")
        case .profanity: return L("ألفاظ بذيئة")
        case .frightening: return L("رعب")
        case .nudity: return L("عري")
        case .alcohol: return L("كحول/مخدرات")
        }
    }
}

extension AdvisorySeverity {
    var title: String {
        switch self {
        case .none: return ""
        case .mild: return L("خفيف")
        case .moderate: return L("متوسط")
        case .severe: return L("شديد")
        }
    }
}

/// The card: a glass card (iOS 26 Liquid Glass, the player's frosted glass before) with the rating pill on top,
/// then the rows beside a white accent bar on the leading edge (right in Arabic), as in the reference.
struct ContentAdvisoryCard: View {
    let advisory: ContentAdvisory
    let onDismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: onDismiss) {
            VStack(alignment: .leading, spacing: 8) {
                if let rating = advisory.rating {
                    Text(verbatim: rating)
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(Color.white)
                        .environment(\.layoutDirection, .leftToRight)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1.2))
                }
                if !advisory.rows.isEmpty {
                    HStack(alignment: .center, spacing: 10) {
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 3)
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(advisory.rows, id: \.category) { row in
                                HStack(spacing: 0) {
                                    Text(row.category.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color.white)
                                    Text(verbatim: " · ")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.text3)
                                    Text(row.severity.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.text2)
                                }
                                .lineLimit(1)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .fixedSize()
            .glassSurface(shape, style: .player) { PlayerChrome.glass(shape) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityHint(Text(L("اضغط للإخفاء")))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("player.advisoryCard")
    }

    /// VoiceOver reads the rating and every row.
    private var spoken: String {
        var parts: [String] = []
        if let r = advisory.rating { parts.append(L("التصنيف العمري %@", r)) }
        for row in advisory.rows { parts.append("\(row.category.title): \(row.severity.title)") }
        return parts.joined(separator: "، ")
    }
}
