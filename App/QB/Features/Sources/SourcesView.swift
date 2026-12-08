import SwiftUI
import QBKit

/// المصادر: the add-ons he adds himself by link. Add, list, turn on or off, remove. The app ships none.
struct SourcesScreen: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var store: AddonsStore
    @State private var text = ""
    @State private var busy = false
    @State private var justAdded = false
    /// The link did not open (not an add-on, or no answer): said quietly inside the button for a moment.
    @State private var notOpened = false
    @FocusState private var fieldFocused: Bool
    /// QBB2-19: the link field and its ⨯ droplet are one glass body (iOS 26).
    @Namespace private var fieldNS
    /// QBB2-17 (TryBox): المثبتة (his add-ons) or استكشاف (the add-ons the app suggests).
    @State private var tab = 0
    /// QBB2-21: how far the page follows his finger down from the title bar (1:1).
    @State private var drag: CGFloat = 0
    /// QBB2-21: his finger is on the list (a pull past the top only closes the page then, never a fling's bounce).
    @State private var pulling = false

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    // QBB2-19 (TryBox): the note sits in a yellow info card with an ⓘ.
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(red: 0.98, green: 0.80, blue: 0.20))
                        Text(L("أضف أي إضافة برابطها، وكل إضافة تنفع في اللي فيها: تشغيل أو قوائم أو ترجمة."))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(Color(red: 42 / 255, green: 34 / 255, blue: 10 / 255), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color(red: 0.98, green: 0.80, blue: 0.20).opacity(0.25), lineWidth: Theme.hair))
                    .padding(.horizontal, Theme.pad)
                    Segmented(options: [0, 1], title: { $0 == 0 ? L("المثبتة (%@)", "\(store.items.count)") : L("استكشاف") },
                              selection: $tab, idPrefix: "sources.tab")
                        .padding(.horizontal, Theme.pad)
                    if tab == 0 {
                        addCard
                        if store.items.isEmpty {
                            emptyState
                        } else {
                            listSection
                        }
                        // QBB2-14: his debrid services (torrents played through them).
                        DebridServicesSection()
                        // QBB2-16: subtitle services (SubSource with his own key).
                        SubtitleServicesSection()
                        suggestedSection
                    } else {
                        exploreSection
                    }
                    Color.clear.frame(height: 24)
                }
                .padding(.top, 72)
                // Nothing on the page moves when أضف is pressed: the button answers inside itself, the new row
                // simply fades in at the end of the list (no page-wide animation, no shake, no message under the field).
                .transaction { $0.animation = nil }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // QBB2-21: pulling the list well down past its top closes the page (as in Settings).
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < CGFloat(-110)
            } action: { _, pulled in
                if pulled && pulling { close() }
            }
            .onScrollPhaseChange { _, p in pulling = p == .interacting }
            header
        }
        // QBB2-21: a drag on the title bar moves the page 1:1 and closes it on a flick or a long pull.
        .flickDownPage(drag)
        .screenID("sources.screen")
    }

    // MARK: header (QBB2-17: the title and a ×, solid so nothing scrolls under the clock)

    private var header: some View {
        HStack {
            Text(L("إضافاتي")).font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            CircleButton(icon: "xmark", size: 32, solid: true) { close() }
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("sources.back")
        }
        .padding(.leading, Theme.pad)
        .padding(.trailing, 8)
        .frame(height: 64)
        .background(Theme.bg.ignoresSafeArea(edges: .top))
        .contentShape(Rectangle())
        .gesture(FlickDown.gesture(drag: $drag, onClose: { close() }))
    }

    private func close() {
        fieldFocused = false
        app.showSources = false
    }

    // MARK: add by link

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("إضافة أي إضافة")).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    // Paste at the left end: one tap pastes the link and adds it (the system paste button, so iOS
                    // never asks for permission).
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        Task { @MainActor in
                            text = first.trimmingCharacters(in: .whitespacesAndNewlines)
                            add()
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .tint(Theme.Site.pasteFill)
                    .controlSize(.small)
                    .accessibilityIdentifier("sources.paste")
                    TextField("", text: $text, prompt: Text(verbatim: "https://…/manifest.json · stremio://…").foregroundColor(Theme.text3))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($fieldFocused)
                        .onSubmit { add() }
                        .accessibilityLabel(L("الصق رابط الإضافة"))
                        .accessibilityIdentifier("sources.field")
                    if !GlassMotion.hasGlass && !text.isEmpty {
                        Button { text = ""; notOpened = false } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text3)
                                .frame(width: 28, height: 44)
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityLabel(L("مسح"))
                        .accessibilityIdentifier("sources.clear")
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 8)
                .frame(height: 48)
                // QBB2-19 (Liquid Glass UI Input): a field of dark glass on iOS 26; its ⨯ pinches off the end as a
                // droplet while there is text and melts back in when cleared. The solid field before.
                .glassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), style: .field) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.Site.field)
                }
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(fieldFocused ? Theme.hairlineStrong : Color.clear, lineWidth: Theme.hair))
                if GlassMotion.hasGlass {
                    ClearDroplet(visible: !text.isEmpty, tint: Theme.text3, iconSize: CGFloat(16), hitWidth: CGFloat(32),
                                 id: "sources.clear", ns: fieldNS, label: L("مسح")) {
                        text = ""
                        notOpened = false
                    }
                }
                addButton
            }
            .glassMorphGroup(spacing: CGFloat(8))
            .animation(Motion.reduceMotion ? Motion.quickFade : GlassMotion.pour, value: text.isEmpty)
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(16)
        .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
        .padding(.horizontal, Theme.pad)
    }

    /// Answers inside itself, always the same size and in the same place: a spinner while it reads the link, a
    /// checkmark when the add-on is in, and for a link that does not open a quiet grey line for a moment. Nothing
    /// is written under the field and nothing moves (no shake, no scale).
    private var addButton: some View {
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        let state = busy ? "busy" : (justAdded ? "added" : (notOpened ? "check" : "idle"))
        return Button { add() } label: {
            ZStack {
                if busy {
                    RingSpinner()
                        .transition(.opacity)
                } else if justAdded {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .transition(.opacity)
                } else if notOpened {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 16, weight: .bold))
                        .accessibilityLabel(L("تأكد من الرابط"))
                        .transition(.opacity)
                } else {
                    Text(L("إضافة")).font(.system(size: 14, weight: .bold))
                        .transition(.opacity)
                }
            }
            // QBB2-17 (TryBox): a red pill beside the field, always the same size and place.
            .foregroundStyle(Color.white)
            .frame(width: 76, height: 44)
            .background((empty && !justAdded ? Theme.redWash : Theme.red), in: Capsule())
            .animation(Motion.fade, value: state)
        }
        .buttonStyle(FlatPressStyle())
        .disabled(busy)
        .accessibilityLabel(L("أضف"))
        .accessibilityValue(state)
        .accessibilityIdentifier("sources.add")
    }

    private func add() {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard !link.isEmpty else {
            fieldFocused = true
            return
        }
        busy = true
        notOpened = false
        Task {
            let ok = await store.install(link)
            busy = false
            if ok {
                Haptics.success()
                text = ""
                fieldFocused = false
                justAdded = true
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                justAdded = false
            } else {
                Haptics.tick()
                notOpened = true
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                notOpened = false
            }
        }
    }

    // MARK: empty

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.red)
                .frame(width: 56, height: 56)
                .background(Theme.redWash, in: Squircle.shape(56))
            Text(L("ما أضفت أي مصدر بعد"))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(L("أضف إضافة تشغيل برابطها عشان تقدر تشغّل الأفلام والمسلسلات."))
                .font(Typo.secondary())
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { fieldFocused = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                    Text(L("أضف مصدر")).font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(Theme.red, in: Capsule())
            }
            .buttonStyle(PressStyle())
            .padding(.top, 4)
            .accessibilityIdentifier("sources.emptyAdd")
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, Theme.pad)
        .screenID("sources.empty")
    }

    // MARK: suggested (official lists and subtitles only)

    @ViewBuilder
    private var suggestedSection: some View {
        let missing = SuggestedAddons.missing(in: store.items)
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                Text(L("إضافات مقترحة"))
                    .font(Typo.section())
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, Theme.pad)
                VStack(spacing: 0) {
                    ForEach(Array(missing.enumerated()), id: \.element) { i, e in
                        VStack(spacing: 0) {
                            if i > 0 { Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.leading, 66) }
                            SuggestedRow(entry: e, index: i) { await store.install(e) }
                        }
                    }
                }
                .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, Theme.pad)
            }
        }
    }

    // MARK: استكشاف (QBB2-17): the add-ons the app suggests (official lists and subtitles only), as TryBox's
    // catalog: a two-letter tile, name, what it gives, a tag, and a red إضافة pill (✓ when he has it).

    private var exploreSection: some View {
        VStack(spacing: 10) {
            ForEach(Array(SuggestedAddons.all.enumerated()), id: \.element) { i, e in
                ExploreRow(entry: e, installed: SuggestedAddons.isInstalled(e, in: store.items), index: i) { await store.install(e) }
                    .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            }
            Text(L("التطبيق ما يضم أي إضافة تشغيل. أضف اللي تبيه برابطه من المثبتة."))
                .font(Typo.caption())
                .foregroundStyle(Theme.text3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.pad)
        .screenID("sources.explore")
    }

    // MARK: list

    private var listSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            Text(L("إضافاتك"))
                .font(Typo.section())
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.pad)
            // QBB2-17 (TryBox): each add-on in its own card.
            VStack(spacing: 10) {
                ForEach(Array(store.items.enumerated()), id: \.element.id) { i, addon in
                    AddonRow(addon: addon, index: i, stale: store.refreshFailed.contains(addon.id),
                             toggle: { on in store.setEnabled(addon.id, on) },
                             remove: { withAnimation(Motion.fade) { store.remove(addon.id) } })
                        .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, Theme.pad)
            Text(L("التطبيق يجرّب المصادر المفعّلة ويختار الأنسب بلغة العمل الأصلية."))
                .font(Typo.caption())
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, Theme.pad)
            // QBB2-16: one tap reads every add-on again (after he reconfigured one on its site).
            RefreshAddonsButton(store: store)
                .padding(.horizontal, Theme.pad)
        }
    }
}

/// A suggested add-on: name, what it gives, and أضف (spinner inside the button while it reads the link).
private struct SuggestedRow: View {
    let entry: SuggestedAddons.Entry
    let index: Int
    let add: () async -> Bool
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        HStack(spacing: 12) {
            ServiceLogo(url: nil, letter: String(entry.name.prefix(1)), size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(entry.gives == "subtitles" ? L("ترجمة") : L("قوائم"))
                    .font(Typo.caption()).foregroundStyle(Theme.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                guard !busy else { return }
                busy = true
                Haptics.tick()
                Task {
                    let ok = await add()
                    busy = false
                    if !ok {
                        failed = true
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        failed = false
                    }
                }
            } label: {
                ZStack {
                    if busy { RingSpinner() } else {
                        Text(failed ? L("ما اشتغل") : L("إضافة")).font(.system(size: 13, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 76, height: 32)
                .background(failed ? Theme.redWash : Theme.red, in: Capsule())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("sources.suggested.\(index)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
    }
}

/// One add-on: first letter mark, name, version and description, an on/off switch, and remove (asks inside itself).
private struct AddonRow: View {
    let addon: InstalledAddon
    let index: Int
    /// QBB2-16: the last refresh could not read it (it keeps its old manifest).
    var stale = false
    let toggle: (Bool) -> Void
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 12) {
            // QBB2-16: the add-on's own logo from its manifest (the first-letter mark while it loads or without one).
            ServiceLogo(url: addon.manifest.logo.flatMap { URL(string: $0) }, letter: String(addon.manifest.name.prefix(1)),
                        size: 40, on: addon.enabled)
                .opacity(addon.enabled ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 3) {
                Text(addon.manifest.name)
                    .font(Typo.rowTitle())
                    .foregroundStyle(addon.enabled ? Theme.text : Theme.text2)
                    .lineLimit(1)
                Text(detail)
                    .font(Typo.caption())
                    .foregroundStyle(Theme.text3)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            QSwitch(on: addon.enabled) { toggle(!addon.enabled) }
                .accessibilityIdentifier("sources.toggle.\(index)")
            Button {
                if confirming {
                    Haptics.confirm()
                    remove()
                } else {
                    Haptics.tick()
                    withAnimation(Motion.control) { confirming = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        withAnimation(Motion.control) { confirming = false }
                    }
                }
            } label: {
                ZStack {
                    if confirming {
                        Text(L("حذف"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .transition(.opacity)
                    } else {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text2)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .transition(.opacity)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityLabel(confirming ? L("تأكيد الحذف") : L("حذف"))
            .accessibilityIdentifier("sources.remove.\(index)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sources.row.\(index)")
    }

    /// What it gives (playback, lists, subtitles) and its version: plain words, no description from the site.
    private var detail: String {
        let m = addon.manifest
        var gives: [String] = []
        if m.hasStreams { gives.append(L("تشغيل")) }
        if !m.rowCatalogs.isEmpty { gives.append(L("قوائم")) }
        if m.hasSubtitles { gives.append(L("ترجمة")) }
        let v = m.version.isEmpty ? "" : "v\(m.version)"
        let host = addon.manifestURL.host ?? ""
        return [gives.joined(separator: "، "), v, gives.isEmpty ? host : "", stale ? L("ما تحدّث") : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// On/off switch (QBB2-17, TryBox): on = red track with a white knob, off = grey track with a white knob.
/// QBB2-19 (Liquid Glass UI Switch): on iOS 26 the knob swells into a clear glass lens while it crosses the track
/// (wider, a touch taller, the track seen through it) and settles back into the white knob. Reduce Motion: it jumps.
struct QSwitch: View {
    let on: Bool
    let action: () -> Void
    @State private var crossing: Bool = false
    @State private var settle: Task<Void, Never>?

    var body: some View {
        Button {
            Haptics.tick()
            if GlassMotion.lensEnabled {
                crossing = true
                settle?.cancel()
                settle = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { crossing = false }
                }
            }
            action()
        } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule()
                    .fill(on ? Theme.red : Color.white.opacity(0.18))
                    .frame(width: 48, height: 28)
                knob
                    .frame(width: crossing ? CGFloat(32) : CGFloat(22), height: crossing ? CGFloat(26) : CGFloat(22))
                    .padding(crossing ? CGFloat(1) : CGFloat(3))
            }
            .environment(\.layoutDirection, .leftToRight)
            .animation(Motion.reduceMotion ? Motion.fade : GlassMotion.lens, value: on)
            .animation(Motion.reduceMotion ? nil : GlassMotion.lens, value: crossing)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(L("تشغيل المصدر"))
        .accessibilityValue(on ? "on" : "off")
    }

    @ViewBuilder
    private var knob: some View {
        if #available(iOS 26.0, *) {
            if crossing {
                Color.clear.glassEffect(Glass.clear, in: Capsule())
            } else {
                Capsule().fill(Color.white)
            }
        } else {
            Capsule().fill(Color.white)
        }
    }
}

/// QBB2-16: "حدّث الإضافات": the answer stays inside the button (ring, then ✓ or how many could not be read).
private struct RefreshAddonsButton: View {
    @ObservedObject var store: AddonsStore
    @State private var busy = false
    @State private var result: Int?

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            result = nil
            Task {
                let failed = await store.refreshAll()
                busy = false
                result = failed
                if failed == 0 { Haptics.success() } else { Haptics.tick() }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                result = nil
            }
        } label: {
            HStack(spacing: 8) {
                if busy {
                    RingSpinner(size: 14)
                } else if let r = result {
                    Image(systemName: r == 0 ? "checkmark" : "exclamationmark.circle").font(.system(size: 13, weight: .bold))
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .bold))
                }
                Text(result.map { $0 == 0 ? L("تم تحديث الإضافات") : L("ما تحدّث %@", "\($0)") } ?? L("حدّث الإضافات"))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Theme.control2, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(JellyPressStyle(haptic: false))
        .disabled(busy || store.items.isEmpty)
        .accessibilityValue(busy ? "busy" : (result.map { "failed \($0)" } ?? "idle"))
        .accessibilityIdentifier("addons.refresh")
    }
}

/// QBB2-17: one add-on in استكشاف (TryBox's catalog look).
private struct ExploreRow: View {
    let entry: SuggestedAddons.Entry
    let installed: Bool
    let index: Int
    let add: () async -> Bool
    @State private var busy = false
    @State private var failed = false

    private var monogram: String {
        String(entry.name.filter { $0.isLetter }.prefix(2)).uppercased()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: monogram)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.text)
                .frame(width: 40, height: 40)
                .background(Theme.control2, in: Squircle.shape(40))
                .environment(\.layoutDirection, .leftToRight)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(entry.gives == "subtitles" ? L("ترجمات مجانية بلغات كثيرة") : L("قوائم ومعلومات الأفلام والمسلسلات الرسمية"))
                    .font(.system(size: 12)).foregroundStyle(Theme.text3).lineLimit(2)
                Text(entry.gives == "subtitles" ? L("ترجمة") : L("قوائم"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Theme.control2, in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                guard !busy, !installed else { return }
                busy = true
                Haptics.tick()
                Task {
                    let ok = await add()
                    busy = false
                    if !ok {
                        failed = true
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        failed = false
                    }
                }
            } label: {
                ZStack {
                    if busy { RingSpinner() } else if installed {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                    } else {
                        Text(failed ? L("ما اشتغل") : L("إضافة")).font(.system(size: 13, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 76, height: 32)
                .background(installed ? AnyShapeStyle(Theme.control2) : AnyShapeStyle(failed ? Theme.redWash : Theme.red), in: Capsule())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityValue(installed ? "installed" : "none")
            .accessibilityIdentifier("sources.explore.\(index)")
        }
        .padding(14)
    }
}
