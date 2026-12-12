import SwiftUI
import QBKit

/// التنزيلات: films and episodes saved on the phone (newest first). A saved one plays with one tap, offline. Each
/// row has one round button on its end that never moves: delete when saved, pause while saving, continue when
/// paused, try again (from the same point) when it stopped after its automatic tries. A thin bar shows how much
/// of the phone the downloads take.
struct DownloadsView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var downloads = DownloadManager.shared
    /// QBB2-24: downloads are the phone's files, shared by every profile; a Kids profile sees only the ones for
    /// children (ProfileGate).
    private var shown: [DownloadList.Record] {
        let all = downloads.list.items
        return ProfileManager.shared.isKids ? all.filter { ProfileGate.allows($0.item) } : all
    }
    @State private var shakes: [String: Int] = [:]

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(text: L("التنزيلات"))
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 4)
                // QBB2-25: offline / held line. QBB2-49: no switches card; the page is the list.
                DownloadsBanner()
                // QBB2-24: only this profile's downloads (kids see their own).
                if shown.isEmpty {
                    // QBB2-19 (TryBox): one raised card - a ringed download icon, the title and one line.
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text2)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                            .background(Circle().fill(Color.white.opacity(0.04)))
                            .padding(.bottom, 4)
                        // Mix: empty-state titles are title2 (22/700).
                        Text(L("لا توجد تنزيلات بعد")).font(Typo.title2()).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.center)
                        Text(L("نزّل من صفحة أي فيلم أو حلقة."))
                            .readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text3)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .padding(.horizontal, 20)
                    // Mix: the near-black grouped surface, radius 22, hairline.
                    .oledSurface(Theme.Radius.l)
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 20)
                    .riseIn(0)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("downloads.empty")
                } else {
                    storage
                    FreeSpaceButton()
                    // QBB2-25: rows are built as they come on screen (long lists of episodes).
                    // Mix (downloads.png): a calm flat list - no tiles, rows 12 pt apart.
                    LazyVStack(spacing: Theme.Space.s1h) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                            DownloadRow(record: r, index: i, shakes: shakes[r.id] ?? 0,
                                        onPlay: { play(r) }, onAction: { act(r) },
                                        onCancel: { withAnimation(Motion.open) { downloads.cancel(r.id) } })
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    .animation(Motion.open, value: shown.map(\.id))
                }
                PageEndSpacer()
            }
        }
        .scrollIndicators(.hidden)
        .scrollsToTopOnReselect(.downloads)
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .screenID("downloads")
    }

    // MARK: storage

    private var storage: some View {
        let used = downloads.usedBytes
        let free = downloads.freeBytes ?? 0
        let fraction = FreeSpace.fraction(used: used, free: free)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("مستخدمة %@", ByteSize.text(used)))
                Spacer()
                if free > 0 { Text(L("متاحة %@", ByteSize.text(free))) }
            }
            .readingFont(13, weight: .medium, relativeTo: .subheadline)
            .foregroundStyle(Theme.text2)
            .monospacedDigit()
            // Mix: the app's share of the space is the red accent on a white 14 % track.
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * min(1, fraction)))
                }
            }
            .frame(height: 6)
            .environment(\.layoutDirection, .leftToRight)
        }
        // Mix: the storage line sits in one near-black card (radius 22, hairline).
        .padding(Theme.Space.s2h)
        .oledSurface(Theme.Radius.l)
        .padding(.horizontal, Theme.pad)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("downloads.storage")
    }

    // MARK: actions

    private func play(_ r: DownloadList.Record) {
        guard r.state == .done else { return }
        app.playback = downloads.playbackRequest(item: r.item, details: nil, season: r.season, episode: r.episode,
                                                 episodeName: r.episodeName)
    }

    /// Done: delete. Downloading: pause. Paused or cut off: go on from the same point (item 10).
    private func act(_ r: DownloadList.Record) {
        switch r.state {
        case .done:
            withAnimation(Motion.open) { downloads.remove(r.id) }
        case .finding, .downloading:
            downloads.pause(r.id)
        case .paused, .stopped:
            downloads.retry(r, addons: app.addons.enabled, tmdb: app.tmdb) {
                Haptics.error()
                shakes[r.id, default: 0] += 1
            }
        }
    }
}

/// One download: poster, title, the episode or year, then its size or progress. Tap plays when saved.
struct DownloadRow: View {
    let record: DownloadList.Record
    let index: Int
    let shakes: Int
    let onPlay: () -> Void
    let onAction: () -> Void
    var onCancel: () -> Void = {}

    private var detail: String {
        if let s = record.season, let e = record.episode {
            let ep = L("م%@ ح%@", "\(s)", "\(e)")
            if let name = record.episodeName, !name.isEmpty { return ep + " · " + name }
            return ep
        }
        return record.item.year ?? ""
    }

    /// "540 MB / 1.2 GB · 45%" while it downloads; the bytes alone when the host does not say the size.
    private var status: String {
        let pct = Int((record.fraction * 100).rounded(.down))
        let got = record.total > 0 ? ByteSize.text(record.written) + " / " + ByteSize.text(record.total) + " · \(pct)%" : nil
        switch record.state {
        case .done: return ByteSize.text(record.written)
        case .finding: return L("جارٍ التجهيز...")
        case .downloading:
            if let got { return got }
            return record.written > 0 ? ByteSize.text(record.written) : L("جارٍ التنزيل...")
        case .stopped:
            // Cut off and tried again by itself without luck: the round button tries again from the same point.
            // QBB2-46: with the reason, in a few words.
            return (problemText ?? L("متوقف")) + (record.total > 0 ? " · \(pct)%" : "")
        case .paused:
            return L("موقوف مؤقتًا") + (record.total > 0 ? " · \(pct)%" : "")
        }
    }

    /// QBB2-46: why it stopped.
    private var problemText: String? {
        switch record.problem {
        case .linkExpired: return L("انتهى الرابط")
        case .cantContinue: return L("ما يكمل من مكانه")
        case .noSpace: return L("المساحة ما تكفي")
        case .notVideo: return L("الملف مو فيديو")
        case .failed: return L("فشل التنزيل")
        case .none: return nil
        }
    }

    private var actionLabel: String {
        switch record.state {
        case .done: return L("حذف")
        case .finding, .downloading: return L("إيقاف مؤقت")
        case .paused: return L("متابعة التنزيل")
        case .stopped:
            switch record.problem {
            case .cantContinue: return L("ابدأ من جديد")
            case .linkExpired: return L("جيب رابط جديد")
            default: return L("إعادة المحاولة")
            }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    // QBB2-19 (TryBox-style list): a 16:9 picture with the title's logo and a play ring when saved.
                    ZStack {
                        RemoteImage(path: record.item.backdropPath ?? record.item.posterPath,
                                    kind: record.item.backdropPath == nil ? .poster : .backdrop, width: CGFloat(128), height: CGFloat(72))
                            .frame(width: 128, height: 72)
                            .background(Theme.placeholder)
                        if record.item.backdropPath != nil {
                            TitleLogo(item: record.item, width: CGFloat(76), height: CGFloat(26)).padding(5)
                        }
                        if record.state == .done {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 1)
                                .frame(width: 30, height: 30)
                                // QBB2-19 (Liquid Glass UI Card): a control over a picture is glass on iOS 26; the dark see-through face before.
                                .glassSurface(Circle(), style: .player) { Circle().fill(Color.black.opacity(0.35)) }
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                        }
                    }
                    .frame(width: 128, height: 72)
                    // Mix: content radius s (10) with the hairline edge.
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.item.title).readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text).lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2).lineLimit(1)
                        }
                        Text(status)
                            .font(Typo.secondary())
                            .foregroundStyle(Theme.text3)
                            .monospacedDigit()
                            .lineLimit(1)
                            .contentTransition(.numericText())
                        // Same height in every state so the row never grows or shrinks.
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                Capsule().fill(Theme.accent).frame(width: max(3, g.size.width * record.fraction))
                                    .animation(.linear(duration: 0.5), value: record.fraction)
                            }
                        }
                        .frame(height: 3)
                        .opacity(record.state == .downloading || record.state == .paused || (record.state == .stopped && record.written > 0) ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("downloads.row.\(index)")
            .accessibilityValue(record.state.rawValue)
            Button {
                Haptics.press()
                onAction()
            } label: {
                Group {
                    if record.state == .done {
                        Image(systemName: "trash").font(.system(size: 14, weight: .bold))
                    } else {
                        DownloadRing(state: record.state, fraction: record.fraction, size: 22)
                    }
                }
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .liquidGlass(Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(JellyPressStyle(haptic: false, glass: true))
            .shake(shakes)
            .accessibilityLabel(actionLabel)
            .accessibilityIdentifier("downloads.action.\(index)")
            .accessibilityValue(record.state.rawValue)
            if record.state != .done {
                // Cancel: the download and its part of the file go away.
                Button {
                    Haptics.press()
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text2)
                        .frame(width: 32, height: 32)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .accessibilityLabel(L("إلغاء التنزيل"))
                .accessibilityIdentifier("downloads.cancel.\(index)")
            }
        }
        // Mix: a flat row on the page (no tile behind it).
        .padding(.vertical, Theme.Space.half)
    }
}
