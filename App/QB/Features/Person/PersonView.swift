import SwiftUI
import QBKit

/// A person: portrait, name, facts, biography (Arabic, else English laid out left-to-right), photos, known for.
struct PersonView: View {
    let id: Int
    let name: String
    let profilePath: String?
    @EnvironmentObject private var app: AppState
    @State private var person: PersonDetails?
    @State private var error: String?
    @State private var bioExpanded = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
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
                .padding(.top, 16)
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
        HStack(alignment: .bottom, spacing: 16) {
            Button {
                let photos = person?.photos ?? []
                if !photos.isEmpty { app.gallery = GalleryRequest(images: photos, start: 0, kind: .profile, title: name) }
            } label: {
                RemoteImage(path: person?.profilePath ?? profilePath, kind: .profile, width: 128, height: 192)
                    .frame(width: 128, height: 192)
                    .background(Theme.cardHigh)
                    .overlay {
                        if (person?.profilePath ?? profilePath) == nil {
                            Image(systemName: "person.fill").font(.system(size: 40)).foregroundStyle(Theme.text3)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.6), radius: 16, x: 0, y: 10)
            }
            .buttonStyle(CardPressStyle())
            .accessibilityIdentifier("person.photo")
            VStack(alignment: .leading, spacing: 8) {
                Text(person?.name ?? name).font(.system(size: 26, weight: .heavy)).foregroundStyle(.white).lineLimit(3)
                if let d = person?.department {
                    InfoChip(text: d == "Acting" ? L("تمثيل") : (d == "Directing" ? L("إخراج") : d), strong: true)
                }
                if let b = Format.longDate(person?.birthday) {
                    Text(b).font(Typo.secondary()).foregroundStyle(Theme.text2)
                }
                if let place = person?.placeOfBirth {
                    // The right-to-left mark keeps the Arabic order when a part stays in English ("Concord").
                    Text(L10n.language == .arabic ? "\u{200F}" + PlaceName.arabic(place) : place)
                        .font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pad)
    }

    @ViewBuilder
    private func bio(_ p: PersonDetails) -> some View {
        if !p.biography.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: L("نبذة"))
                VStack(alignment: .leading, spacing: 8) {
                    Text(Format.digits(p.biography))
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(Theme.text)
                        .lineLimit(bioExpanded ? nil : 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textDirection(p.biographyLanguage)
                        .fixedSize(horizontal: false, vertical: true)
                    if p.biography.count > 240 {
                        Button {
                            withAnimation(Motion.open) { bioExpanded.toggle() }
                        } label: {
                            Text(bioExpanded ? L("أقل") : L("المزيد")).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                .frame(height: 32)
                        }
                        .buttonStyle(FlatPressStyle())
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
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
                                app.gallery = GalleryRequest(images: p.photos, start: i, kind: .profile, title: p.name)
                            } label: {
                                RemoteImage(path: img.path, kind: .profile, width: 96, height: 144)
                                    .frame(width: 96, height: 144)
                                    .background(Theme.placeholder)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                            }
                            .buttonStyle(CardPressStyle())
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
        let list = p.credits.filter { $0.posterPath != nil }
        if !list.isEmpty {
            let col = floor((w - Theme.pad * 2 - 16) / 3)
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("اشتهر بـ"))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        CardLink(item: item, source: "person|\(item.id)", identifier: "person.credit.\(i)") {
                            PosterCard(item: item, width: col)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
    }
}
