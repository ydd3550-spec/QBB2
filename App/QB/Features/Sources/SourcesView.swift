import SwiftUI
import QBKit

/// المصادر: the add-ons he adds himself by link. Add, list, turn on or off, remove. The app ships none.
struct SourcesScreen: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var store: AddonsStore
    @State private var text = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var shakes = 0
    @State private var justAdded = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("المصادر"))
                            .font(Typo.largeTitle())
                            .foregroundStyle(Theme.text)
                        Text(L("أضف إضافة تشغيل برابطها، والتطبيق يختار لك أفضل مصدر بلغة العمل الأصلية."))
                            .font(Typo.secondary())
                            .foregroundStyle(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Theme.pad)
                    addCard
                    if store.items.isEmpty {
                        emptyState
                    } else {
                        listSection
                    }
                    Color.clear.frame(height: 24)
                }
                .padding(.top, 64)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            header
        }
        .animation(Motion.reduceMotion ? Motion.fade : Motion.snappy, value: store.items)
        .screenID("sources.screen")
    }

    // MARK: header (back chevron, solid black so nothing scrolls under the clock)

    private var header: some View {
        HStack {
            CircleButton(icon: "chevron.backward", size: 36) { close() }
                .accessibilityLabel(L("رجوع"))
                .accessibilityIdentifier("sources.back")
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .background(Theme.bg.ignoresSafeArea(edges: .top))
    }

    private func close() {
        fieldFocused = false
        app.showSources = false
    }

    // MARK: add by link

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                TextField("", text: $text, prompt: Text(L("الصق رابط الإضافة")).foregroundColor(Theme.text3))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($fieldFocused)
                    .onSubmit { add() }
                    .accessibilityIdentifier("sources.field")
                if !text.isEmpty {
                    Button { text = ""; errorText = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.text3)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityLabel(L("مسح"))
                    .accessibilityIdentifier("sources.clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(fieldFocused ? Theme.hairlineStrong : Theme.hairline, lineWidth: 0.5))
            .environment(\.layoutDirection, .leftToRight)
            .shake(shakes)

            if let errorText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                    Text(errorText).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.text2)
                .transition(.opacity)
                .accessibilityIdentifier("sources.error")
            }

            addButton
        }
        .padding(16)
        .background(Theme.layer1, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
        .animation(Motion.fade, value: errorText)
    }

    /// Answers inside itself: a spinner while it reads the link, a checkmark when added, a shake when it fails.
    private var addButton: some View {
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        return Button { add() } label: {
            ZStack {
                if busy {
                    ProgressView().tint(.black)
                } else if justAdded {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    Text(L("أضف")).font(Typo.button())
                }
            }
            .foregroundStyle(Color.black)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color.white.opacity(empty && !justAdded ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .animation(Motion.snappy, value: busy)
            .animation(Motion.snappy, value: justAdded)
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .accessibilityLabel(L("أضف"))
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
        errorText = nil
        Task {
            do {
                try await store.install(link)
                Haptics.success()
                busy = false
                text = ""
                fieldFocused = false
                justAdded = true
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                justAdded = false
            } catch {
                Haptics.error()
                busy = false
                errorText = AddonsStore.message(error)
                shakes += 1
            }
        }
    }

    // MARK: empty

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 56, height: 56)
                .background(Color.white.opacity(0.12), in: Circle())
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
                .foregroundStyle(Color.black)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressStyle())
            .padding(.top, 4)
            .accessibilityIdentifier("sources.emptyAdd")
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
        .screenID("sources.empty")
    }

    // MARK: list

    private var listSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            Text(L("مصادرك"))
                .font(Typo.section())
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.pad)
            VStack(spacing: 0) {
                ForEach(Array(store.items.enumerated()), id: \.element.id) { i, addon in
                    if i > 0 { Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 66) }
                    AddonRow(addon: addon, index: i,
                             toggle: { on in store.setEnabled(addon.id, on) },
                             remove: { store.remove(addon.id) })
                }
            }
            .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .padding(.horizontal, Theme.pad)
            Text(L("التطبيق يجرّب المصادر المفعّلة ويختار الأنسب بلغة العمل الأصلية."))
                .font(Typo.caption())
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, Theme.pad)
        }
    }
}

/// One add-on: first letter mark, name, version and description, an on/off switch, and remove (asks inside itself).
private struct AddonRow: View {
    let addon: InstalledAddon
    let index: Int
    let toggle: (Bool) -> Void
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 12) {
            Text(String(addon.manifest.name.prefix(1)).uppercased())
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(addon.enabled ? Color.black : Theme.text2)
                .frame(width: 40, height: 40)
                .background(addon.enabled ? Color.white : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    withAnimation(Motion.snappy) { confirming = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        withAnimation(Motion.snappy) { confirming = false }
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
            .buttonStyle(FlatPressStyle())
            .accessibilityLabel(confirming ? L("تأكيد الحذف") : L("حذف"))
            .accessibilityIdentifier("sources.remove.\(index)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sources.row.\(index)")
    }

    private var detail: String {
        let v = addon.manifest.version.isEmpty ? "" : "v\(addon.manifest.version)"
        let d = addon.manifest.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = addon.manifestURL.host ?? ""
        return [v, d.isEmpty ? host : d].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// On/off switch in black and white: on = white track with a black knob, off = grey track with a white knob.
struct QSwitch: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule()
                    .fill(on ? Color.white : Color.white.opacity(0.18))
                    .frame(width: 48, height: 28)
                Circle()
                    .fill(on ? Color.black : Color.white)
                    .frame(width: 22, height: 22)
                    .padding(3)
            }
            .environment(\.layoutDirection, .leftToRight)
            .animation(Motion.reduceMotion ? Motion.fade : Motion.snappy, value: on)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityLabel(L("تشغيل المصدر"))
        .accessibilityValue(on ? "on" : "off")
    }
}
