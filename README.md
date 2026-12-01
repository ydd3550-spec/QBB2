# QBB2

Clean rewrite of the QB iOS app: SwiftUI, light and fast, black / white / red.

- `Packages/QBKit`: TMDB client, two-level cache, Arabic text fallback, image sizes (unit tested).
- `App/QB`: the app (Design, Core, Features).
- `docs/PLAN.md`: architecture, feature checklist, phases and rules.
- Build: GitHub Actions `ipa.yml` (unsigned IPA). The TMDB key comes from the `TMDB_API_KEY` secret.
