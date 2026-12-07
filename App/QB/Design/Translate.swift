import SwiftUI
import NaturalLanguage
import Translation
import QBKit

/// QBB2-11 item 6: one text that can be shown translated into the app's language (Settings), with Apple's
/// on-device translation. The language of the text is found on the phone (NaturalLanguage); when it already is the
/// app's language there is no button. If the phone lacks that language pair, iOS shows its own download question.
/// When anything fails the original simply stays (no message, no toast).
@MainActor
final class TextTranslation: ObservableObject {
    let original: String
    /// The text's own language ("ko", "tr", "zh-Hans"…), nil when unknown.
    let sourceLanguage: String?
    /// The app's language when this was made ("ar" / "en").
    let target: String
    @Published private(set) var translated: String?
    @Published private(set) var showsTranslation = false
    @Published private(set) var working = false

    init(_ text: String, appLanguage: String = L10n.language.rawValue) {
        original = text
        target = appLanguage
        let r = NLLanguageRecognizer()
        r.processString(text)
        sourceLanguage = r.dominantLanguage?.rawValue
    }

    /// The button is shown (another language, and iOS can translate on this phone).
    var offered: Bool {
        guard #available(iOS 18.0, *) else { return false }
        return TranslationText.offer(detected: sourceLanguage, appLanguage: target, text: original)
    }

    /// What is on screen now.
    var shown: String { showsTranslation ? (translated ?? original) : original }
    /// Language of what is on screen (for right-to-left Arabic).
    var shownLanguage: String { showsTranslation && translated != nil ? target : (sourceLanguage.map(TranslationTextLanguage.primary) ?? target) }

    func toggle() {
        guard translated != nil else { return }
        withAnimation(.easeOut(duration: 0.18)) { showsTranslation.toggle() }
    }

    @available(iOS 18.0, *)
    func run(_ session: TranslationSession) async {
        guard translated == nil, !working else { return }
        working = true
        defer { working = false }
        let pieces = TranslationText.split(original)
        guard !pieces.isEmpty else { return }
        let requests = pieces.enumerated().map { TranslationSession.Request(sourceText: $0.element.text, clientIdentifier: "\($0.offset)") }
        do {
            let answers = try await session.translations(from: requests)
            var byID: [String: String] = [:]
            for a in answers { if let id = a.clientIdentifier { byID[id] = a.targetText } }
            let list = (0..<pieces.count).map { byID["\($0)"] ?? "" }
            guard let whole = TranslationText.join(pieces, list) else { return }
            translated = Format.digits(whole)
            withAnimation(.easeOut(duration: 0.18)) { showsTranslation = true }
        } catch {
            // The original stays as it is.
        }
    }
}

enum TranslationTextLanguage {
    static func primary(_ code: String) -> String {
        String(code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(code)).lowercased()
    }
}

/// The original and its translation in one place: both are laid out on top of each other so switching between them
/// fades without moving anything below.
struct TranslatedText: View {
    @ObservedObject var model: TextTranslation
    var font: Font = .system(size: 15)
    var lineSpacing: CGFloat = 4
    var color: Color = Theme.text
    var lineLimit: Int?

    var body: some View {
        ZStack(alignment: .topLeading) {
            line(model.original, language: model.sourceLanguage.map(TranslationTextLanguage.primary) ?? model.target)
                .opacity(model.showsTranslation && model.translated != nil ? 0 : 1)
            if let t = model.translated {
                line(t, language: model.target)
                    .opacity(model.showsTranslation ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ s: String, language: String) -> some View {
        Text(s)
            .font(font)
            .lineSpacing(lineSpacing)
            .foregroundStyle(color)
            .lineLimit(lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textDirection(language)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Small neat button: "ترجم" / "Translate", then "النص الأصلي" / "Show original". Black, white and grey only.
/// Hidden when the text is already in the app's language.
struct TranslateButton: View {
    @ObservedObject var model: TextTranslation
    var compact = false

    var body: some View {
        if model.offered {
            if #available(iOS 18.0, *) {
                TranslateButtonCore(model: model, compact: compact)
            }
        }
    }
}

@available(iOS 18.0, *)
private struct TranslateButtonCore: View {
    @ObservedObject var model: TextTranslation
    let compact: Bool
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        Button {
            if model.translated != nil {
                model.toggle()
            } else if config == nil {
                config = TranslationSession.Configuration(
                    source: model.sourceLanguage.map { Locale.Language(identifier: $0) },
                    target: Locale.Language(identifier: model.target))
            } else {
                config?.invalidate()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "character.bubble")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                Text(model.showsTranslation ? L("النص الأصلي") : L("ترجم"))
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, compact ? 9 : 12)
            .frame(height: compact ? 24 : 30)
            .background(Color(white: 0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: Theme.hair))
            .opacity(model.working ? 0.6 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityIdentifier("translate.button")
        .accessibilityValue(model.showsTranslation ? "translated" : "original")
        .translationTask(config) { session in
            await model.run(session)
        }
    }
}

/// A long text (story, biography) with the translate button under it, beside an optional accessory (المزيد).
/// Re-made when the text changes (give it `.id(text)`).
struct TranslatableParagraph<Accessory: View>: View {
    let text: String
    /// nil = the 15 pt reading font that grows with the phone's text size (QBB2-15).
    var font: Font? = nil
    var lineSpacing: CGFloat = 4
    var color: Color = Theme.text
    var lineLimit: Int?
    /// The accessory (المزيد) is there: the row under the text is always laid out.
    var hasAccessory = false
    @ViewBuilder var accessory: () -> Accessory
    @StateObject private var model: TextTranslation
    @ScaledMetric(relativeTo: .body) private var readingSize: CGFloat = 15

    init(text: String, font: Font? = nil, lineSpacing: CGFloat = 4, color: Color = Theme.text,
         lineLimit: Int? = nil, hasAccessory: Bool = false, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.text = text
        self.font = font
        self.lineSpacing = lineSpacing
        self.color = color
        self.lineLimit = lineLimit
        self.hasAccessory = hasAccessory
        self.accessory = accessory
        _model = StateObject(wrappedValue: TextTranslation(text))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TranslatedText(model: model, font: font ?? .system(size: readingSize), lineSpacing: lineSpacing, color: color,
                           lineLimit: lineLimit)
            if hasAccessory || model.offered {
                HStack(spacing: 10) {
                    accessory()
                    TranslateButton(model: model)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// An episode's name with a small translate button beside it, and its description (3 lines) under it. The card's
/// height never changes: the translation takes the same 3 lines.
struct EpisodeTexts: View {
    let title: String
    let overview: String
    let shown: Bool
    @StateObject private var model: TextTranslation

    init(title: String, overview: String, shown: Bool) {
        self.title = title
        self.overview = overview
        self.shown = shown
        _model = StateObject(wrappedValue: TextTranslation(overview))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Typo.rowTitle())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                TranslateButton(model: model, compact: true)
            }
            .frame(height: 24)
            if overview.isEmpty {
                Text(" ").font(.system(size: 13)).lineLimit(3)
            } else {
                TranslatedText(model: model, font: .system(size: 13), lineSpacing: 2, color: Theme.text2, lineLimit: 3)
                    .opacity(shown ? 1 : 0)
            }
        }
    }
}
