import SwiftUI
import QBKit

/// Pick the file to download (item 11): the sources of this film or episode from his add-ons, grouped 4K, 1080p,
/// 720p, lower, each row with quality, size, sound language and add-on, the best one marked. Nothing is downloaded
/// until he picks.
struct DownloadPicker: View {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let episodeName: String?
    let onDone: () -> Void
    @EnvironmentObject private var app: AppState
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @State private var rows: [SourceRow]?
    @State private var only4K = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("اختر ملف التنزيل")).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                    if let s = season, let e = episode {
                        Text(L("الموسم %@ · الحلقة %@", "\(s)", "\(e)")).font(Typo.secondary()).foregroundStyle(Theme.text2)
                    }
                }
                Spacer()
                Button {
                    Haptics.tick()
                    withAnimation(Motion.fade) { only4K.toggle() }
                } label: {
                    Text(L("4K فقط"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(only4K ? Color.black : Color.white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(only4K ? Color.white : Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                CircleButton(icon: "xmark", size: 32) { onDone() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("download.pickerClose")
            }
            .padding(.horizontal, Theme.pad)
            .padding(.top, 20)
            .padding(.bottom, 12)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    if let rows {
                        let groups = SourceList.groups(only4K ? rows.filter { $0.tier == .uhd } : rows, profile: prefs.data)
                        if groups.isEmpty {
                            Text(rows.isEmpty ? L("لا توجد مصادر لهذا العنوان في إضافاتك") : L("ما فيه مصدر 4K لهذا العنوان"))
                                .font(Typo.secondary())
                                .foregroundStyle(Theme.text2)
                                .padding(.top, 12)
                                .accessibilityIdentifier("download.none")
                        }
                        ForEach(Array(groups.enumerated()), id: \.element.id) { k, g in
                            Text(g.tier.label ?? L("أقل"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.text3)
                                .padding(.top, 8)
                            ForEach(Array(g.rows.enumerated()), id: \.element.id) { j, r in
                                row(r).accessibilityIdentifier("download.source.\(k).\(j)")
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            RingSpinner(size: 20)
                            Text(L("جارٍ البحث...")).font(Typo.secondary()).foregroundStyle(Theme.text2)
                        }
                        .padding(.top, 12)
                    }
                }
                .padding(.horizontal, Theme.pad)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
        .task {
            rows = await DownloadManager.sources(item: item, season: season, episode: episode, addons: app.addons.enabled, tmdb: app.tmdb)
        }
        .screenID("download.picker")
    }

    private func audioText(_ r: SourceRow) -> String? {
        switch SourceAudio.of(r, original: item.originalLanguage) {
        case .original: return L("الصوت الأصلي")
        case .dub(let code): return L("مدبلج %@", PlayerController.languageName(code) ?? code.uppercased())
        case .multi: return L("عدة أصوات")
        case .unknown: return nil
        }
    }

    private func row(_ r: SourceRow) -> some View {
        let parts = [r.size.map { ByteSize.text($0) }, audioText(r), r.addonName].compactMap { $0 }
        return Button {
            Haptics.confirm()
            DownloadManager.shared.start(item: item, season: season, episode: episode, episodeName: episodeName, row: r)
            onDone()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(r.qualityLabel ?? L("جودة غير معروفة")).font(.system(size: 15, weight: .bold))
                        if r.best {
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
}
