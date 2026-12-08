import SwiftUI
import QBKit

// QBB2-25: the downloads page's new parts. Everything is said inside the page (no toasts).

/// Offline, or downloads held (battery / Wi-Fi only): one quiet line at the top of the page.
struct DownloadsBanner: View {
    @ObservedObject private var net = NetPath.shared
    @ObservedObject private var automation = DownloadAutomation.shared

    var body: some View {
        if let c = content {
            HStack(spacing: 10) {
                Image(systemName: c.icon).font(.system(size: 14, weight: .semibold))
                Text(c.text)
                    .font(Typo.secondary())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            .padding(.horizontal, Theme.pad)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(c.id)
        }
    }

    private var content: (icon: String, text: String, id: String)? {
        if !net.online { return ("wifi.slash", L("أنت بدون إنترنت · تقدر تشغّل اللي نزّلته مع ترجماته"), "downloads.offline") }
        switch automation.hold {
        case .some(.battery): return ("battery.25", L("وقّفنا التنزيلات لأن البطارية أقل من 15%، وترجع لحالها إذا شحنت"), "downloads.hold")
        case .some(.cellular): return ("wifi", L("التنزيلات موقوفة لين ترجع على Wi-Fi"), "downloads.hold")
        case .none: return nil
        }
    }
}

/// Wi-Fi only, تنزيل ذكي and the Arabic subtitle: three switches in one card.
struct DownloadSwitches: View {
    @ObservedObject private var prefs = DownloadPrefs.shared

    var body: some View {
        VStack(spacing: 0) {
            line(L("التنزيل على Wi-Fi بس"), L("يوقف على بيانات الجوال ويكمل على Wi-Fi"), on: prefs.wifiOnly, id: "downloads.wifiOnly") {
                prefs.wifiOnly.toggle()
            }
            Divider().overlay(Theme.hairline).padding(.leading, 14)
            line(L("تنزيل ذكي"), L("ينزّل الحلقتين الجايات من المسلسل اللي تتابعه ويحذف اللي خلصتها"), on: prefs.smart, id: "downloads.smart") {
                prefs.smart.toggle()
            }
            Divider().overlay(Theme.hairline).padding(.leading, 14)
            line(L("ترجمة عربية مع كل تنزيل"), L("إذا ما اخترت ترجمة، ننزّل أنسب ترجمة عربية"), on: prefs.autoArabic, id: "downloads.autoArabic") {
                prefs.autoArabic.toggle()
            }
        }
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
        .padding(.horizontal, Theme.pad)
    }

    private func line(_ title: String, _ note: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                Text(note).font(Typo.caption()).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            QSwitch(on: on, action: action)
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// "تحرير المساحة": one tap lists what goes (downloads he finished watching); a second tap in the same place deletes
/// them. Shown only when there is something to free.
struct FreeSpaceButton: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var history = HistoryStore.shared
    @State private var confirming = false

    private var watched: (ids: [String], bytes: Int64) {
        let h = history.history
        return FreeSpace.watched(downloads.list) { key in
            if h.entries.contains(where: { $0.key == key && $0.finished }) { return true }
            if key.kind == .movie, let r = downloads.list.record(for: key) { return h.isWatched(r.item) }
            return false
        }
    }

    var body: some View {
        let w = watched
        if !w.ids.isEmpty {
            HStack(spacing: 8) {
                if confirming {
                    Text(L("نحذف %@ شفتها؟ (%@)", "\(w.ids.count)", ByteSize.text(w.bytes)))
                        .font(Typo.secondary()).foregroundStyle(Theme.text2)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    pill(L("إلغاء"), strong: false) { withAnimation(Motion.fade) { confirming = false } }
                        .accessibilityIdentifier("downloads.freeSpace.cancel")
                    pill(L("احذف"), strong: true) {
                        Haptics.confirm()
                        withAnimation(Motion.open) {
                            for id in w.ids { downloads.remove(id) }
                            confirming = false
                        }
                    }
                    .accessibilityIdentifier("downloads.freeSpace.confirm")
                } else {
                    pill(L("تحرير المساحة · %@", ByteSize.text(w.bytes)), strong: false) {
                        withAnimation(Motion.fade) { confirming = true }
                    }
                    .accessibilityIdentifier("downloads.freeSpace")
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, Theme.pad)
            .transition(.opacity)
        }
    }

    private func pill(_ text: String, strong: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Text(text)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(strong ? Color.white : Theme.text)
                .monospacedDigit()
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(strong ? Theme.red : Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }
}
