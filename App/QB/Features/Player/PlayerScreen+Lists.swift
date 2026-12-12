import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: sound and subtitle lists: grown out of their button (now at the bottom: they open upward)

    enum ListKind { case audio, subtitles, settings }

    /// QBB2-20: compact (was 260): narrower lists, smaller rows and text. QBB2-57: 212.
    static let listWidth: CGFloat = 212

    /// The glassEffectID a list shares with the chip that opens it.
    static func chipID(_ kind: ListKind) -> String {
        switch kind {
        case .audio: return "player.audio"
        case .subtitles: return "player.subtitles"
        case .settings: return "player.settings"
        }
    }

    func trackList(kind: ListKind, anchor: CGRect, screen: CGSize) -> some View {
        let rowH: CGFloat = Self.rowHeight
        let rows: Int
        if kind == .settings {
            rows = 0
        } else if kind == .audio {
            rows = max(1, player.audioTracks.count)
        } else if subFolder == Self.othersID {
            rows = menu.others.count + 1
        } else if let f = subFolder {
            rows = (folders.first { $0.code == f }?.items.count ?? 0) + 1
        } else {
            rows = menu.pinned.count + (menu.others.isEmpty ? 0 : 1) + 1 + (noArabic ? 1 : 0) + quickChoices.count
                + (damagedNote == nil ? 0 : 1)
        }
        // QBB2-57: the list stands ABOVE its own chip and grows from it toward the screen's edge on that side
        // (never toward the middle of the film): a chip left of centre puts the list's right edge on the chip's
        // right edge, one right of centre its left edge on the chip's left edge. The chip's frame is only read
        // here (it never depends on the list), so nothing measured goes back into the chips' layout.
        let towardLeft = anchor.midX < screen.width / 2
        let x0 = towardLeft ? anchor.maxX - Self.listWidth : anchor.minX
        let left = min(max(16, x0), max(16, screen.width - Self.listWidth - 16))
        let extra = kind == .subtitles && subFolder == nil ? Self.subtitleControlsHeight : (kind == .settings ? Self.settingsHeight : 0)
        let content = CGFloat(rows) * (rowH + 4) + extra
        // QBB2-20: the list always fits ABOVE the bottom bar (its bottom 8 pt over the chip that opened it, never
        // over the chips, the time bar's labels or off the screen) and scrolls inside when it is longer.
        // QBB2-57: and never taller than two thirds of the screen, so the middle of the film stays clear.
        let chrome: CGFloat = Self.listPad * 2 + 2 + Self.listHeader + 8
        let fromBottom = anchor.midY > screen.height / 2
        let room: CGFloat = fromBottom ? anchor.minY - 8 - 8 : screen.height - anchor.maxY - 8 - 8
        let cap = min(room, (screen.height * 0.66).rounded())
        let maxH = max(80, cap - chrome)
        let listH = min(content, maxH)
        let single = kind == .audio && player.audioTracks.count <= 1
        let panelH: CGFloat = single ? chrome + 18 : chrome + listH
        // Below the middle: the list opens upward, its bottom just above the button.
        let top = fromBottom ? max(8, anchor.minY - 8 - panelH) : min(screen.height - 8 - panelH, anchor.maxY + 8)
        let unit = UnitPoint(x: (anchor.midX - left) / Self.listWidth, y: (anchor.midY - top) / max(1, panelH))
        return list(kind: kind, listHeight: listH, scrolls: content > listH + 1)
            .environment(\.layoutDirection, direction)
            .frame(width: Self.listWidth, height: panelH, alignment: .top)
            // QBB2-19: dark Liquid Glass with its chip's id (iOS 26). QBB2-57: the only glass in the list - its rows,
            // buttons and checks inside are plain.
            .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), style: .playerList,
                          id: Self.chipID(kind), in: glassNS) {
                PlayerChrome.list(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .modifier(FlatBeforeGlass())
            .position(x: left + Self.listWidth / 2, y: top + panelH / 2)
            // QBB2-57: a spring scale + fade out of the chip's own point (Reduce Motion: a fade).
            .transition(Motion.reduceMotion ? .opacity : .scale(scale: 0.5, anchor: unit).combined(with: .opacity))
            .zIndex(1)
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

    /// QBB2-20: compact list metrics. QBB2-57: rows 30 pt, 12 pt text, 8 pt padding, 24 pt header.
    static let rowHeight: CGFloat = 30
    static let listPad: CGFloat = 8
    static let listHeader: CGFloat = 24

    @ViewBuilder
    func list(kind: ListKind, listHeight: CGFloat, scrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if kind == .subtitles, subFolder != nil {
                    listIconButton(direction == .rightToLeft ? "chevron.right" : "chevron.left", label: L("رجوع")) {
                        // A language inside "لغات أخرى" goes back to that list; the rest to the top.
                        let inOthers = menu.others.contains { $0.code == subFolder }
                        withAnimation(Motion.smoothOut(0.25)) { subFolder = inOthers ? Self.othersID : nil }
                    }
                    .accessibilityIdentifier("subs.folderBack")
                }
                Text(kind == .settings ? L("الإعدادات") : kind == .audio ? L("الصوت") : (subFolder.map { $0 == Self.othersID ? L("لغات أخرى") : folderTitle($0) } ?? L("الترجمة")))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                listIconButton("xmark", label: L("إغلاق")) { closePanel() }
                    .accessibilityIdentifier(kind == .settings ? "player.settingsClose" : kind == .audio ? "player.audioClose" : "player.subtitlesClose")
            }
            .frame(height: Self.listHeader)
            if kind == .settings {
                ScrollView(.vertical) {
                    settingsControls
                        .padding(.bottom, scrolls ? 10 : 0)
                }
                .modifier(ListScroll(height: listHeight, scrolls: scrolls))
            } else if kind == .audio && player.audioTracks.count <= 1 {
                Text(L("هذا الملف فيه صوت واحد"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: 18)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        if kind == .audio {
                            ForEach(Array(player.audioTracks.enumerated()), id: \.element.id) { i, t in
                                trackRow(name: LanguageFlag.emoji(for: t.lang) + " " + t.name,
                                         caption: player.audioSwitching == t.id ? L("جارٍ التبديل…") : nil,
                                         on: t.id == player.currentAudio) {
                                    player.selectAudio(t.id)
                                }
                                .accessibilityIdentifier("audio.track.\(i)")
                            }
                        } else if subFolder == Self.othersID {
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
                                        .font(.system(size: 11, weight: .medium))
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
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.text2)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    if !SubtitleProviderStore.shared.subsourceConnected {
                                        Text(L("أضف مفتاح SubSource من إضافاتي"))
                                            .font(.system(size: 10, weight: .medium))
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
                    .padding(.bottom, scrolls ? 10 : 0)
                }
                .modifier(ListScroll(height: listHeight, scrolls: scrolls))
            }
        }
        .padding(Self.listPad)
        .padding(.top, 2)
        .screenID(kind == .settings ? "player.settingsSheet" : kind == .audio ? "player.audioSheet" : "player.subtitleSheet")
    }

    /// QBB2-57: a small plain icon button for a list's header (close, back): no glass of its own on the list's glass.
    func listIconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.12), in: Circle())
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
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
                    Text("🌐 " + L("لغات أخرى")).font(.system(size: 12, weight: playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ لغة · %@ ملف", "\(menu.others.count)", "\(SubtitleMenu.othersCount(menu.others))"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Color.white.opacity(playing ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    Text(folderTitle(f.code)).font(.system(size: 12, weight: playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ ملف", "\(f.items.count)"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Color.white.opacity(playing ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }
}
