import SwiftUI

/// One small sheet: language and version. No advanced options.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L("الإعدادات")).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                CircleButton(icon: "xmark", size: 32) { dismiss() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("settings.close")
            }
            .padding(.top, 8)

            VStack(spacing: 0) {
                row(icon: "globe", title: L("اللغة")) {
                    Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: $app.language, idPrefix: "settings.lang")
                        .frame(width: 190)
                }
                Divider().overlay(Theme.hairline).padding(.leading, 64)
                row(icon: "info.circle", title: L("الإصدار")) {
                    Text(Services.version)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Theme.control, in: Capsule())
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))

            HStack(spacing: 6) {
                Image("Logo").resizable().interpolation(.high).scaledToFit().frame(width: 16, height: 16)
                Text(L("بيانات الأعمال من TMDB")).font(Typo.caption()).foregroundStyle(Theme.text3)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 12)
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationBackground(Theme.bg)
        .environment(\.layoutDirection, app.language.direction)
        .screenID("settings.sheet")
    }

    private func row<Trailing: View>(icon: String, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.12), in: Circle())
            Text(title).font(Typo.rowTitle()).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
    }
}
