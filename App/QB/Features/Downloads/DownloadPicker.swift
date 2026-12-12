import SwiftUI
import QBKit

/// The download sheet (QBB2-16, from his reference recording): "تنزيل" and the episode, then "تنزيل الترجمات" (a
/// language list → that language's files, numbered, any number picked, in any languages), then "اختر الجودة للتنزيل".
/// QBB2-48: two steps. Step 1 is the qualities only (تلقائي, 4K, 1080p, 720p, 480p; one with no file is greyed out):
/// تلقائي starts the best file at once; any other opens step 2, that quality's files only (size, sound, add-on,
/// الأفضل / DV / HDR), and a tap there starts that file. A back button returns to step 1. The long "كل الملفات" list
/// under the qualities is gone. Nothing is downloaded until he taps.
struct DownloadPicker: View {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let episodeName: String?
    /// The title's seasons (for SubSource's "episode N of the series" numbering); nil when not known.
    var details: MediaDetails? = nil
    let onDone: () -> Void
    @EnvironmentObject private var app: AppState
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @State private var rows: [SourceRow]?
    @State private var page: Page = .main
    /// Every subtitle file for this film or episode (SubSource first, then his subtitle add-ons); nil while asked.
    @State private var subs: [AddonSubtitle]?
    @State private var picks = DownloadSubtitles.Selection()
    /// QBB2-25: تنزيل الموسم كامل is looking up the season's episodes; and its shakes when nothing could start.
    @State private var seasonBusy = false
    @State private var seasonShakes = 0
    /// QBB2-25: the source search runs again (the retry pill).
    @State private var searchRound = 0

    private enum Page: Equatable { case main, quality(DownloadQuality), languages, files(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    switch page {
                    case .main: mainPage
                    case .quality(let q): qualityPage(q)
                    case .languages: languagesPage
                    case .files(let code): filesPage(code)
                    }
                }
                .padding(.horizontal, Theme.pad)
                .padding(.bottom, 24)
                .id(pageID)
                .transition(.opacity)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(Motion.fade, value: pageID)
        .task(id: searchRound) {
            rows = await DownloadManager.sources(item: item, season: season, episode: episode, addons: app.addons.enabled, tmdb: app.tmdb)
        }
        .task {
            subs = await DownloadManager.subtitleChoices(item: item, details: details, season: season, episode: episode,
                                                         addons: app.addons.enabled, tmdb: app.tmdb)
        }
        .screenID("download.picker")
    }

    private var pageID: String {
        switch page {
        case .main: "main"
        case .quality(let q): "quality.\(q.rawValue)"
        case .languages: "languages"
        case .files(let c): "files.\(c)"
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            if page != .main {
                CircleButton(icon: "chevron.backward", size: 32) {
                    Haptics.tick()
                    if case .files = page { page = .languages } else { page = .main }
                }
                .accessibilityLabel(L("رجوع"))
                .accessibilityIdentifier(isQualityPage ? "download.quality.back" : "download.subtitles.back")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                Text(episodeLine)
                    .readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            Spacer()
            CircleButton(icon: "xmark", size: 32) { onDone() }
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("download.pickerClose")
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var isQualityPage: Bool {
        if case .quality = page { return true }
        return false
    }

    private var title: String {
        switch page {
        case .main: L("تنزيل")
        case .quality(let q): L("تنزيل") + " · " + qualityName(q)
        case .languages, .files: L("تنزيل الترجمات")
        }
    }

    private func qualityName(_ q: DownloadQuality) -> String {
        q == .auto ? L("تلقائي (Auto)") : (q == .hd ? L("720p خفيف") : q.title)
    }

    /// "S1 E1 · <episode name>" (the film's title for a film).
    private var episodeLine: String {
        guard let s = season, let e = episode else { return item.title }
        let name = (episodeName?.isEmpty == false ? episodeName : nil) ?? item.title
        return "S\(s) E\(e) · \(name)"
    }

    // MARK: main page

    @ViewBuilder
    private var mainPage: some View {
        // QBB2-49: step 1 is the qualities only (his OK, 20:56): no subtitle row, no label, no whole-season row.
        // QBB2-25: the qualities as one group (each row keeps its own identifier).
        VStack(alignment: .leading, spacing: 6) {
            ForEach(DownloadQuality.allCases, id: \.self) { q in
                qualityRow(q).accessibilityIdentifier("download.quality.\(q.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads.quality")
        if let rows, rows.isEmpty { noSources }
    }

    /// No file in his add-ons (or they did not answer): one line and a retry.
    @ViewBuilder
    private var noSources: some View {
        Text(L("لا توجد مصادر لهذا العنوان في إضافاتك"))
            .readingFont(13, weight: .medium, relativeTo: .subheadline)
            .foregroundStyle(Theme.text2)
            .padding(.top, 12)
            .accessibilityIdentifier("download.none")
        // QBB2-25: a slow add-on or a dropped connection: ask again from here.
        Button {
            Haptics.tick()
            self.rows = nil
            searchRound += 1
        } label: {
            Label(L("إعادة المحاولة"), systemImage: "arrow.clockwise")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("download.retry")
    }

    private var subtitlesRow: some View {
        Button {
            Haptics.tick()
            page = .languages
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "captions.bubble.fill").font(.system(size: 16, weight: .semibold))
                VStack(alignment: .leading, spacing: 3) {
                    Text(picks.isEmpty ? L("تنزيل الترجمات") : L("تنزيل الترجمات · تم اختيار %@", "\(picks.count)"))
                        .font(.system(size: 15, weight: .bold))
                    Text(L("اختر ملف ترجمة واحداً أو أكثر بأي لغة"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if !picks.isEmpty { countBadge(picks.count) }
                if subs == nil { RingSpinner(size: 16) }
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("download.subtitles")
        .accessibilityValue("\(picks.count)")
    }

    private func countBadge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(.black)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, 2)
            .background(Color.white, in: Capsule())
            .monospacedDigit()
    }

    /// The files of one quality, best first (all of them for تلقائي).
    private func files(_ q: DownloadQuality) -> [SourceRow] {
        guard let rows else { return [] }
        guard let tier = q.tier else { return rows }
        return rows.filter { $0.tier == tier }
    }

    /// Step 1: one quality. تلقائي starts the best file at once; another opens its files (step 2). None of that
    /// quality: greyed out with a short line, and it does nothing.
    private func qualityRow(_ q: DownloadQuality) -> some View {
        let pick = rows.flatMap { q.pick($0, profile: prefs.data) }
        let count = files(q).count
        let missing = rows != nil && pick == nil
        // QBB2-25: no size from the add-on: a guess from the length ("≈", marked as a guess).
        let guess: String? = {
            let tier = pick?.tier ?? q.tier
            guard pick?.size == nil, let tier, let b = DownloadEstimate.bytes(tier, runtimeMinutes: runtime) else { return nil }
            return L("≈ %@ تقريبًا", ByteSize.text(b))
        }()
        let caption: String? = {
            if missing { return L("ما فيه ملف بهذه الجودة") }
            guard let r = pick else { return guess }
            let size = r.size.map { ByteSize.text($0) } ?? guess
            if q == .auto { return [r.qualityLabel, size].compactMap { $0 }.joined(separator: " · ") }
            return [size, L("المصادر: %@", "\(count)")].compactMap { $0 }.joined(separator: " · ")
        }()
        return Button {
            guard rows != nil, let r = pick else { return }
            if q == .auto {
                start(r)
            } else {
                Haptics.tick()
                page = .quality(q)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(qualityName(q)).font(.system(size: 15, weight: .bold))
                    if let caption {
                        Text(caption)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if rows == nil {
                    RingSpinner(size: 18)
                } else if missing {
                    Image(systemName: "nosign").font(.system(size: 16, weight: .semibold))
                } else if q == .auto {
                    Image(systemName: "arrow.down.circle").font(.system(size: 18, weight: .semibold))
                } else {
                    Image(systemName: "chevron.forward").font(.system(size: 13, weight: .bold))
                }
            }
            .foregroundStyle(missing ? Theme.text3 : .white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Color.white.opacity(missing ? 0.04 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .disabled(rows == nil || missing)
        .accessibilityValue(rows == nil ? "loading" : (missing ? "none" : "ready"))
    }

    // MARK: step 2: the files of one quality (QBB2-48)

    @ViewBuilder
    private func qualityPage(_ q: DownloadQuality) -> some View {
        let list = files(q)
        let best = rows.flatMap { q.pick($0, profile: prefs.data) }
        if list.isEmpty {
            Text(L("ما فيه ملف بهذه الجودة"))
                .readingFont(13, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(Theme.text2)
                .padding(.top, 12)
        } else {
            Text(L("اختر ملف للتنزيل"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.bottom, 4)
            ForEach(Array(list.enumerated()), id: \.element.id) { j, r in
                row(r, best: r.id == best?.id).accessibilityIdentifier("download.source.\(j)")
            }
        }
    }

    private func start(_ r: SourceRow) {
        Haptics.confirm()
        // QBB2-49: only the subtitles he picked come along (no automatic Arabic file any more).
        let chosen = picks.files(in: subs ?? [])
        DownloadManager.shared.start(item: item, season: season, episode: episode, episodeName: episodeName, row: r,
                                     subtitles: chosen)
        onDone()
    }

    /// Minutes of the film or episode, for the size guess.
    private var runtime: Int? { details?.runtime }

    // MARK: whole season (QBB2-25)

    /// تنزيل الموسم كامل: every aired episode of this season not on the phone yet starts (each finds its own link,
    /// like the page's season button). Nothing aired or no answer: the row shakes, nothing is written.
    private var seasonRow: some View {
        Button {
            guard !seasonBusy, let s = season else { return }
            Haptics.tick()
            seasonBusy = true
            Task { @MainActor in
                defer { seasonBusy = false }
                let eps = (await QBLog.attempt("downloads", "tmdb.episodes", { try await app.tmdb.episodes(item.tmdbID, s, maxAge: Services.Age.details) })) ?? []
                let aired = eps.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? false }
                guard !aired.isEmpty, !app.addons.enabled.isEmpty else {
                    Haptics.error()
                    seasonShakes += 1
                    return
                }
                Haptics.confirm()
                for ep in aired {
                    DownloadManager.shared.start(item: item, season: s, episode: ep.number, episodeName: ep.name,
                                                 addons: app.addons.enabled, tmdb: app.tmdb) { }
                }
                onDone()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.down.right.fill").font(.system(size: 16, weight: .semibold))
                Text(L("تنزيل الموسم كامل")).font(.system(size: 15, weight: .bold))
                Spacer(minLength: 6)
                if seasonBusy { RingSpinner(size: 16) } else { Image(systemName: "arrow.down.circle").font(.system(size: 18, weight: .semibold)) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .shake(seasonShakes)
        .padding(.top, 8)
        .accessibilityIdentifier("downloads.season")
        .accessibilityValue(seasonBusy ? "loading" : "ready")
    }

    private func audioText(_ r: SourceRow) -> String? {
        switch SourceAudio.of(r, original: item.originalLanguage) {
        case .original: return L("الصوت الأصلي")
        case .dub(let code): return L("مدبلج %@", PlayerController.languageName(code) ?? code.uppercased())
        case .multi: return L("عدة أصوات")
        case .unknown: return nil
        }
    }

    /// One file: quality, الأفضل / DV / HDR, then size, sound and add-on. A tap starts it.
    private func row(_ r: SourceRow, best: Bool) -> some View {
        let parts = [r.size.map { ByteSize.text($0) }, audioText(r), r.addonName].compactMap { $0 }
        return Button {
            start(r)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(r.qualityLabel ?? L("جودة غير معروفة")).font(.system(size: 15, weight: .bold))
                        if best {
                            Text(L("الأفضل"))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .background(Color.white, in: Capsule())
                        }
                        if let hdr = HDRTag.of(r.stream) {
                            Text(hdr)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.4), lineWidth: 1))
                        }
                    }
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "arrow.down.circle").font(.system(size: 18, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }

    // MARK: subtitles: languages, then files

    private var folders: [SubtitleFolder] { DownloadSubtitles.languages(subs ?? []) }

    @ViewBuilder
    private var languagesPage: some View {
        if subs == nil {
            HStack(spacing: 10) {
                RingSpinner(size: 20)
                Text(L("جارٍ البحث...")).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2)
            }
            .padding(.top, 12)
        } else if folders.isEmpty {
            Text(L("ما لقينا ترجمات لهذا العنوان"))
                .readingFont(13, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(Theme.text2)
                .padding(.top, 12)
                .accessibilityIdentifier("download.subtitles.none")
        } else {
            ForEach(folders) { f in
                languageRow(f).accessibilityIdentifier("download.subtitles.lang.\(f.code)")
            }
        }
    }

    private func arabicName(_ code: String) -> String {
        code == "und" ? L("لغة غير معروفة") : (PlayerController.languageName(code) ?? code.uppercased())
    }

    /// The language's own name for itself ("Türkçe", "English").
    private func nativeName(_ code: String) -> String? {
        guard code != "und" else { return nil }
        return Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code))
    }

    private func languageRow(_ f: SubtitleFolder) -> some View {
        let picked = picks.count(in: f, of: subs ?? [])
        return Button {
            Haptics.tick()
            page = .files(f.code)
        } label: {
            HStack(spacing: 10) {
                Text(LanguageFlag.emoji(for: f.code)).font(.system(size: 22))
                VStack(alignment: .leading, spacing: 2) {
                    Text(arabicName(f.code)).font(.system(size: 15, weight: .bold))
                    if let n = nativeName(f.code) {
                        Text(n).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3)
                    }
                }
                Spacer(minLength: 6)
                if picked > 0 { countBadge(picked) }
                Text("\(f.items.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text3).monospacedDigit()
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityValue("\(picked)")
    }

    @ViewBuilder
    private func filesPage(_ code: String) -> some View {
        let list = subs ?? []
        if let f = folders.first(where: { $0.code == code }) {
            Text(LanguageFlag.emoji(for: code) + " " + arabicName(code))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.bottom, 4)
            ForEach(Array(f.items.enumerated()), id: \.offset) { k, i in
                if i < list.count {
                    fileRow(list[i], number: k + 1).accessibilityIdentifier("download.subtitles.file.\(k + 1)")
                }
            }
        }
    }

    private func fileRow(_ s: AddonSubtitle, number: Int) -> some View {
        let on = picks.contains(s.url)
        return Button {
            Haptics.tick()
            picks.toggle(s.url)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(on ? Color.white : Theme.text3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(DownloadSubtitles.title(number: number, s))
                        .font(.system(size: 14, weight: .bold))
                        .environment(\.layoutDirection, .leftToRight)
                    if let release = s.release, !release.isEmpty {
                        Text(release)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.text3)
                            .lineLimit(2)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(Color.white.opacity(on ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(on ? "on" : "off")
    }
}
