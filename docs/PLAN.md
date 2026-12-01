# QBB2: clean rewrite plan

Repo: ydd3550-spec/QBB2 (private, fresh history; the old repo ydd3550-spec/QB is not touched).
App: display name QBB2, bundle id com.y.qbb2 (installs beside the old QB app), product QB.app.
Local clone: work/qb/QBB2. Design spec: work/qb/ref/DESIGN.md + TryBox refs in work/qb/ref/.

## Rules for every phase

1. No advanced options at all. No expert or "متقدم" screens, no power-user toggles, no API-key fields, no paid or VIP items.
2. Smart behavior is invisible: the app decides (cache, prefetch, best source) instead of asking.
3. Light and fast: cached first, then network; lazy rows; images downsampled to the exact display size; no blur tricks, no heavy animation.
4. Black page, white text, red #E50914 accent. No green, no blue. Main text pure white, secondary white 80%, never under 11pt.
5. Premium finish: crisp type hierarchy, generous spacing, fine 0.5pt borders and soft shadows for depth, short ease-out fades (0.15-0.25s), springs only for moving surfaces, press scale 0.97.
6. Every option in one place only. A back chevron inside any sub-page.
7. Every Arabic string has an English entry (scripts/gen-strings.py fails the build otherwise).
8. Portrait UI everywhere; the player is landscape only.
9. Minimal dependencies: MobileVLCKit only (already in the Podfile from phase 1 so the build never changes). Nothing else.
10. Learn from work/qb/audit: never repeat the old bugs listed below.

## Architecture (SwiftUI, small modules)

- Packages/QBKit (pure Swift, tested on Linux and CI):
  - Models (MediaItem, MediaDetails, Season, Episode, CastMember, Platform)
  - TMDBClient: one request path, cache key without the API key, in-flight de-duplication, cache-first `cached…` reads plus `load(maxAge:)` network refresh that falls back to stale data offline.
  - ResponseCache: memory (LRU) + disk (Caches/tmdb), timestamped entries.
  - TextPicker: best Arabic overview/title (ar-SA, then any ar, then en-US, then any en, then original), with the language returned so English text is laid out left-to-right.
  - TMDBImage: picks the smallest TMDB size that covers the display pixels (crisp, never oversized).
- App/QB:
  - App: QBApp, AppState (language, tab, services), RootView (tabs kept alive for instant switching), orientation lock (portrait; player will unlock landscape).
  - Design: Theme tokens, Motion, buttons, pills, cards, skeletons, empty and error states, floating tab bar.
  - Core: ImagePipeline (memory cache + URLCache disk, ImageIO downsampling off the main thread, de-duplicated loads, low-priority prefetch), LibraryStore (My Box), SearchHistory, TitleIndex (instant local suggestions), L10n.
  - Features: Home, Details, Search, Browse (genre and platform grids), My Box, Downloads, Settings.
- Phase 2 adds: Addons (Stremio-style manifest/catalog/stream/subtitles over HTTP JSON, pure Swift), Player (VLCKit), Subtitles, Downloads.

## Motion module (Design/Motion.swift), used by every phase

Recreated natively in SwiftUI (no web code shipped) from:
- transitions.dev (Jakub Antalik) token scale: stagger 40ms, micro 80ms, quick 150ms, fast 250ms, medium 350ms, slow 400ms, very slow 500ms; curve smooth-out cubic-bezier(0.22, 1, 0.36, 1); scales 0.96 modal, 0.97 press/toast.
- ScreenBench (MIT, work/qb/design-skills/screenbench): expo-out cubic-bezier(.16,1,.3,1) for reveals, back-out spring cubic-bezier(.34,1.56,.64,1) ~0.54s only for tiny morphs (toast pop), dark card shadow (0 14 32 -16 at 60%), dark surfaces and hairlines close to ours.

Pieces: PressStyle (buttons, scale 0.97), CardPressStyle (cards, scale 0.96 + slight darken), .modal and .toast transitions (open slower than close), riseIn(index) for staggered first appearance (12pt rise, 40ms stagger), tab and segment pills slide with the "fast" curve, skeleton to content cross-fade (400ms), hero slide cross-fade (500ms).
Rules: no blur (we skip the blur parts of both libraries), only opacity + small offset/scale, Reduce Motion turns movement into a plain short fade. Phase 2 player controls and sheets reuse the same tokens.

## Feature checklist (from the old app, so nothing is lost)

Home
- [x] P1 Pills: أفلام, مسلسلات, عربي, التصنيفات ▾ (genres + platforms menu)
- [x] P1 Full-bleed rotating hero (backdrop, logo art, genres, rating, تشغيل + صندوقي)
- [x] P1 Top 10 today with big numbers
- [x] P1 Platforms on Home with real logos; platform pages show movies and series
- [x] P1 Movies, Series, Arabic feeds with many rows (genres, regions: Gulf, Egyptian, Syrian, Turkish, Korean, anime, Indian)
- [x] P1 Header hides on scroll down, returns at the top
- [ ] P2 Continue watching row (wide cards, progress bar, remaining time, remove from list); hidden while empty
- [ ] P2 Addon catalogs as extra rows

Details
- [x] P1 Backdrop header, logo/title, year, rating, runtime or seasons, genres
- [x] P1 Arabic story with smart fallback (never empty when any translation exists)
- [x] P1 Trailer (YouTube), add to My Box, share
- [x] P1 Seasons and episodes (stills, Arabic episode stories with English fill-in)
- [x] P1 Cast row, director/creator, similar titles
- [ ] P2 Play / resume (متابعة م:ح), sources list from addons, download button, last source memory

Search
- [x] P1 Debounced search (300ms), cancel stale requests, cached results
- [x] P1 Instant local suggestions while typing, recent searches, suggested titles
- [x] P1 Filter الكل / أفلام / مسلسلات

My Box
- [x] P1 قائمتك (watchlist) with الكل/أفلام/مسلسلات
- [ ] P2 متابعة المشاهدة, شاهدته مؤخرًا, sort and search, mark watched
- [ ] P3 مقترح لك

Downloads
- [x] P1 Empty state
- [ ] P2 Download movies and episodes, progress, offline playback, delete

Settings (one small sheet)
- [x] P1 Language العربية / English, version
- [ ] P2 My addons (install by link, enable/disable, remove), video filters (quality, size), subtitle languages
- [ ] P3 Watch history import (see below), clear history

Player (phase 2, VLCKit for everything)
- [ ] Landscape only, TryBox controls: back, title + م/ح, ±10 s, play/pause, scrubber (white played part, mono times), bottom pills (settings, audio and subtitles, quality, episodes), lock
- [ ] Sheets beside the back button in landscape (~350pt, #2A2A2A), back chevron in sub-pages
- [ ] Subtitles: addon subtitles, Arabic first, style (size, color, edge, background, position), offset, auto sync, never under the controls
- [ ] Audio track and audio delay
- [ ] Next episode card, mini player with working X, Picture in Picture if VLC allows, AirPlay, Now Playing, brightness/volume
- [ ] Resume where you stopped, remember last source and subtitle per title

## Smart behaviors (no settings)

Phase 1 (done now)
- Instant cached launch: every row and the hero show the last saved data at once, then refresh quietly.
- Lazy rows: a row loads only when it comes near the screen, and the next row's data is fetched right after.
- Visible-first images: only on-screen cards load; a few upcoming posters prefetch at low priority; images are downsampled to the exact display size.
- Details opens instantly from the card's data while the full page loads; the hero's first title is prefetched.
- Search: 300ms debounce, stale requests cancelled, instant local suggestions from titles already seen, recent searches.
- Remembers the last tab and the last Home pill.
- Offline: cached data is shown instead of an error.
- Arabic story fallback chain; English stories show left-to-right.

Phase 2
- Auto-pick the best source and quality (cached sources first, preferred language, size and quality rules, fastest responding addon).
- Remember last position, last source, last subtitle and audio language per title.
- Prefetch sources when Details opens, prefetch the next episode near the end.
- Auto subtitle sync once when the subtitle release differs from the stream.

Phase 3
- مقترح لك from watch history; smart Home ordering by what he watches.

## Player improvements planned for phase 2 (from audits 1-4 and 6)

- VLC drawable sized to the real video rect, letterbox bars pure black (no stale-buffer pixel strips).
- Pause is a plain pause: never re-seek on pause (the paused frame must not jump).
- Notification Center / Control Center: never rebuild or restart the video output; keep the last frame until live frames return.
- One recovery owner, no watchdogs toggling audio/video tracks, no zero-tolerance seeks on return.
- Never read the stream a second time during playback for subtitle sync unless the user taps sync.
- Seek bar never empties (known duration is never treated as live).
- Subtitles always above the scrubber and pills; errors shown as a red row inside the sheet, not floating.
- Solid grey player chrome, full-opacity transport, white played part of the scrubber.

## Watch history import (phase 3)

Reference: work/qb/ref/v2/import-reference.jpeg ("استيراد", choose the service to import your watch history from).
- One screen: dark rounded rows with service logo, name, one-line Arabic subtitle, chevron.
- Services: Trakt (account sign-in through its public API), IMDb and Letterboxd (their CSV export file), TV Time, Muvy, Suite TV, Sofa Time, Bingers, Refract, Movie Paradise (their export file where the service offers one).
- Flow: pick service, pick the file (or sign in for Trakt), show how many titles were matched, done. Titles go to سجل المشاهدة and قائمتك. No advanced options.

## Phases

1. Now: skeleton, design system, tab bar, Home (all, movies, series, Arabic feeds; hero; Top 10; platforms), Details, Search, Browse grids, My Box watchlist, empty Downloads, Settings sheet, QBKit unit tests, CI build.
2. Playback: addons, sources, VLC player, subtitles, continue watching, downloads.
3. Extras: history import, recommendations, history screen, polish pass from his phone screenshots.

## Known bugs of the old app to never repeat (Home and screens, audits 5 and 7)

- Home waiting on add-on setup or the core before showing anything (stuck grey skeletons).
- Image queue starving visible posters; hidden pages loading images.
- Hundreds of TMDB requests at launch.
- Settings rows smaller than the spec, grey chevrons, system List/Form styling, untranslated strings, dead buttons and duplicate entry points.
