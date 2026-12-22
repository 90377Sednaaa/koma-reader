# Repository Instructions (Koma Public Build)

## Architecture Overview

Koma is a 100% local-first Flutter + Kotlin Android manga reader (`package:koma`, Android `applicationId = app.koma.reader`) with zero cloud backend and zero bundled online content sources.

- **Local Persistence (`KomaDatabase`):**
  - `lib/services/koma_database.dart` provides a shared SQLite KV store (`koma_store_v1.db`, WAL mode) with headless `SharedPreferences` fallback for unit/widget tests.
  - `BookmarkStore` (`lib/services/bookmark_store.dart`), `LocalProgressStore` (`lib/services/local_progress_store.dart`), `DownloadStore` (`lib/services/download_store.dart`), `LocalTrackerRepository` (`lib/tracker/tracker_repository.dart`), `ReadEventStore`, `UpdatesStore`, and `MangaMetadataService` all persist locally on-device.
- **Sources & Extensions:**
  - `LocalSource` (`lib/services/local_source.dart`) reads `.cbz`/`.zip` archives and image folders offline out of the box and is the default source in `CatalogProvider`.
  - `MihonExtensionManager` (`android/app/src/main/kotlin/app/koma/reader/mihon/`) hosts user-installed Mihon extension APKs in-process with SHA-256 signing-certificate verification and WebView session handling (`eu/kanade/tachiyomi/network/`).
  - **Hard rule:** Never bundle built-in site scrapers, site-specific headers/CDNs, or default third-party extension repository URLs. `MihonExtensionService` always starts with an empty repository list (`[]`).
- **Tracking & Metadata:**
  - `AniListApiClient.shared` (`lib/tracker/anilist/anilist_api.dart`) serializes GraphQL requests with adaptive `X-RateLimit-*` pacing and priority queueing.
  - Zero-secret multi-tracker support covers **AniList** (Implicit Grant), **MyAnimeList** (OAuth2 PKCE `plain`), **Kitsu** (Password Grant), and **MangaUpdates** (API v1 session login), simultaneously linkable per title via `TrackerProvider`.
  - Public `ANILIST_CLIENT_ID` (`58854`) and `MAL_CLIENT_ID` (`5f263c8457c7e7fbb12fc1eab878b59f`) are built-in `defaultValue`s overridable at build time via `--dart-define` / `--dart-define-from-file=anilist_secrets.json` (gitignored). Kitsu, MangaUpdates, and all four public suggestion APIs require zero build configuration.
  - Multi-tracker mappings export and restore across `.tachibk` (Mihon sync IDs `1`/`2`/`3`/`7`) and Koma's additive JSON payload (`BackupTrackerMapping`, preserving `tracker` and `remoteEntryId`).
- **Caching & Startup:**
  - `KomaImageCaches` (`lib/services/koma_image_caches.dart`) isolates cover, page, and download-aware image caches.
  - `AppBootstrap` (`lib/services/app_bootstrap.dart`) warms theme, preferences, and primary source while `RootScreen` holds `SplashScreen` and transitions directly into `HomeShell` with no login wall.
  - `HomeScreen` and `SearchScreen` show `StandaloneOnboardingCard` (leading with **Open Local Manga**, then **Add Extension Repository**) when no extensions are installed.

## Backup & Restore

- `.tachibk` (gzipped proto2, Mihon-compatible both ways) plus an additive Koma JSON payload on Backup field 50 (`schemaVersion 1`) written by `backup_builder.dart` and planned by the pure `planRestore`.
- **A restore must never produce two rows for one title.** Bookmark keys are canonicalized before matching, and a payload row written under a pre-extension source identity (`wc…`/`md…`/`mk…`/`mkak…`) folds onto the extension id the same export recorded on the Mihon side (`kLegacySourceIdentities` in `backup_sources.dart`). Read state moves with it via `legacyReadStateForExtension`, because those chapter ids were not the ones the extension reports.
- `LibraryKeyMigration` applies the same fold to an existing library at launch, so a library that already restored twice collapses into one row instead of staying duplicated.
- `mergeBookmarks` keeps the existing pin/status/rating, unions completed chapters, and takes the position from the newer `updatedAt`.

## Brand & Visual Identity

- **Name & Tagline:** `Koma` — *"Your manga, your library."*
- **Logo Asset:** `assets/logo/Koma.png` is the raster brand mark used in-app (`HomeScreen` header `[Koma logo] Koma`, `ProfileScreen` default local-library header, `BrandLogo`, `unfold_home_banner`, `unfold_replay_poster`). `README.md` uses the vector equivalent `assets/logo/koma_logo.svg` instead, which is the same mark plus its `#050505` background baked in so the off-white ink stays visible on a light page. `assets/logo/koma_mark.svg` is the transparent, tintable mark behind `KomaMark`; do not add a background to it.
- **README Screenshots:** Store showcase screenshots under top-level `screenshots/` (never inside `assets/`, so they are not bundled into the release APK). Avoid showing third-party scraper/piracy site names in public screenshots.

## Design Guardrails

- **No-Neon Rule:** Never add multi-colored neon icon boxes, colored translucent icon wells, or glowing colored icon borders on cards, stats, or rows. Utility icons remain monochrome (`textPrimary` / `textMuted` bare or on neutral `surfaceHigh` fills).
- **Top-Bar Back Buttons:** Always use `AppTopBar(..., plainBack: true)` (bare arrow, no circular container) on standard pushed, hub, and utility screens. Reserve circular `GlassIconButton` strictly for floating controls overlaid on artwork or media backdrops (e.g., `DetailScreen`, `CoverViewerScreen`).
- **Pill Dropdowns:** Always use `KomaGlassDropdownPill` (`lib/widgets/glass/koma_glass_dropdown_pill.dart`) instead of raw `PopupMenuButton` on pill triggers.
- **Switches:** Rely on `AppTheme.buildTheme`'s centralized `switchTheme` (white active thumbs on `primary` tracks); avoid per-screen `activeThumbColor` overrides.
- **Danger vs Secondary:** Use constant `AppColors.danger` (`#FF5370`) for destructive buttons, validation errors, error notices, and `18+` badges; reserve `KomaColors.secondary` for theme-secondary accents.

## Verification Gates

Run all three gates before committing or tagging a release:

```bash
flutter analyze
flutter test
cd android && gradle :app:testDebugUnitTest
```

If running `flutter test` on a machine with `HTTP_PROXY` / `HTTPS_PROXY` exported, unset proxy variables (`NO_PROXY=localhost,127.0.0.1`) so `flutter_tester` localhost WebSockets are not intercepted.

## Release Rules

- Always keep `version:` in `pubspec.yaml` and `_version` / `_buildNumber` in `lib/services/app_version_service.dart` strictly in sync (`profile_about_test.dart` enforces this).
- Release builds in CI (`.github/workflows/release.yml`) pass `-PrequireReleaseSigning=true` and fail closed if signing secrets are missing.

### Releases are two-phase

`release.yml` publishes a **draft**. A draft is invisible to `/releases/latest`
and to the `/releases` list, so no user is offered it. Before clicking
"Publish release":

1. Download the `koma-v<version>-arm64-v8a.apk` asset from the draft.
2. Install it **over an existing CI-signed install** — not over a local debug
   build, which Android rejects as a signature mismatch.
3. Confirm the library survives and any `KomaDatabase` migration ran
   (`_dbVersion` in `lib/services/koma_database.dart`).

Only then publish. Publishing is the moment every install can see the release
on its next check (throttled to once per 12h by
`AppUpdateService.checkForUpdatesIfDue`), so it cannot be undone by deleting
the release afterwards.

Step 2 is the one that matters: it is the only place the upgrade path over a
real library is exercised, and it is where data loss would actually show up.
