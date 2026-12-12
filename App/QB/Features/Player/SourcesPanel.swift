import SwiftUI
import UIKit
import QBKit
import Network

// Audit 9: the sources side panel, moved unchanged from PlayerScreen.swift (pure move).

/// The sources list over the film (half the screen), for playing or for downloading. Clean rows grouped 4K, 1080p,
/// 720p, lower; the one playing on top under "يعمل الآن"; the best one marked; a row being opened turns a small ring
/// inside itself; one that did not play is dimmed with a few words why (items 12, 13). "4K فقط" narrows the list
/// (item 43). Picking a row closes the list by itself with a slide (14d/14e). X or a sideways swipe closes it.
struct SourcesPanel: View {
    enum Mode { case play, download }

    @ObservedObject var player: PlayerController
    let mode: Mode
    let onClose: () -> Void
    let onPick: (SourceRow) -> Void
    /// QBB2-19: the quality chip's glass namespace when the panel was opened from it (iOS 26 morph), else nil.
    var morph: Namespace.ID? = nil
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @Environment(\.layoutDirection) private var direction
    @State private var drag: CGFloat = 0
    @State private var only4K = false
    /// QBB2-30: "قارن": rows are picked (2-3) instead of played, then shown side by side.
    @State private var comparing = false
    @State private var comparePicks: [String] = []
    @State private var showCompare = false

    private var onLeft: Bool { direction == .rightToLeft }

    var body: some View {
        GeometryReader { geo in
            // QBB2-20: compact side panel (was 42 %, 300-400 pt). QBB2-57: a little narrower again (240-300 pt).
            let w = min(max(geo.size.width * 0.3, 240), 300)
            HStack(spacing: 0) {
                if !onLeft { Spacer(minLength: 0) }
                content
                    .environment(\.layoutDirection, direction)
                    .frame(width: w)
                    .frame(maxHeight: .infinity)
                    .background { sideSurface }
                    .overlay(alignment: onLeft ? .trailing : .leading) {
                        Rectangle().fill(Theme.hairline).frame(width: 0.5).ignoresSafeArea()
                    }
                    .offset(x: drag)
                    .gesture(swipe)
                if onLeft { Spacer(minLength: 0) }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .screenID(mode == .download ? "player.downloadPanel" : "player.sourcesPanel")
    }

    /// Redesign: the player's panel glass (dark tint, a fine rim; the solid stand-in when glass is off), carrying the
    /// quality chip's id when opened from it so the chip's glass pours into the panel (glass on only).
    @ViewBuilder
    private var sideSurface: some View {
        if Theme.glassOn, let morph {
            Color.clear
                .glassEffect(Glass.regular.tint(PlayerKit.panelTint), in: Rectangle())
                .glassEffectID("player.sources", in: morph)
                .ignoresSafeArea()
        } else {
            Color.clear
                .playerPanelGlass(Rectangle())
                .ignoresSafeArea()
        }
    }

    private var playing: SourceRow? {
        guard mode == .play, player.phase == .playing || player.phase == .switching else { return nil }
        return player.current
    }

    private var groups: [SourceGroup] {
        var rows = player.rows.filter { $0.id != playing?.id }
        if only4K { rows = rows.filter { $0.tier == .uhd } }
        return SourceList.groups(rows, profile: prefs.data)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(mode == .download ? L("اختر ملف التنزيل") : L("المصادر"))
                    .font(PlayerKit.font(17, .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if mode == .play { compareChip }
                filterChip
                // QBB2-57: a plain close (no glass button on the panel's glass).
                PlayerPanelIconButton(icon: "xmark", label: L("إغلاق")) { onClose() }
                    .frame(width: 34, height: 34)
                    .accessibilityIdentifier("player.sourcesClose")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = playing {
                        header(L("يعمل الآن"))
                        row(p, id: "source.playing", isCurrent: true)
                    }
                    ForEach(Array(groups.enumerated()), id: \.element.id) { k, g in
                        header(g.tier.label ?? L("أقل"))
                        ForEach(Array(g.rows.enumerated()), id: \.element.id) { j, r in
                            row(r, id: "source.\(k).\(j)", isCurrent: false)
                        }
                    }
                    if player.rows.isEmpty {
                        Text(player.phase == .noMatch ? L("لا توجد مصادر لهذا العنوان في إضافاتك") : L("جارٍ البحث..."))
                            .font(PlayerKit.font(13, .medium))
                            .foregroundStyle(Theme.text2)
                            .padding(.top, 8)
                            .padding(.horizontal, 4)
                            .accessibilityIdentifier("sources.none")
                    } else if groups.isEmpty && only4K {
                        Text(L("ما فيه مصدر 4K لهذا العنوان"))
                            .font(PlayerKit.font(13, .medium))
                            .foregroundStyle(Theme.text2)
                            .padding(.top, 8)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            if comparing { compareBar }
        }
        .sheet(isPresented: $showCompare) {
            SourceCompareSheet(rows: compareRows, types: player.probedTypes, hdrEligible: HDRSupport.eligible) {
                showCompare = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .glassSheetBackground(Theme.layer1)
            .environment(\.layoutDirection, direction)
        }
    }

    // MARK: QBB2-30: compare

    private var compareRows: [SourceRow] {
        let all = (playing.map { [$0] } ?? []) + player.rows
        return comparePicks.compactMap { id in all.first { $0.id == id } }
    }

    private var compareChip: some View {
        Button {
            Haptics.tick()
            withAnimation(Motion.fade) {
                comparing.toggle()
                comparePicks = []
            }
        } label: {
            Text(comparing ? L("إلغاء") : L("قارن"))
                .font(PlayerKit.font(12, .bold))
                .foregroundStyle(comparing ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(comparing ? Theme.accent : PlayerKit.rowFillOn, in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("sources.compare")
        .accessibilityAddTraits(comparing ? .isSelected : [])
    }

    private var compareBar: some View {
        let n = comparePicks.count
        return Button {
            Haptics.tick()
            showCompare = true
        } label: {
            Text(n >= 2 ? L("قارن %@ مصادر", "\(n)") : L("اختر مصدرين أو ثلاثة"))
                .font(PlayerKit.font(15, .bold))
                .foregroundStyle(n >= 2 ? Theme.onAccent : Theme.text2)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(n >= 2 ? Theme.accent : PlayerKit.rowFillOn, in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .disabled(n < 2)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityIdentifier("sources.compareShow")
    }

    private func togglePick(_ r: SourceRow) {
        Haptics.tick()
        if let i = comparePicks.firstIndex(of: r.id) {
            comparePicks.remove(at: i)
        } else {
            comparePicks.append(r.id)
            if comparePicks.count > 3 { comparePicks.removeFirst() }
        }
    }

    private var filterChip: some View {
        Button {
            Haptics.tick()
            withAnimation(Motion.fade) { only4K.toggle() }
        } label: {
            Text(L("4K فقط"))
                .font(PlayerKit.font(12, .bold))
                .foregroundStyle(only4K ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(only4K ? Theme.accent : PlayerKit.rowFillOn, in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("sources.only4K")
        .accessibilityAddTraits(only4K ? .isSelected : [])
    }

    private func header(_ text: String) -> some View {
        PlayerSectionTitle(title: text)
            .padding(.top, 10)
    }

    private func audioText(_ r: SourceRow) -> String? {
        switch SourceAudio.of(r, original: player.request.item.originalLanguage) {
        case .original: return L("الصوت الأصلي")
        case .dub(let code): return L("مدبلج %@", PlayerController.languageName(code) ?? code.uppercased())
        case .multi: return L("عدة أصوات")
        case .unknown: return nil
        }
    }

    private func reason(_ f: SourceFailure) -> String {
        switch f {
        case .expired: return L("الرابط منتهي")
        case .notVideo: return L("صفحة وليست فيلم")
        case .refused: return L("الخادم رفض")
        case .slow: return L("بطيء جدًا")
        case .broken: return L("ما اشتغل")
        }
    }

    private func row(_ r: SourceRow, id: String, isCurrent: Bool) -> some View {
        let busy = r.url == player.switchingURL
        let failure = isCurrent ? nil : player.failures[r.url]
        let parts = [r.size.map { ByteSize.text($0) }, audioText(r), r.addonName].compactMap { $0 }
        let picked = comparing && comparePicks.contains(r.id)
        let hdrTag = HDRTag.of(r.stream)
        // QBB2-30: the tag is only what the source's name says; a source VLC plays shows it dimmed (it plays as SDR).
        let nameOnly = EngineChoice.pick(url: r.url, contentType: player.probedType(r.url)) == .vlc
        return Button {
            if comparing { togglePick(r); return }
            guard !isCurrent || mode == .download else { return }
            Haptics.tick()
            onPick(r)
        } label: {
            HStack(spacing: 10) {
                // QBB2-16: the add-on's logo at the start of the row.
                ServiceLogo(url: ServiceLogo.addonLogo(r.stream.addonID), letter: String(r.addonName.prefix(1)), size: 22)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(r.qualityLabel ?? L("جودة غير معروفة"))
                            .font(PlayerKit.font(14, .bold))
                        if r.best && !isCurrent {
                            Text(L("الأفضل"))
                                .font(PlayerKit.font(10, .bold))
                                .foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 7)
                                .frame(height: 18)
                                .background(Theme.accent, in: Capsule())
                        }
                        if let hdrTag {
                            Text(hdrTag)
                                .font(PlayerKit.font(10, .bold))
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                // QBB2-19 (Liquid Glass UI Badge): HDR / DV as a small glass badge on iOS 26.
                                .glassBadge(Capsule()) { Color.clear }
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.4), lineWidth: 1))
                                .opacity(nameOnly ? 0.55 : 1)
                                .accessibilityLabel(L("%@ حسب اسم المصدر", hdrTag))
                        }
                    }
                    Text(failure.map { reason($0) } ?? parts.joined(separator: " · "))
                        .font(PlayerKit.font(11, .medium))
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if comparing {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(picked ? Theme.accent : Theme.text2)
                } else if busy {
                    RingSpinner(size: 18)
                } else if isCurrent {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform").font(.system(size: 11, weight: .bold))
                        Text(L("يعمل الآن")).font(PlayerKit.font(11, .bold))
                    }
                    .foregroundStyle(Theme.accent)
                } else if mode == .download {
                    Image(systemName: "arrow.down.circle").font(.system(size: 16, weight: .semibold))
                }
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .playerRowSurface(on: isCurrent || picked, radius: 14)
            .overlay {
                // The source playing: a fine accent rim on the brighter surface (Apple TV's selected row).
                if isCurrent {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .opacity(failure != nil ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        // QBB2-19: only the row loading now is held; another row can be picked at once (the loading one is let go).
        .disabled(busy && mode == .play)
        .accessibilityIdentifier(id)
        .accessibilityValue(busy ? "loading" : (failure != nil ? "failed" : (isCurrent ? "playing" : "ready")))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .contextMenu { linkMenu(r.url) }
    }

    /// Hold a source: copy or share its link, or open it in an installed outside player (item 38).
    @ViewBuilder
    private func linkMenu(_ url: URL) -> some View {
        Button {
            UIPasteboard.general.url = url
            Haptics.confirm()
        } label: {
            Label(L("نسخ الرابط"), systemImage: "doc.on.doc")
        }
        ShareLink(item: url) {
            Label(L("مشاركة"), systemImage: "square.and.arrow.up")
        }
        ForEach(ExternalPlayer.allCases.filter(\.installed)) { p in
            Button {
                ExternalPlayers.open(p, stream: url)
            } label: {
                Label(L("فتح في %@", p.name), systemImage: "play.rectangle")
            }
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                let toEdge = onLeft ? -v.translation.width : v.translation.width
                drag = onLeft ? -max(0, toEdge) : max(0, toEdge)
            }
            .onEnded { v in
                let toEdge = onLeft ? -v.translation.width : v.translation.width
                let flick = onLeft ? -v.predictedEndTranslation.width : v.predictedEndTranslation.width
                if toEdge > 90 || flick > 260 {
                    onClose()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 1)) { drag = 0 }
                }
            }
    }
}
