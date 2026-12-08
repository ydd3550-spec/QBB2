import SwiftUI
import UIKit
import Combine
import QBKit

// QBB2-24: profile avatar, the header button, the Liquid Glass switcher (and "مين يشاهد؟" at launch), the profile
// editor and the parent PIN keypad. Feedback is always inside the button or the keypad itself (no toasts).

struct ProfileAvatar: View {
    let profile: QBProfile
    var size: CGFloat = 34

    var body: some View {
        Text(verbatim: profile.emoji)
            .font(.system(size: size * CGFloat(0.55)))
            .frame(width: size, height: size)
            .background(AvatarPalette.color(profile.color), in: RoundedRectangle(cornerRadius: size * CGFloat(0.3), style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if profile.kids {
                    Image(systemName: "figure.and.child.holdinghands")
                        .font(.system(size: size * CGFloat(0.26), weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(CGFloat(3))
                        .background(Color.black.opacity(0.55), in: Circle())
                        .offset(x: CGFloat(4), y: CGFloat(4))
                }
            }
            .accessibilityHidden(true)
    }
}

/// The header's profile button (Home and Kids Home): opens the switcher.
struct ProfileHeaderButton: View {
    @ObservedObject private var profiles = ProfileManager.shared
    /// QBB2-28: Home's compact OLED header passes Theme.headerIcon (32 pt, same as the settings button beside it).
    var size: CGFloat = 34
    var height: CGFloat = 44

    var body: some View {
        Button {
            Haptics.press()
            withAnimation(Motion.open) { profiles.showSwitcher = true }
        } label: {
            ProfileAvatar(profile: profiles.active, size: size)
                .frame(width: 44, height: height)
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(L("الملفات"))
        .accessibilityValue(profiles.active.shownName)
        .accessibilityIdentifier("profile.switcher")
    }
}

/// Over everything (RootView): the switcher panel from the header, or "مين يشاهد؟" at launch.
struct ProfileOverlay: View {
    @ObservedObject private var profiles = ProfileManager.shared

    var body: some View {
        ZStack {
            if profiles.showSwitcher || profiles.showLaunchPicker {
                ProfilePanel(launch: profiles.showLaunchPicker)
                    .transition(.opacity)
            }
        }
        .animation(Motion.open, value: profiles.showSwitcher || profiles.showLaunchPicker)
    }
}

/// What the panel shows on top of its list.
private enum PanelPage: Equatable {
    case list
    case edit(QBProfile?)
    /// PIN asked before opening this profile.
    case unlock(String)
    case pinSetup
}

private struct ProfilePanel: View {
    let launch: Bool
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var page: PanelPage = .list

    var body: some View {
        ZStack(alignment: .top) {
            (launch ? Theme.bg : Color.black.opacity(0.55))
                .ignoresSafeArea()
                .onTapGesture { if !launch { close() } }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                content
                    .padding(CGFloat(18))
                    .frame(maxWidth: 420)
                    .liquidGlass(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, launch ? CGFloat(90) : CGFloat(56))
                Spacer(minLength: 0)
            }
        }
        .screenID(launch ? "profile.launch" : "profile.panel")
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .list:
            ProfileList(launch: launch, open: open, edit: { page = .edit($0) }, pin: { page = .pinSetup }, close: close)
        case .edit(let p):
            ProfileEditor(profile: p) { page = .list }
        case .unlock(let id):
            PINPad(title: L("رمز الوالدين"), mode: .check) { ok in
                if ok { profiles.switchTo(id) } else { page = .list }
            }
        case .pinSetup:
            PINSetup { page = .list }
        }
    }

    private func open(_ id: String) {
        if profiles.needsPIN(toOpen: id) {
            withAnimation(Motion.fade) { page = .unlock(id) }
        } else {
            profiles.switchTo(id)
        }
    }

    private func close() {
        withAnimation(Motion.open) {
            profiles.showSwitcher = false
        }
        page = .list
    }
}

private struct ProfileList: View {
    let launch: Bool
    let open: (String) -> Void
    let edit: (QBProfile?) -> Void
    let pin: () -> Void
    let close: () -> Void
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var editing = false

    private let columns = [GridItem(.adaptive(minimum: 84, maximum: 110), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(launch ? L("مين يشاهد؟") : L("الملفات"))
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if profiles.canManage && !launch {
                    Button { withAnimation(Motion.fade) { editing.toggle() } } label: {
                        Text(editing ? L("تم") : L("تعديل"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Theme.control, in: Capsule())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("profile.edit")
                }
                if !launch {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 32, height: 32)
                            .background(Theme.control, in: Circle())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("profile.close")
                }
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(profiles.book.profiles) { p in
                    tile(p)
                }
                if profiles.canManage && profiles.book.canAdd {
                    Button { edit(nil) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Theme.text)
                                .frame(width: 64, height: 64)
                                .background(Theme.control, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                            Text(L("إضافة")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
                        }
                    }
                    .buttonStyle(JellyPressStyle())
                    .accessibilityIdentifier("profile.add")
                }
            }
            if profiles.canManage && !launch {
                VStack(spacing: 0) {
                    if profiles.book.profiles.count > 1 {
                        HStack {
                            Text(L("اسأل مين يشاهد عند فتح التطبيق"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            QSwitch(on: profiles.book.askOnLaunch) { profiles.setAskOnLaunch(!profiles.book.askOnLaunch) }
                                .accessibilityIdentifier("profile.askOnLaunch")
                        }
                        .frame(minHeight: 48)
                    }
                    Button(action: pin) {
                        HStack {
                            Image(systemName: "lock.fill").foregroundStyle(Theme.red)
                            Text(L("رمز الوالدين")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                            Spacer(minLength: 8)
                            Text(profiles.pinSet ? L("مفعّل") : L("غير مفعّل"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(profiles.pinSet ? Theme.red : Theme.text3)
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text3)
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("profile.pin")
                }
            }
        }
    }

    private func tile(_ p: QBProfile) -> some View {
        let isActive = p.id == profiles.active.id
        return Button {
            if editing { edit(p) } else { open(p.id) }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    ProfileAvatar(profile: p, size: 64)
                    if editing {
                        Image(systemName: "pencil")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 64, height: 64)
                            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    }
                }
                .overlay {
                    if isActive && !editing {
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .strokeBorder(Color.white, lineWidth: 2)
                            .padding(CGFloat(-4))
                    }
                }
                Text(verbatim: p.shownName)
                    .font(.system(size: 13, weight: isActive ? .bold : .semibold))
                    .foregroundStyle(isActive ? Theme.text : Theme.text2)
                    .lineLimit(1)
            }
        }
        .buttonStyle(JellyPressStyle())
        .disabled(profiles.switching)
        .accessibilityLabel(p.shownName)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("profile.item.\(p.id)")
    }
}

// MARK: - Editor

private struct ProfileEditor: View {
    let profile: QBProfile?
    let done: () -> Void
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var name = ""
    @State private var emoji = AvatarPalette.emojis[0]
    @State private var color = 0
    @State private var kids = false
    @State private var rating: KidsRating = .kids
    /// Delete asks a second tap, inside the button.
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    private var isMain: Bool { profile?.isMain ?? false }
    private var canSave: Bool { !ProfileBook.cleanName(name).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button(action: done) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 32, height: 32)
                        .background(Theme.control, in: Circle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("رجوع"))
                .accessibilityIdentifier("profile.back")
                Text(profile == nil ? L("ملف جديد") : L("تعديل الملف"))
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                ProfileAvatar(profile: QBProfile(id: "preview", name: name, emoji: emoji, color: color, kids: kids), size: 40)
            }
            TextField(L("الاسم"), text: $name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
                .focused($nameFocused)
                .submitLabel(.done)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("profile.name")
                .onChange(of: name) { _, v in
                    if v.count > ProfileBook.nameLimit { name = String(v.prefix(ProfileBook.nameLimit)) }
                }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(AvatarPalette.emojis, id: \.self) { e in
                        Button { emoji = e; Haptics.tick() } label: {
                            Text(verbatim: e).font(.system(size: 22))
                                .frame(width: 40, height: 40)
                                .background(e == emoji ? Color.white.opacity(0.22) : Theme.control, in: Circle())
                        }
                        .buttonStyle(FlatPressStyle(haptic: false))
                    }
                }
            }
            .scrollIndicators(.hidden)
            HStack(spacing: 10) {
                ForEach(0..<AvatarPalette.colors.count, id: \.self) { i in
                    Button { color = i; Haptics.tick() } label: {
                        Circle().fill(AvatarPalette.color(i))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: i == color ? 2 : 0).padding(CGFloat(-3)))
                    }
                    .buttonStyle(FlatPressStyle(haptic: false))
                    .accessibilityIdentifier("profile.color.\(i)")
                }
            }
            if !isMain {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("وضع الأطفال")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(L("محتوى مناسب للعمر، بدون إعدادات أو إضافات"))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3)
                    }
                    Spacer(minLength: 8)
                    QSwitch(on: kids) { kids.toggle() }
                        .accessibilityIdentifier("profile.kids")
                }
                if kids {
                    Segmented(options: KidsRating.allCases, title: { Self.ratingTitle($0) }, selection: $rating, idPrefix: "profile.rating")
                }
            }
            HStack(spacing: 10) {
                if let profile, !isMain, profile.id != profiles.active.id {
                    Button {
                        if confirmDelete {
                            profiles.remove(profile.id)
                            done()
                        } else {
                            withAnimation(Motion.fade) { confirmDelete = true }
                        }
                    } label: {
                        Text(confirmDelete ? L("اضغط مرة ثانية للحذف") : L("حذف"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(confirmDelete ? Color.white : Theme.red)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(confirmDelete ? Theme.red : Theme.control, in: Capsule())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("profile.delete")
                }
                Spacer(minLength: 0)
                Button(action: save) {
                    Text(L("حفظ"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(canSave ? Theme.onAccent : Theme.text3)
                        .padding(.horizontal, 22)
                        .frame(height: 44)
                        .background(canSave ? Theme.accent : Theme.control, in: Capsule())
                }
                .buttonStyle(JellyPressStyle())
                .disabled(!canSave)
                .accessibilityIdentifier("profile.save")
            }
        }
        .onAppear {
            if let p = profile {
                name = p.shownName; emoji = p.emoji; color = p.color; kids = p.kids; rating = p.rating
            } else {
                color = profiles.book.profiles.count % AvatarPalette.colors.count
                emoji = AvatarPalette.emojis[profiles.book.profiles.count % AvatarPalette.emojis.count]
            }
        }
    }

    private func save() {
        nameFocused = false
        if var p = profile {
            p.name = name; p.emoji = emoji; p.color = color; p.kids = kids; p.rating = rating
            profiles.update(p)
        } else {
            profiles.add(name: name, emoji: emoji, color: color, kids: kids, rating: rating)
        }
        Haptics.tick()
        done()
    }

    static func ratingTitle(_ r: KidsRating) -> String {
        switch r {
        case .little: return L("صغار (G)")
        case .kids: return L("أطفال (PG)")
        case .preteen: return L("+12 (PG-13)")
        }
    }
}

// MARK: - Parent PIN

private struct PINSetup: View {
    let done: () -> Void
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var step: Step = .start

    private enum Step: Equatable { case start, verifyOld, new, confirm(String) }

    var body: some View {
        switch step {
        case .start:
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button(action: done) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 32, height: 32)
                            .background(Theme.control, in: Circle())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityLabel(L("رجوع"))
                    .accessibilityIdentifier("profile.back")
                    Text(L("رمز الوالدين")).font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.text)
                    Spacer(minLength: 0)
                }
                Text(L("4 أرقام نطلبها عشان تطلع من ملف الأطفال. لو نسيته، الحل الوحيد تحذف التطبيق وتنزله من جديد، وهذا يمسح كل شيء."))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Button { step = profiles.pinSet ? .verifyOld : .new } label: {
                    Text(profiles.pinSet ? L("تغيير الرمز") : L("تعيين رمز"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(JellyPressStyle())
                .accessibilityIdentifier("profile.pin.set")
                if profiles.pinSet {
                    RemovePINButton(done: done)
                }
            }
        case .verifyOld:
            PINPad(title: L("الرمز الحالي"), mode: .check) { ok in step = ok ? .new : .start }
        case .new:
            PINPad(title: L("رمز جديد"), mode: .enter) { _ in step = .start } entered: { step = .confirm($0) }
        case .confirm(let first):
            PINPad(title: L("أعد كتابة الرمز"), mode: .confirm(first)) { ok in
                if ok { done() } else { step = .new }
            }
        }
    }
}

/// Removing the PIN asks the PIN first (two taps: the button turns into the keypad).
private struct RemovePINButton: View {
    let done: () -> Void
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var asking = false

    var body: some View {
        if asking {
            PINPad(title: L("الرمز الحالي"), mode: .check) { ok in
                if ok { profiles.removePIN(); done() } else { asking = false }
            }
        } else {
            Button { asking = true } label: {
                Text(L("إلغاء الرمز"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Theme.control, in: Capsule())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("profile.pin.remove")
        }
    }
}

/// Four dots and a keypad (Western digits, LTR). Wrong: the dots shake and turn red; five wrong lock it for 30 s,
/// shown in the title itself.
struct PINPad: View {
    enum Mode: Equatable { case check, enter, confirm(String) }

    let title: String
    let mode: Mode
    /// check: right or wrong / cancelled (false). confirm: saved or not.
    let finished: (Bool) -> Void
    var entered: (String) -> Void = { _ in }

    @ObservedObject private var profiles = ProfileManager.shared
    @State private var digits = ""
    @State private var wrong = false
    @State private var shake = 0
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var lockedLeft: Int { mode == .check ? profiles.pinRules.secondsLeft(at: now) : 0 }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button { finished(false) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 32, height: 32)
                        .background(Theme.control, in: Circle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("إلغاء"))
                .accessibilityIdentifier("profile.pin.cancel")
                Spacer(minLength: 0)
            }
            Text(lockedLeft > 0 ? L("انتظر %@ ثانية", "\(lockedLeft)") : (wrong ? L("الرمز غلط") : title))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(wrong || lockedLeft > 0 ? Theme.red : Theme.text)
                .accessibilityIdentifier("profile.pin.title")
            HStack(spacing: 14) {
                ForEach(0..<ParentPIN.length, id: \.self) { i in
                    Circle()
                        .fill(i < digits.count ? (wrong ? Theme.red : Color.white) : Color.white.opacity(0.18))
                        .frame(width: 14, height: 14)
                }
            }
            .modifier(Shake(amount: CGFloat(shake)))
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement()
            .accessibilityValue("\(digits.count)")
            .accessibilityIdentifier("profile.pin.dots")
            keypad
                .environment(\.layoutDirection, .leftToRight)
                .disabled(lockedLeft > 0)
                .opacity(lockedLeft > 0 ? 0.4 : 1)
        }
        .onReceive(tick) { now = $0 }
        .screenID("profile.pin.pad")
    }

    private var keypad: some View {
        let rows: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]]
        return VStack(spacing: 10) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 14) {
                    ForEach(rows[r], id: \.self) { k in key(k) }
                }
            }
        }
    }

    @ViewBuilder
    private func key(_ k: String) -> some View {
        if k.isEmpty {
            Color.clear.frame(width: 64, height: 52)
        } else {
            Button { press(k) } label: {
                Group {
                    if k == "⌫" {
                        Image(systemName: "delete.left").font(.system(size: 18, weight: .semibold))
                    } else {
                        Text(verbatim: k).font(.system(size: 24, weight: .semibold))
                    }
                }
                .foregroundStyle(Theme.text)
                .frame(width: 64, height: 52)
                .background(Theme.control, in: Capsule())
            }
            .buttonStyle(JellyPressStyle())
            .accessibilityLabel(k == "⌫" ? L("حذف") : k)
            .accessibilityIdentifier("profile.pin.key.\(k == "⌫" ? "back" : k)")
        }
    }

    private func press(_ k: String) {
        if wrong { wrong = false; digits = "" }
        if k == "⌫" { digits = String(digits.dropLast()); return }
        digits = ParentPIN.typed(digits + k)
        guard digits.count == ParentPIN.length else { return }
        let pin = digits
        switch mode {
        case .check:
            if profiles.checkPIN(pin) { Haptics.tick(); finished(true) } else { fail() }
        case .enter:
            entered(pin)
        case .confirm(let first):
            if pin == first, profiles.setPIN(pin) { Haptics.tick(); finished(true) } else { fail() }
        }
    }

    private func fail() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        wrong = true
        now = Date()
        withAnimation(.linear(duration: 0.35)) { shake += 1 }
    }
}

private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: CGFloat(8) * sin(amount * .pi * CGFloat(4)), y: 0))
    }
}

// MARK: - Kids gate for pages

enum ProfileGate {
    /// Titles seen in the Kids rows (already filtered by certification): allowed without the genre check.
    @MainActor static var vetted: Set<String> = []

    /// What a Kids profile may open: a title from its certified rows, its own list or history, or a title whose
    /// genres are clearly for children. No people, lists, genres, platforms or regions (they reach anything).
    @MainActor static func allows(_ route: Route) -> Bool {
        let profiles = ProfileManager.shared
        guard profiles.isKids else { return true }
        guard case .title(let item, _) = route else { return false }
        return allows(item)
    }

    @MainActor static func allows(_ item: MediaItem) -> Bool {
        guard ProfileManager.shared.isKids else { return true }
        if vetted.contains(item.id) || KidsGate.allowsByGenre(item) { return true }
        if AppState.current?.library.contains(item) == true { return true }
        return HistoryStore.shared.history.continueWatching().contains { $0.item.id == item.id }
    }
}

/// Shown instead of a page a Kids profile may not open.
struct KidsBlockedView: View {
    var body: some View {
        VStack(spacing: 14) {
            Text(verbatim: "🙈").font(.system(size: 54))
            Text(L("هذا مو مناسب لملف الأطفال"))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
        }
        .padding(CGFloat(30))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("kids.blocked")
    }
}
