import SwiftUI
import QBKit

// QBB2-25: the downloads page's new parts. Everything is said inside the page (no toasts).

/// Offline, or downloads held (low battery): one quiet line at the top of the page.
struct DownloadsBanner: View {
    @ObservedObject private var net = NetPath.shared
    @ObservedObject private var automation = DownloadAutomation.shared

    var body: some View {
        if let c = content {
            HStack(spacing: 10) {
                Image(systemName: c.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(c.text)
                    .readingFont(13, weight: .medium, relativeTo: .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            // Stage 2: a small glass group.
            .groupSurface(Theme.Radius.m)
            .padding(.horizontal, Theme.pad)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(c.id)
        }
    }

    private var content: (icon: String, text: String, id: String)? {
        if !net.online { return ("wifi.slash", L("بدون نت · تنزيلاتك تشتغل"), "downloads.offline") }
        switch automation.hold {
        case .some(.battery): return ("battery.25", L("التنزيل موقف: البطارية أقل من 15%"), "downloads.hold")
        // QBB2-49: Wi-Fi only is gone, so a cellular hold never happens.
        case .some(.cellular), .none: return nil
        }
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
                        .readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    pill(L("إلغاء"), kind: .quiet) { withAnimation(Motion.fade) { confirming = false } }
                        .accessibilityIdentifier("downloads.freeSpace.cancel")
                    // Deleting files: the one destructive pill keeps the brand red.
                    pill(L("احذف"), kind: .destructive) {
                        Haptics.confirm()
                        withAnimation(Motion.open) {
                            for id in w.ids { downloads.remove(id) }
                            confirming = false
                        }
                    }
                    .accessibilityIdentifier("downloads.freeSpace.confirm")
                } else {
                    pill(L("تحرير المساحة · %@", ByteSize.text(w.bytes)), kind: .accent, icon: "sparkles") {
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

    /// Stage 2: the accent pill for the offer, a quiet one for cancel, the brand red only for the delete.
    private func pill(_ text: String, kind: PillButtonFace.Kind, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(text)
                    .font(AppFont.font(13, .bold))
                    .monospacedDigit()
            }
            .foregroundStyle(PillButtonFace.foreground(kind))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(PillButtonFace(kind: kind, height: 34))
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }
}
