import SwiftUI
import QBKit

// QBB2-30: "قارن" in the sources list (a light version of roadmap item 97). The chosen sources side by side, from
// what is already known about each one (its name, its size, the quick check's type): quality, HDR / Dolby Vision,
// sound (Atmos / 5.1), size, and whether the HDR is real here (AVPlayer) or turns into SDR (VLC). No video is read.

struct SourceCompareSheet: View {
    let rows: [SourceRow]
    let types: [URL: String]
    let hdrEligible: Bool
    let onClose: () -> Void

    private var facts: [SourceFacts] { rows.map { SourceFacts.of($0, contentType: types[$0.url], hdrEligible: hdrEligible) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("مقارنة المصادر"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                PlayerRoundButton(icon: "xmark", size: 30, label: L("إغلاق")) { onClose() }
                    .frame(width: 32, height: 32)
                    .accessibilityIdentifier("compare.close")
            }
            ScrollView(.vertical) {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { _, r in
                            Text(r.addonName)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                        }
                    }
                    line(L("الجودة"), id: "quality") { f in f.quality ?? L("غير معروفة") }
                    line("HDR / DV", id: "hdr") { f in f.range.shortTag ?? "SDR" }
                    line(L("الصوت"), id: "audio") { f in sound(f.sound) }
                    line(L("الحجم"), id: "size") { f in f.size.map { ByteSize.text($0) } ?? "—" }
                    line(L("المشغل"), id: "engine") { f in f.engine == .native ? "AVPlayer" : "VLC" }
                    line(L("الصورة"), id: "result") { f in outcome(f.outcome) }
                }
                .padding(.vertical, 4)
                Text(L("HDR والصوت هنا حسب اسم المصدر. وقت التشغيل يطلع لك فوق وش الملف فعلاً."))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            .scrollIndicators(.never)
        }
        .padding(18)
        .screenID("player.compare")
    }

    private func line(_ title: String, id: String, _ value: @escaping (SourceFacts) -> String) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
            ForEach(Array(facts.enumerated()), id: \.offset) { i, f in
                Text(value(f))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("compare.\(i).\(id)")
            }
        }
    }

    private func sound(_ s: NameFormat.Sound?) -> String {
        switch s {
        case .atmos: return "Atmos"
        case .ch71: return "7.1"
        case .ch51: return "5.1"
        case .none: return "—"
        }
    }

    private func outcome(_ o: SourceFacts.Outcome) -> String {
        switch o {
        case .realHDR: return L("يشتغل HDR فعلي")
        case .toSDR: return L("يتحول SDR")
        case .noHDRScreen: return L("شاشتك ما تعرض HDR الحين")
        case .sdr: return L("عادي (SDR)")
        }
    }
}
