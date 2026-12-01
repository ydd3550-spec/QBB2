# QBB2: clean rewrite plan

Repo: ydd3550-spec/QBB2 (private, fresh history; the old repo ydd3550-spec/QB is not touched).
App: display name QBB2, bundle id com.y.qbb2 (installs beside the old QB app), product QB.app.
Local clone: work/qb/QBB2. Design spec: work/qb/ref/DESIGN.md + TryBox refs in work/qb/ref/.

## Rules for every phase

1. No advanced options at all. No expert or "متقدم" screens, no power-user toggles, no API-key fields, no paid or VIP items.
2. Smart behavior is invisible: the app decides (cache, prefetch, best source) instead of asking.
3. Light and fast: cached first, then network; lazy rows; images downsampled to the exact display size; no blur tricks, no heavy animation.
4. BLACK AND WHITE ONLY (his rule, 2026-12-01, replaces the red accent): true black, neutral greys, white. No hue in any UI element (no red, no gold, no poster-derived tints). Only posters, photos and trailers keep their own colors. Main text pure white, secondary white 80%, never under 11pt.
5. Premium finish: crisp type hierarchy, 8pt grid, continuous rounded corners everywhere (8 / 12 / 16 / 24, nothing square), fine 0.5pt borders and soft shadows for depth, short springs (response 0.25). Dark neutral glass (material) allowed only as fixed background layers (tab bar, loading panels, overlays), never per cell, never on text.
5b. No toasts or banners: every button answers inside itself (morph, draw, sweep, lift, shake) with a light haptic on touch-down; the action starts at once.
5c. Order: fixed row order per view (never shuffled, never reordered between launches). Each title once per screen; one row per kind of content; one Top 10 per view; genres once (التصنيفات at the top), platforms once (lower on Home).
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


## Design + motion pass (2026-12-01, build QBB2-2)

Done in this build: launch Q draws itself and the app opens out of it; Home hero with parallax depth, logo reveal, progress segments and the muted trailer after 1.5 s (chrome hidden, plays once, never while scrolling, off on Low Power / Low Data / Reduce Motion / offline); pills switch Home in place (الكل، أفلام، مسلسلات، عربي، أنمي، كوري، أطفال) each with its own hero and Top 10; genre panel (merged, each genre once); mood chips + اقتراحات لك (Picks for you, was فاجئني) slot machine; card shapes per row type (Top 10 stroked numbers, logo backdrops, series badges, coming-soon dates, featured "because you liked", cover flow, platform tiles in greyscale); Details and person pages as Apple TV style card sheets; Details: stretchy header with trailer, rating ring, staggered chips, episodes strip, photo gallery with full-screen zoom and save, cast with characters; smart search (typos, Arabic/Latin, Eastern digits, ال, actors, ar+en merged, no-results with suggestions); Top 10 at the top of each genre and platform page; custom pull to refresh with the Q; skeleton shimmer; glass tab bar; XCUITest walk with screenshots on CI.

## Phase 2 additions (from his requests and COMPLAINTS.md)

### Preparing playback screen (spec only, not built yet)
- Opens when he presses Play. The title logo animates in (reveal, letter tracking, fade-scale) while sources load.
- Backdrops and posters of the title cycle behind with slow Ken Burns cross-fades.
- Source progress: a thin white line or segments, a counter of sources found, add-on names appearing one by one.
- Under it, fine typography: year · runtime · rating · quality. Black and white UI only.
- ALL language checks and source switching happen here, before the movie shows: probe the first seconds of the top candidates in the background, verify audio tracks, then reveal.

### One decision owner for sources and audio
- Rank sources by parsing name/description tags (DUB, Dubbed, Hindi, Tamil, Telugu, ITA, FRE/VFF, LAT, Castellano, RUS, MULTI, flag emojis): original-language first; drop clearly dubbed ones unless nothing else. Unit tests for the tag parser.
- After start, pick the VLC audio track that matches TMDB original_language (instant, no reload). If the file only has another language, that is decided on the preparing screen, not during the movie.
- Once the movie is visible, never switch source on our own unless playback fully fails; then preload the next source in the background and swap at the same second with no black screen.
- A single owner with a lock: two switches can never run at once. Tests for the lock and the "no switch after reveal" rule.
- Remember his audio choice per series.

### Episode drawer (inside the player)
- Never appears on its own: only a swipe up or the episodes button opens it.
- Bottom part of the screen over a soft dark fade; the video keeps playing above it. Same wide episode strip as Details, current episode highlighted, season pills.
- Closes with a swipe down, a tap on the video, or by itself after a few seconds with no touch. Nothing covers the picture or subtitles while watching; controls fade out fully.
- Premium thin scrub bar with thumbnail preview while dragging, enlarging smoothly on touch.

### Player quality bar (must pass before any player build ships)
- Hardware decoding on; picture within about 2 s after the preparing screen ends.
- Seek answers instantly with a thumbnail preview; controls at 120fps with no stutter.
- No black flashes between episodes: preload the next episode near the end, smooth auto-next card.
- Lock screen and Control Center controls, Picture in Picture.
- Gestures: double-tap ±10 s with a ripple, swipe for brightness and volume, pinch to fill.
- Automatic recovery from network drops at the same second.
- The player opens and closes as a card with interactive swipe down (like Details).
- Dedicated test pass: long playback, rapid seeks, background/foreground, low network.

### From COMPLAINTS.md (player phase list there)
- Continue-watching row (first under the hero, long-press menu إزالة / تم المشاهدة / التفاصيل) arrives with the player; it stays hidden until then.
- Downloads layout (grouped by show and season, storage bar, swipe to delete) arrives with downloads.
- One versioned settings store with a migration test.
