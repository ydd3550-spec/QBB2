import SwiftUI
import QBKit

/// A person (QBB2-17, TryBox look): × at the top, a card with the portrait, name, a red role, birth date and place;
/// السيرة الذاتية in its own card with a red المزيد; the photos; اشتهر بـ as a 3-column grid with a count, each poster
/// with its title, rating and year (a title without art shows its name and year on a dark card).
struct PersonView: View {
    let id: Int
    let name: String
    let profilePath: String?
    @EnvironmentObject private var app: AppState
    @State private var person: PersonDetails?
    @State private var error: String?
    @State private var bioExpanded = false
    @Environment(\.closeCard) private var closeCard

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        CircleButton(icon: "xmark", size: 32, solid: true) { closeCard() }
                            .accessibilityLabel(L("إغلاق"))
                            .accessibilityIdentifier("person.close")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    header
                    if let p = person {
                        bio(p)
                        photos(p)
                        credits(p, w: w)
                    } else if let error {
                        ErrorRetry(message: error) { Task { await load() } }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBox(height: 12, radius: 4)
                            SkeletonBox(height: 12, radius: 4)
                            SkeletonBox(width: 180, height: 12, radius: 4)
                        }
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(.horizontal, Theme.pad)
                    }
                    TabBarSpacer()
                }
                .padding(.top, 10)
                .animation(Motion.reveal, value: person == nil)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .screenID("person")
    }

    private func load() async {
        if person == nil, let c = app.tmdb.cachedPerson(id) { person = c }
        do {
            let p = try await app.tmdb.person(id, maxAge: Services.Age.details)
            if p != person { withAnimation(Motion.fade) { person = p } }
            error = nil
        } catch {
            if person == nil { self.error = Services.message(error) }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Button {
                let photos = person?.photos ?? []
                if !photos.isEmpty { app.gallery = GalleryRequest(images: photos, start: 0, kind: .profile, title: name) }
            } label: {
                RemoteImage(path: person?.profilePath ?? profilePath, kind: .profile, width: 92, height: 120)
                    .frame(width: 92, height: 120)
                    .background(Theme.cardHigh)
                    .overlay {
                        if (person?.profilePath ?? profilePath) == nil {
                            Image(systemName: "person.fill").font(.system(size: 32)).foregroundStyle(Theme.text3)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityIdentifier("person.photo")
            VStack(alignment: .leading, spacing: 6) {
                Text(person?.name ?? name).font(.system(size: 22, weight: .heavy)).foregroundStyle(.white).lineLimit(3)
                if let d = person?.department {
                    Text(d == "Acting" ? L("تمثيل") : (d == "Directing" ? L("إخراج") : d))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.red)
                }
                if let b = Format.longDate(person?.birthday) {
                    Label { Text(b) } icon: { Image(systemName: "calendar") }
                        .font(Typo.secondary()).foregroundStyle(Theme.text2)
                }
                if let place = person?.placeOfBirth {
                    // The right-to-left mark keeps the Arabic order when a part stays in English ("Concord").
                    Label {
                        Text(L10n.language == .arabic ? "\u{200F}" + PlaceName.arabic(place) : place).lineLimit(2)
                    } icon: { Image(systemName: "mappin.and.ellipse") }
                        .font(Typo.secondary()).foregroundStyle(Theme.text2)
                }
                if person == nil && error == nil {
                    SkeletonBox(width: 120, height: 12, radius: 4)
                    SkeletonBox(width: 90, height: 12, radius: 4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
        .padding(.horizontal, Theme.pad)
    }

    @ViewBuilder
    private func bio(_ p: PersonDetails) -> some View {
        if !p.biography.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("السيرة الذاتية")).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 8) {
                    // QBB2-11 item 6: a translate button under the biography when it is in another language.
                    let bioText = Format.digits(p.biography)
                    TranslatableParagraph(text: bioText, lineLimit: bioExpanded ? nil : 5, hasAccessory: p.biography.count > 240) {
                        if p.biography.count > 240 {
                            Button {
                                withAnimation(Motion.open) { bioExpanded.toggle() }
                            } label: {
                                Text(bioExpanded ? L("أقل") : L("المزيد")).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.red)
                                    .frame(height: 32)
                            }
                            .buttonStyle(FlatPressStyle())
                        }
                    }
                    .id(bioText)
                }
            }
            .padding(14)
            .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            .padding(.horizontal, Theme.pad)
            .riseIn(1)
        }
    }

    @ViewBuilder
    private func photos(_ p: PersonDetails) -> some View {
        if p.photos.count > 1 {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("ألبوم"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(Array(p.photos.enumerated()), id: \.element.id) { i, img in
                            Button {
                                Haptics.press()
                                app.gallery = GalleryRequest(images: p.photos, start: i, kind: .profile, title: p.name)
                            } label: {
                                RemoteImage(path: img.path, kind: .profile, width: 96, height: 144)
                                    .frame(width: 96, height: 144)
                                    .background(Theme.placeholder)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                            }
                            .buttonStyle(CardPressStyle(haptic: false))
                            .accessibilityIdentifier("person.photo.\(i)")
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .frame(height: 144)
            }
        }
    }

    @ViewBuilder
    private func credits(_ p: PersonDetails, w: CGFloat) -> some View {
        // TryBox shows every title, also those without art (their name and year on a dark card).
        let list = p.credits
        if !list.isEmpty {
            let col = floor((w - Theme.pad * 2 - 16) / 3)
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("اشتهر بـ"), count: list.count)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 14) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        CardLink(item: item, source: "person|\(item.id)", identifier: "person.credit.\(i)") {
                            VStack(alignment: .leading, spacing: 4) {
                                PosterCard(item: item, width: col)
                                Text(item.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                HStack(spacing: 4) {
                                    if let r = item.ratingText {
                                        Text(r).foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.2))
                                    }
                                    if item.ratingText != nil, item.year != nil { Text(verbatim: "·").foregroundStyle(Theme.text3) }
                                    if let y = item.year { Text(y).foregroundStyle(Theme.text3) }
                                }
                                .font(.system(size: 11, weight: .bold))
                                .environment(\.layoutDirection, .leftToRight)
                            }
                            .frame(width: col, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
    }
}
