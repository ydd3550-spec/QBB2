import SwiftUI

// Redesign stage 2: the score badges (IMDb, TMDB, the title's own score) as one family of glass pills, each with its
// source's brand mark drawn in SwiftUI (no image to download): IMDb's yellow tag with black heavy letters, TMDB's
// teal-to-green wordmark on its dark navy tag. The score is bold white beside the mark. All pills are 30 pt tall
// and centred on one line. Latin marks and digits read left to right in both languages.

enum RatingSource {
    case imdb, tmdb
}

/// IMDb's mark: a yellow (#F5C518) rounded tag with black heavy "IMDb".
struct IMDbMark: View {
    var height: CGFloat = 18

    var body: some View {
        Text(verbatim: "IMDb")
            .font(.system(size: (height * 0.62).rounded(), weight: .black))
            .tracking(-0.2)
            .foregroundStyle(Color.black)
            .padding(.horizontal, (height * 0.28).rounded())
            .frame(height: height)
            .background(RatingBrand.imdbYellow, in: RoundedRectangle(cornerRadius: height * 0.2, style: .continuous))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// TMDB's mark: the teal-to-green (#90CEA1 → #01B4E4) "TMDB" wordmark on a small dark navy (#0D253F) rounded tag.
struct TMDBMark: View {
    var height: CGFloat = 18

    var body: some View {
        Text(verbatim: "TMDB")
            .font(.system(size: (height * 0.6).rounded(), weight: .heavy))
            .tracking(0.3)
            .foregroundStyle(LinearGradient(colors: [RatingBrand.tmdbGreen, RatingBrand.tmdbBlue],
                                            startPoint: .leading, endPoint: .trailing))
            .padding(.horizontal, (height * 0.3).rounded())
            .frame(height: height)
            .background(RatingBrand.tmdbNavy, in: RoundedRectangle(cornerRadius: height * 0.24, style: .continuous))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

enum RatingBrand {
    static let imdbYellow = Color(red: 0xF5 / 255, green: 0xC5 / 255, blue: 0x18 / 255)
    static let tmdbNavy = Color(red: 0x0D / 255, green: 0x25 / 255, blue: 0x3F / 255)
    static let tmdbGreen = Color(red: 0x90 / 255, green: 0xCE / 255, blue: 0xA1 / 255)
    static let tmdbBlue = Color(red: 0x01 / 255, green: 0xB4 / 255, blue: 0xE4 / 255)
    /// Every rating pill's height (the score ring pill too), so a row of them lines up.
    static let pillHeight: CGFloat = 30
}

/// A score with its source's mark ("[IMDb] 8.4", "[TMDB] 82%") on a glass capsule.
struct RatingBadgePill: View {
    let source: RatingSource
    let value: String

    var body: some View {
        HStack(spacing: 7) {
            switch source {
            case .imdb: IMDbMark()
            case .tmdb: TMDBMark()
            }
            Text(verbatim: value)
                .font(AppFont.font(15, .bold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: RatingBrand.pillHeight)
        .themedGlass(.chrome, in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: (source == .imdb ? "IMDb " : "TMDB ") + value))
    }
}

/// The title's own score as a pill of the same family: a small accent arc (the score out of 10) and the number.
/// Replaces the big ring where it stood beside the badges; keeps the ring's `rating` id.
struct ScoreRingPill: View {
    let rating: Double

    var body: some View {
        let d: CGFloat = 18
        HStack(spacing: 7) {
            ZStack {
                Circle().stroke(Theme.Site.ringTrack, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, rating / 10)))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: d, height: d)
            .padding(1.5)
            Text(verbatim: String(format: "%.1f", rating))
                .font(AppFont.font(15, .bold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: RatingBrand.pillHeight)
        .themedGlass(.chrome, in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("التقييم %@", String(format: "%.1f", rating)))
        .accessibilityIdentifier("rating")
    }
}
