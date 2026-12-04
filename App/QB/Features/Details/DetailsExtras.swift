import SwiftUI
import QBKit

// QBB2-9: beside Play on a title's page, two square glass buttons of the same height that answer inside
// themselves (no toast, nothing written): شاهدته (mark as watched) and تنزيل (save for offline).

/// شاهدته: an empty check that turns into a white square with a black check (like صندوقي), and back.
struct WatchedButton: View {
    let watched: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.confirm()
            action()
        } label: {
            Image(systemName: watched ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 19, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(watched ? Color.black : Color.white)
                .frame(width: 48, height: 48)
                .background {
                    ZStack {
                        SiteGlass(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white).opacity(watched ? 1 : 0)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .animation(Motion.reduceMotion ? Motion.fade : Motion.snappy, value: watched)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(watched ? L("شاهدته") : L("علّمه كمُشاهد"))
        .accessibilityValue(watched ? "watched" : "none")
    }
}

/// تنزيل: an arrow; while it saves, a thin white ring fills around it inside the same square; when saved, a
/// check. A title with no link that can be saved makes it shake gently (nothing written).
struct DownloadButton: View {
    let record: DownloadList.Record?
    let shakes: Int
    let action: () -> Void

    private var state: DownloadList.State? { record?.state }

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            ZStack {
                switch state {
                case .some(.done):
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .transition(.opacity)
                case .some(.finding), .some(.downloading):
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
                        if state == .finding {
                            RingSpinner(size: 22)
                        } else {
                            Circle()
                                .trim(from: 0, to: max(0.02, record?.fraction ?? 0))
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.linear(duration: 0.5), value: record?.fraction ?? 0)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .transition(.opacity)
                default:
                    Image(systemName: "arrow.down")
                        .font(.system(size: 16, weight: .bold))
                        .transition(.opacity)
                }
            }
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .siteGlass(12)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .animation(Motion.fade, value: state)
        }
        .buttonStyle(PressStyle(haptic: false))
        .shake(shakes)
        .accessibilityLabel(L("تنزيل"))
        .accessibilityValue(value)
    }

    private var value: String {
        switch state {
        case .some(.done): return "done"
        case .some(.downloading): return "downloading"
        case .some(.finding): return "finding"
        case .some(.stopped): return "stopped"
        case .none: return "none"
        }
    }
}
