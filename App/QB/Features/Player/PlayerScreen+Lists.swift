import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: sound and subtitle lists: grown out of their button (now at the bottom: they open upward)

    enum ListKind { case audio, subtitles, settings }

    /// The small list (الإعدادات) grown out of its capsule item. Redesign: 272 (was 212) for the taller rows.
    static let listWidth: CGFloat = 272

    /// The glassEffectID a list once shared with the chip that opened it (kept for reference; the morph is gone).
    static func chipID(_ kind: ListKind) -> String {
        switch kind {
        case .audio: return "player.audio"
        case .subtitles: return "player.subtitles"
        case .settings: return "player.settings"
        }
    }

    /// الإعدادات: a compact glass list standing ABOVE its capsule item, growing from it toward the screen's edge on
    /// that side (never toward the middle of the film). The item's frame is only read here, never fed back.
    func trackList(kind: ListKind, anchor: CGRect, screen: CGSize) -> some View {
        let width: CGFloat = Self.listWidth
        let towardLeft = anchor.midX < screen.width / 2
        let x0 = towardLeft ? anchor.maxX - width : anchor.minX
        let left = min(max(16, x0), max(16, screen.width - width - 16))
        let content: CGFloat = Self.settingsHeight
        // The list always fits above the control bar and scrolls inside when it is longer; never taller than 80 %
        // of the screen, so the film stays in view around it.
        let chrome: CGFloat = Self.listPad * 2 + Self.listHeader + 8
        let fromBottom = anchor.midY > screen.height / 2
        let room: CGFloat = fromBottom ? anchor.minY - 8 - 8 : screen.height - anchor.maxY - 8 - 8
        let cap = min(room, (screen.height * 0.8).rounded())
        let maxH = max(80, cap - chrome)
        let listH = min(content, maxH)
        let panelH: CGFloat = chrome + listH
        let top = fromBottom ? max(8, anchor.minY - 8 - panelH) : min(screen.height - 8 - panelH, anchor.maxY + 8)
        let unit = UnitPoint(x: (anchor.midX - left) / width, y: (anchor.midY - top) / max(1, panelH))
        return list(kind: kind, listHeight: listH, scrolls: content > listH + 1)
            .environment(\.layoutDirection, direction)
            .frame(width: width, height: panelH, alignment: .top)
            // Redesign: the player's panel glass (darker, solid when glass is off); rows inside are plain.
            .playerPanelGlass(RoundedRectangle(cornerRadius: PlayerKit.listRadius, style: .continuous))
            .position(x: left + width / 2, y: top + panelH / 2)
            // QBB2-57: a spring scale + fade out of the item's own point (Reduce Motion: a fade).
            .transition(Motion.reduceMotion ? .opacity : .scale(scale: 0.5, anchor: unit).combined(with: .opacity))
            .zIndex(1)
    }

    // MARK: الصوت والترجمة (redesign): one panel, audio tracks beside the subtitles

    /// The panel keeps clear of the notch / island on both sides of a landscape phone.
    static let mediaPanelSideInset: CGFloat = 60
    static let mediaPanelMaxWidth: CGFloat = 720

    /// Apple TV / Infuse: one full panel over the film, grown out of the الصوت والترجمة item. Two columns in the
    /// reading order (first on the right in Arabic): the audio tracks, then the subtitles - the files, then their
    /// sync and timing, then their look. Each column scrolls on its own.
    func mediaPanel(anchor: CGRect, screen: CGSize) -> some View {
        let w: CGFloat = max(300, min(screen.width - 2 * Self.mediaPanelSideInset, Self.mediaPanelMaxWidth))
        let top: CGFloat = 16
        let h: CGFloat = max(220, screen.height - top * 2)
        let left: CGFloat = (screen.width - w) / 2
        let ax: CGFloat = anchor == .zero ? 0.5 : min(1, max(0, (anchor.midX - left) / w))
        let unit = UnitPoint(x: ax, y: 1)
        return mediaPanelBody(width: w)
            .environment(\.layoutDirection, direction)
            .frame(width: w, height: h, alignment: .top)
            .playerPanelGlass(RoundedRectangle(cornerRadius: PlayerKit.panelRadius, style: .continuous))
            .position(x: left + w / 2, y: top + h / 2)
            .transition(Motion.reduceMotion ? .opacity : .scale(scale: 0.6, anchor: unit).combined(with: .opacity))
            .zIndex(1)
    }

    func mediaPanelBody(width: CGFloat) -> some View {
        let audioW: CGFloat = (width * 0.36).rounded()
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "captions.bubble.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(L("الصوت والترجمة"))
                    .font(PlayerKit.font(17, .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                PlayerPanelIconButton(icon: "xmark", label: L("إغلاق")) { closePanel() }
                    .accessibilityIdentifier(panel == .audio ? "player.audioClose" : "player.subtitlesClose")
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .frame(height: 52)
            Rectangle().fill(Theme.hairline).frame(height: Theme.hair)
            HStack(alignment: .top, spacing: 0) {
                audioColumn
                    .frame(width: audioW)
                    .frame(maxHeight: .infinity, alignment: .top)
                Rectangle().fill(Theme.hairline).frame(width: Theme.hair).padding(.vertical, 14)
                subtitleColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// One column's header: its icon and name, brighter on the side the panel was opened for. A tap moves the
    /// panel's focus there (its close button follows it).
    func columnHeader(title: String, icon: String, focused: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title).font(PlayerKit.font(14, .bold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(focused ? Theme.text : Theme.text2)
            .frame(height: 32)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityAddTraits(.isHeader)
    }

    /// الصوت: the film's sound tracks (the audio button's old id is on this column's header).
    var audioColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            columnHeader(title: L("الصوت"), icon: "speaker.wave.2.fill", focused: panel == .audio) {
                withAnimation(Motion.snappy) { panel = .audio }
            }
            .accessibilityIdentifier("player.audio")
            if player.audioTracks.count <= 1 {
                Text(L("هذا الملف فيه صوت واحد"))
                    .font(PlayerKit.font(12, .medium))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(2)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        ForEach(Array(player.audioTracks.enumerated()), id: \.element.id) { i, t in
                            trackRow(name: LanguageFlag.emoji(for: t.lang) + " " + t.name,
                                     caption: player.audioSwitching == t.id ? L("جارٍ التبديل…") : nil,
                                     on: t.id == player.currentAudio) {
                                player.selectAudio(t.id)
                            }
                            .accessibilityIdentifier("audio.track.\(i)")
                        }
                    }
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.automatic)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .screenID("player.audioSheet")
    }

    /// الترجمة: the quick switch, off, the language folders (a level down each), then sync / timing and the look.
    var subtitleColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                if subFolder != nil {
                    PlayerPanelIconButton(icon: direction == .rightToLeft ? "chevron.right" : "chevron.left", label: L("رجوع")) {
                        // A language inside "لغات أخرى" goes back to that list; the rest to the top.
                        let inOthers = menu.others.contains { $0.code == subFolder }
                        withAnimation(Motion.smoothOut(0.25)) { subFolder = inOthers ? Self.othersID : nil }
                    }
                    .accessibilityIdentifier("subs.folderBack")
                }
                columnHeader(title: subFolder.map { $0 == Self.othersID ? L("لغات أخرى") : folderTitle($0) } ?? L("الترجمة"),
                             icon: "captions.bubble.fill", focused: panel == .subtitles) {
                    withAnimation(Motion.snappy) { panel = .subtitles }
                }
            }
            .frame(height: 32)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    subtitleRows
                }
                .padding(.bottom, 14)
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .screenID("player.subtitleSheet")
    }

    @ViewBuilder
    var subtitleRows: some View {
        if subFolder == Self.othersID {
            ForEach(Array(menu.others.enumerated()), id: \.element.id) { i, f in
                folderRow(f)
                    .accessibilityIdentifier("subs.otherFolder.\(i)")
            }
        } else if let f = subFolder, let folder = folders.first(where: { $0.code == f }) {
            let files = Array(player.subtitles.dropFirst())
            ForEach(Array(folder.items.enumerated()), id: \.element) { j, idx in
                if files.indices.contains(idx) {
                    let t = files[idx]
                    trackRow(name: fileTitle(t, number: j + 1),
                             caption: fileCaption(t),
                             on: t.id == player.currentSubtitle) {
                        player.selectSubtitle(t)
                    }
                    .accessibilityIdentifier("subs.file.\(j)")
                }
            }
        } else {
            // QBB2-22: the quick switch - one tap between the three he uses most.
            ForEach(quickChoices, id: \.self) { c in
                trackRow(name: quickTitle(c), caption: quickCaption(c), on: player.currentQuick == c) {
                    player.selectQuick(c)
                }
                .accessibilityIdentifier("subs.quick.\(c.rawValue)")
            }
            if let off = player.subtitles.first {
                trackRow(name: off.name, caption: nil, on: player.currentSubtitle == "off") { player.selectSubtitle(off) }
                    .accessibilityIdentifier("subs.track.0")
            }
            if let note = damagedNote {
                // QBB2-22: a quiet line, not a toast.
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 10, weight: .semibold))
                    Text(note)
                        .font(PlayerKit.font(11, .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.rowHeight)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("subs.damagedNote")
            }
            if noArabic {
                // QBB2-16: every source answered and none has an Arabic file: said plainly.
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.episode != nil ? L("ما لقيت ترجمة عربية لهذي الحلقة") : L("ما لقيت ترجمة عربية لهذا الفيلم"))
                        .font(PlayerKit.font(13, .semibold))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !SubtitleProviderStore.shared.subsourceConnected {
                        Text(L("أضف مفتاح SubSource من إضافاتي"))
                            .font(PlayerKit.font(10, .medium))
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.rowHeight)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("subs.noArabic")
            }
            ForEach(Array(menu.pinned.enumerated()), id: \.element.id) { i, f in
                folderRow(f)
                    .accessibilityIdentifier("subs.folder.\(i)")
            }
            if !menu.others.isEmpty {
                othersRow
                    .accessibilityIdentifier("subs.folder.others")
            }
            subtitleControls
        }
    }

    /// QBB2-22: the quick choices that have a file now.
    var quickChoices: [SubtitleQuick.Choice] {
        SubtitleQuick.Choice.allCases.filter { player.quickTrack($0) != nil }
    }

    func quickTitle(_ c: SubtitleQuick.Choice) -> String {
        switch c {
        case .arabicOfficial: return LanguageFlag.emoji(for: "ar") + " " + L("عربي رسمي")
        case .arabicSynced: return LanguageFlag.emoji(for: "ar") + " " + L("عربي مُزامن تلقائيًا")
        case .english: return LanguageFlag.emoji(for: "en") + " English"
        }
    }

    func quickCaption(_ c: SubtitleQuick.Choice) -> String? {
        if let t = player.quickTrack(c), player.subtitleLoading == t.id { return L("جارٍ التحميل…") }
        switch c {
        case .arabicOfficial:
            if case .some(.embedded) = player.quickTrack(c)?.source { return L("من ملف الفيلم") }
            return L("بدون مزامنة")
        case .arabicSynced:
            return player.currentQuick == .arabicSynced && player.syncState == .listening ? L("جارٍ مطابقة الترجمة مع الكلام...") : L("يطابق الكلام")
        case .english:
            return nil
        }
    }

    /// QBB2-22: "تم تخطي ٣ أسطر تالفة" when the subtitle on screen had broken lines that were left out (mended
    /// ones are not counted: he sees them). QBB2-28: digits through Format.digits (Western 0-9, as everywhere else in the app).
    var damagedNote: String? {
        let n = player.subtitleReport?.damagedLines ?? 0
        guard n > 0 else { return nil }
        let count = Format.digits(String(n))
        switch n {
        case 1: return L("تم تخطي سطر تالف")
        case 2: return L("تم تخطي سطرين تالفين")
        case 3...10: return L("تم تخطي %@ أسطر تالفة", count)
        default: return L("تم تخطي %@ سطر تالف", count)
        }
    }

    /// QBB2-16: every subtitle source answered and there is no Arabic file.
    var noArabic: Bool {
        player.subtitlesSearchDone && !player.subtitles.contains { $0.lang == "ar" }
    }

    var folders: [SubtitleFolder] {
        SubtitleFolders.group(languages: Array(player.subtitles.dropFirst()).map(\.lang), preferred: subtitlePrefs.settings.language)
    }
    static let othersID = "__others"

    /// List metrics. Redesign: rows 38 pt (PlayerKit), 10 pt padding, a 36 pt header.
    static let rowHeight: CGFloat = PlayerKit.rowHeight
    static let listPad: CGFloat = 10
    static let listHeader: CGFloat = 36

    /// الإعدادات's content: its header, then the settings, scrolling inside the list when they do not fit.
    func list(kind: ListKind, listHeight: CGFloat, scrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(L("الإعدادات"))
                    .font(PlayerKit.font(15, .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                listIconButton("xmark", label: L("إغلاق")) { closePanel() }
                    .accessibilityIdentifier("player.settingsClose")
            }
            .padding(.leading, 6)
            .frame(height: Self.listHeader)
            ScrollView(.vertical) {
                settingsControls
                    .padding(.bottom, scrolls ? 10 : 0)
            }
            .modifier(ListScroll(height: listHeight, scrolls: scrolls))
        }
        .padding(Self.listPad)
        .screenID("player.settingsSheet")
    }

    /// A small round icon button for a list's header (close, back): no glass of its own on the list's glass.
    func listIconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        PlayerPanelIconButton(icon: icon, label: label, action: action)
    }

    func folderName(_ code: String) -> String {
        if code == "und" { return L("لغة غير معروفة") }
        // QBB2-16: the three at the top, as he names them.
        switch code {
        case "ar": return L("عربي")
        case "en": return "English"
        case "tr": return L("تركي")
        default: return PlayerController.languageName(code) ?? code.uppercased()
        }
    }

    /// The folder's name with its flag (QBB2-16).
    func folderTitle(_ code: String) -> String { LanguageFlag.emoji(for: code) + " " + folderName(code) }

    /// QBB2-16: "لغات أخرى": every other language, one folder each, a level down.
    var othersRow: some View {
        let files = Array(player.subtitles.dropFirst())
        let playing = menu.others.contains { f in f.items.contains { files.indices.contains($0) && files[$0].id == player.currentSubtitle } }
        return Button {
            Haptics.tick()
            withAnimation(Motion.smoothOut(0.25)) { subFolder = Self.othersID }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("🌐 " + L("لغات أخرى")).font(PlayerKit.font(13, playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ لغة · %@ ملف", "\(menu.others.count)", "\(SubtitleMenu.othersCount(menu.others))"))
                        .font(PlayerKit.font(10, .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { PlayerCheck() }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text3)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .playerRowSurface(on: playing)
            .contentShape(RoundedRectangle(cornerRadius: PlayerKit.rowRadius, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }

    /// QBB2-16: the row's small line: fetching, could not fetch, matched to the file, or where it came from.
    func fileCaption(_ t: PlayerController.SubtitleTrack) -> String? {
        if player.subtitleLoading == t.id { return L("جارٍ التحميل…") }
        if player.subtitleFailed == t.id { return L("ما قدرت أحمّل الملف") }
        if player.matchedSubtitles.contains(t.id) { return L("مطابقة للملف") }
        return t.from
    }

    func fileTitle(_ t: PlayerController.SubtitleTrack, number: Int) -> String {
        if case .embedded = t.source { return t.name }
        return "\(folderName(t.lang ?? "und")) \(number)"
    }

    /// One language: its name, how many files, the one playing marked, a chevron.
    func folderRow(_ f: SubtitleFolder) -> some View {
        let files = Array(player.subtitles.dropFirst())
        let playing = f.items.contains { files.indices.contains($0) && files[$0].id == player.currentSubtitle }
        return Button {
            Haptics.tick()
            withAnimation(Motion.smoothOut(0.25)) { subFolder = f.code }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(folderTitle(f.code)).font(PlayerKit.font(13, playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ ملف", "\(f.items.count)"))
                        .font(PlayerKit.font(10, .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { PlayerCheck() }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text3)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .playerRowSurface(on: playing)
            .contentShape(RoundedRectangle(cornerRadius: PlayerKit.rowRadius, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }
}
