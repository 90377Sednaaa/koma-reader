# Changelog

All notable user-facing changes to Koma are documented in this file.

## [Unreleased]

## [1.1.5] - 2026-12-27

### Added
- **Source-adaptive Comic Preferences:** **Comic Preferences** now discovers and adapts its genre chips directly from your installed extensions' native filter vocabularies (`getFilterList()`) alongside seen catalog tags, adds per-source filter pills (**All sources** + individual sources) when multiple sources provide tags, preserves previously hidden genres so they stay toggleable, adds an inline tag search box for large source vocabularies, and expands cross-source genre aliases (`School`/`School Life`, `Sci-Fi`/`Science Fiction`, `Mahou Shoujo`/`Magical Girls`, `One-Shot`/`One-Shots`).
- **MangaUpdates-backed Upcoming Releases:** Added live MangaUpdates API v1 series status and release history sync (24-hour cached, zero login required) paired with a cadence estimator (`UpcomingReleaseService`) that deduplicates multi-scanlator uploads, collapses burst drops, filters hiatus outliers, anchors recurring projections across the month, and shows estimated chapter numbers and release intervals alongside a manual sync button and **Today** shortcut.

### Improved
- **Smooth Detail expand/collapse motion:** Upgraded Title Details genre chips (**More** / **Less** pill) and **Synopsis** (**Read more** / **Show less**) with physically continuous expand/collapse transitions (faster exit than entrance, staggered chip reveal/tuck, feathered clip edges, tactile press scale, single rotating chevron without double-ghosting or horizontal label jitter, and full **Remove animations** / Reduced Motion support).
- **Buttery-smooth paged reader physics & rendering:** Replaced the discontinuous slow-release velocity cliff on **Snappy** (and **Balanced** / **Smooth**) with a continuous velocity-matched quintic curve (`snappy` `150–260 ms`, `balanced` `220–380 ms`, `smooth` `320–520 ms`) with zero overshoot and chained rapid-swipe support; paused background prefetch launches mid-swipe, serialized neighbor-chapter image warmups, bounded native decode height to `8192 px`, removed redundant per-page `RepaintBoundary` layers and overdraw, and snapped unzoomed page paint offsets to integer physical pixels to eliminate the 1 px vertical grey seam between adjacent white manga pages.
- **Stacked multi-tracker Library badges:** Upgraded multi-tracker cover and list badges to an overlapping stacked card displaying up to four deduplicated tracker logos with contrast-safe bezels.
- **Streamlined Download Queue, Comic Preferences & Upcoming Releases:** Removed the redundant **Download settings** button from **Download Queue**, removed the redundant format-summary card from **Comic Preferences**, and removed the **To be updated** filter chip from **Upcoming Releases** while updating its header to frosted scroll styling.

### Fixed
- **MAL & cross-tracker English ↔ Romaji matching:** Added bidirectional title-alias bridging (AniList/Jikan) and NSFW-aware MyAnimeList lookup so English titles match Romaji entries on MAL (and secondary trackers), and surfaced English alt subtitles in the **Tracking** sheet.
- **Instant auto-track on save:** Saving a title now optimistically shows pending/queued auto-track state immediately on Frame 0 (with durable offline queueing) and syncs remotely in the background.
- **Adaptive Comic Preferences & Formats/Type reliability:** Prevented empty or placeholder (`Press 'Reset'…`) extension filter responses from being cached permanently, added lazy-load retry with a persisted per-source genre cache, expanded multilingual/flat-header extraction and Unicode tag normalization, enforced AniList spoiler-free tags across feeds and search, normalized stored/restored `hiddenTypes`, expanded format aliases (`One-Shot`, `Doujinshi`, `Webtoon`, Hong Kong `Manhua`) and Japanese Hiragana/Katakana detection, matched stripped edition tags in the metadata cache, preserved raw feed entries so unhiding a format immediately restores titles in Discover/Feeds, decoupled preference classification so hiding Manhwa/Manhua/genres works reliably even with **Use AniList metadata** off (without leaking AniList display data) and survives startup tracker syncs, prioritized source-native format tags over ambiguous external matches with a polite cached `source.details()` fallback, preloaded cached classifications at boot, and added automatic page top-up on Home Feed rails when filtering shrinks page 1.
- **Offline downloads, reader landing & queue covers:** Changed offline non-downloaded chapter prompts to **"Chapter not downloaded"**, fixed opening the first downloaded chapter jumping to the end screen (`FINISHED` / `NO MORE CHAPTERS` / `START OF BOOK`) caused by early `initState` mode/cutout races, unanchored paged remaps, disk-decode resizes, and stale last-page offsets, and passed extension `nativeSourceId` / `httpHeaders` plus stored cover fallbacks to **Download Queue** and **Downloaded Manga**.
- **Updates reliability, full manual sweeps & background parity:** Removed the 37-title batch cap (`12 + 25`) from manual pull-to-refresh sweeps (including category refreshes) so all eligible library titles are checked while keeping automatic background sweeps politely bounded; fixed already-completed or dismissed chapters falling back to `rawDelta` and resurrecting phantom aggregate rows (both in Dart and Kotlin's headless background updater), ensured `reloadFromDisk()` hydrates dismissed notification state so cleared rows stay cleared, pruned stale `persistentErrors` on bookmark removal and refresh sweeps, fixed **Retry** on **Update Errors** to bypass Smart Update skip rules and flush pending baselines/cadence state, scoped **Mark all as read → Undo** so previously swiped chapters are not resurrected, kept the Updates scroll position stable across refresh banners, fixed **Upcoming Releases** initial load plus Mihon cover headers on **Upcoming Releases** and **Update Errors**, reset sweep counters upfront and filtered out missing/uninstalled sources before sizing the batch (in both Dart and Kotlin `HeadlessLibraryUpdateRunner`), lowered stored chapter baselines when sources trim chapters, and fixed Library pull-to-refresh on non-category tabs (**Status**, **Source**, **Tracker**).
- **Reader edge slots & continuous chain:** Eliminated the 1-frame flash when prepending a previous chapter onto the live chain, fixed `alwaysShowChapterTransition` off teleporting from `PREVIOUS` to `START OF BOOK`, restored missing-chapter warnings on the leading `PREVIOUS` tile, and required edge-overscroll chapter switches to begin at the edge so firm swipes onto `FINISHED`/`PREVIOUS` never accidentally skip past the card.
- **Android SAF backup export & folder picker:** Fixed `BackupFormatException: Backup file missing after write` when Android's Storage Access Framework returns a scheme-less virtual document path (`/document/...` / `/tree/...`) after writing a `.tachibk` export or picking an auto-backup directory.
- **Chapter View → Scanlator:** Removed phantom **Official** and **Unofficial** checkboxes on sources that only report named scanlation groups, surfaced an honest empty state when a source reports no scanlator metadata, kept stale hidden origins visible so they can be cleared, collapsed repeated internal whitespace in group names, adjusted sheet height when the all-hidden banner is shown, fixed long scanlator badge RenderFlex overflows on chapter rows, included **Bookmarked only** in the in-card **Reset** control, and added a **Reset filters** empty state when active filters hide every chapter.

## [1.1.4] - 2026-12-26

### Added
- **Dedicated Extension Store & Language Filter pages:** Added **Settings → Extension store** to manage extension repository links and a full-page **Enabled languages** screen (accessible from **Extensions → Filter** and **Settings → Enabled languages**) with switches for **All languages**, **Multi**, **English**, and all available source languages.
- **Dedicated Volumes sheet & `Vol.` chip:** Added a **Vol.** chip beside **Unread** on the Title Details chapters card whenever a manga includes volumes, opening a **Volumes** sheet with ascending volume order, read/unread progress, one-tap volume filtering, and quick play on single-entry volume releases.
- **Profile → Help shortcut:** Added a **Help** button in **Profile** that opens the Koma troubleshooting guide in your default browser.

### Improved
- **Extensions screen & Extension Info polish:** Removed in-tab search boxes and the Discover language chip bar in favor of a 3-icon app bar (**Search**, **Filter**, and **3-dot menu** with **Manage Repositories**, **Install from .apk**, and **Filter languages**); made app-bar search inputs across **Extensions**, **Settings Search**, and **Reading History** clean and borderless without active focus outlines; and redesigned **Extension Info** with a cohesive Sources card, active count header, and balanced equal-width **Enable all** / **Disable all** buttons with accurate disabled states.
- **Zero-shift toggleable chips:** Fixed toggle chips in **Comic Preferences** (and `KomaGlassPill`, `AppTheme.chipTheme`, **Backup Restore**, **Tracking Rating**, **Upcoming Calendar**, and **Reader Settings**) so enabling or disabling options never shifts width or reflows neighboring chips.
- **Migration Queue & Migrate Source UX:** Improved spacing and pill alignment in **Migration Queue** (moving match badges to the top row with cleaner flat action buttons) and redesigned the **Migrate Source** bottom sheet for better readability.
- **Title Details polish, `Continue - Vol. #` & typography scale:** Eliminated post-load flashing on Title Details, restored author/synopsis loading skeletons, defaulted missing authors to `Unknown`, capped genre chips to two rows with an expandable **More** chip, formatted volume resume buttons cleanly as **`Continue - Vol. #`** (and stripped redundant `Vol. N Chapter 0: Volume N` noise from chapter rows), and refined app-wide button and text sizing and font weights.
- **Comic Preferences, Feeds & Suggestions:** Renamed **Manga Preferences** to **Comic Preferences** with expanded Boys' Love / Girls' Love tag aliases and auto-paginating unified Feed rails so filtered feeds stay evenly populated; hardened bidirectional Romaji ↔ English suggestion matching (even with AniList Metadata off) and improved the source-not-found recovery UI.

### Fixed
- **Volume & Chapter 0 ordering:** Fixed chapter sorting so **Chapter 0** prologues sort first instead of last and volume releases (`Vol. 1`–`Vol. 4`, pure volume titles, and per-volume reset numbering) always sort in proper numerical order.
- **Discover extension errors masked as filter mismatch:** Fixed `MihonSourceAdapter.discover()` and `CatalogProvider.searchPage()` dropping extension errors (and cross-source filter bleed), so failed Discover loads now show the real error with **Retry** and **Open in WebView** instead of a misleading *"No titles match your filters"*, and clearly distinguish titles hidden by **Comic Preferences**.
- **Missing Migrate confirmation button:** Fixed a bug in **Migrate Source** where picking a matching comic did not show a **Migrate** button to confirm and complete the migration.
- **Enabled Languages filtering:** Added a persistent **Multi** toggle and wired **Enabled languages** reactively across **Extensions → Discover**, **Global Search**, and **Migrate Source**.
- **Mihon extension & deep-link stability:** Removed host-level `CompressionInterceptor` from the base OkHttp client (matching upstream Mihon so extension-appended interceptors and extension-owned compression interceptors always receive decoded bodies instead of raw compressed bytes), guarded null-object exceptions in `MihonExtensionManager` and `UncaughtExceptionInterceptor`, and tightened deep-link manifest handling.

## [1.1.3] - 2026-12-25

### Added
- **First-run setup guide:** Added an optional 5-step onboarding flow (**Welcome → Appearance → Reading Style → Sources & Backup → Trackers**) shown only on fresh installs (existing upgraders skip straight to their library), with a one-tap `.tachibk` restore shortcut on Welcome and a **Run setup guide** replay option in **About**.
- **Mihon-style per-chapter Updates feed:** Shows each newly detected chapter as its own row (`KomaDatabase` v8 → v9 `updates.chapters_json`), keeps rows until swiped away, auto-clears a chapter only when finished start-to-finish, and clears grouped update notifications when opening the **Updates** tab.
- **App-wide Font size option:** Added **Small**, **Medium**, **Large**, and **System** text-scale presets with live preview in **Appearance → Display**.
- **Custom Theme page & Surface Tinting:** Moved Custom Theme onto its own dedicated full page with curated 1-tap swatches, live multi-element preview, **Tint cards & background**, and a collapsible **Advanced settings** section (**Secondary**, **Surface**, **Canvas**, **Reset to auto**, and **Color harmony**).
- **Show NSFW contents in Manga Preferences:** Added a **Show NSFW contents** toggle in **Manga Preferences** (default off) synced two-way with extension NSFW filtering and suggestions.
- **Direct chapter entry modal in Tracking:** Tap the chapter counter in the **Tracking** sheet to open a centered modal above the keyboard and type any chapter number directly alongside instant `-` / `+` stepping.
- **First-class per-tracker cards, multi-tracker sync/import & bulk Push library:** Gave **AniList**, **MyAnimeList**, **Kitsu**, and **MangaUpdates** equal cards in **Integrations** with per-tracker **Sync Now**, **Import Manga**, inline **Sync results**, a `⋮` menu (**Show on Profile** / **Push library** / **Disconnect**), and a top-bar **Sync all** action; added full library fetch, two-way sync, and one-tap bulk **Push library** (auto-matching and pushing unlinked Koma titles with live progress and Cancel) across all four trackers; and added Jikan v4 avatar fallback for MyAnimeList profiles.

### Improved
- **Theme-switching performance:** Removed full-tree `ThemeData.lerp` frame stalls (`themeAnimationDuration: Duration.zero`) and cached `ColorScheme.fromSeed`, palette derivation, and `ThemeData` builds so switching presets and dragging custom colors stay smooth.
- **Discover, Search, History & Updates polish:** Made the default **All Sources** Discover page scroll infinitely; aligned Search field padding, removed the inline `"Searching X / Y sources"` progress bar, and moved **Hide empty search results** into **Settings → Library & browsing**; removed the redundant Discover back button and overflow menu in favor of a monochrome globe WebView action and in-place search; updated **Reading History** with monochrome **Search** and **Clear history** icons and removed the play button from history cards; removed the top-bar refresh button in **Updates** (pull-to-refresh remains); and aligned **Tracking** sheet controls into a flush 50/50 two-column grid with instant optimistic chapter updates synced in the background.
- **Reader tap sensitivity, sheet swipe-to-dismiss & Chapter View:** Renamed and clarified **Bar tap sensitivity** in Reader Settings so it tightens both the center tap area and allowed finger drift to prevent accidental bar popups; enabled smooth swipe-down dismissal across scrollable bottom sheets (including **Sources & feeds**); and upgraded the **Chapter View** bottom sheet to track tab/scanlator height 1:1 with zero settle delay.
- **Download Queue polish:** Removed the broom icon from **Delete read chapters**, centered **No downloaded chapters** inside the Storage tab, and removed a duplicate settings button inside queued chapter rows.
- **Animations, accessibility & GPU efficiency:** Gated infinite tickers on Reduce Motion (`disableAnimations` / `TickerMode`), added `RepaintBoundary` and `memCacheWidth`/`cacheWidth` bounds across Unfold, Detail, and Local Manga, reduced `BackdropFilter` passes and `unfold_field.frag` FBM octaves (`3 → 2`), memoized Reading Stats, narrowed root `ThemeProvider` rebuilds via `Selector`, added tablet `NavigationRail` badges and `SafeArea`, responsive 2/3/4 browse grids, `44×44` touch targets/tooltips, and Light-theme detail header contrast.
- **Community Extensions engine, networking & UX overhaul:** Upgraded Mihon/Tachiyomi compatibility (`SpecificHostRateLimitInterceptorKt`, `ParsedHttpSource` `protected` hooks, `Call.asObservable*`, `UnmeteredSource`, `org.jsoup.` parent-first, semicolon multi-class APKs, JNI `.so` paths, `Locale.ROOT` source IDs, recursive indexed filters, and `PreferenceCategory`/clickable settings); hardened same-signer update checks, versioned W^X APKs, and structured install errors; enabled OkHttp 5 Zstd/Brotli/Gzip compression, 35 ms CDN image pacing, background-queue extension channel, async `NativeImageCache` LRU trimming, PSL-aware subdomain Cloudflare UA matching, fast-fail WebView error handling, and IPv6 DoH bootstrap; added ETag/TTL repo caching, parallel **Update all** with Cancel & Retry failed, per-package download cancel, Installed search & batch uninstall, **Obsolete** badges, full language picker, Manage Repositories reorder/health/confirmation, and additive extension-settings backup.
- **Universal 56 dp app bars, Updates alignment, frosted glassmorphism & Migrate Source speed:** Standardized all top app bars onto a single `56 dp` height (`kKomaAppBarHeight`) across Home, Library, Updates, Profile, and pushed pages; aligned the **Updates** header margins and typography with **Library**; added scroll-reactive frosted glassmorphism top bars (`KomaFrostedPageLayout`, zero GPU blur at rest) across **Profile** and its scrollable subpages (excluding **Extensions**); optically centered empty and checking states in **Updates** and **Download Queue**; removed the redundant `Connected` pill on tracker cards so tracker names never truncate; fixed the **Sync** icon arrows to match clockwise rotation; and accelerated **Migrate Source** search by stripping edition tags on Query #1, removing upfront blocking AniList lookups, streaming partial hits progressively, caching per-source results in-session, and loading origin/target chapters in parallel.

### Removed
- **Save Search UI:** Removed the `Save search` chip bar, filter footer `Save` button, save/pin/delete dialogs, and Saved Searches sections from Manage Feeds (existing stored feed configs remain safely readable).

### Fixed
- **Extension cover image loading:** Routed Mihon extension covers across Home, Discover, Search, Detail, Library, Updates, and Reading History through each extension's native OkHttp client (`Referer`, `User-Agent`, Cloudflare cookies, DoH, and 150 MB native cover pool), resolved relative and protocol-relative cover URLs, and added direct-fetch fallback when native proxy requests fail.
- **Manga Preferences filtering:** Wired Home custom feed rails (`UnifiedFeedController`) to `CatalogProvider` and `MangaMetadataService`, triggered untagged metadata prefetching when preferences change, preserved raw grid items so unhiding formats/genres or enabling NSFW restores titles cleanly, and enforced NSFW filtering across Home, Feed, Search, and Discover.
- **Reader swipe bounce-back & Retry:** Switched paged fling fallback velocity to a sliding 120 ms release window with a 6 ms floor so dwell-then-flick and fast flicks commit cleanly instead of snapping back, guarded the reader tap catcher against short/aborted swipes and active scrolls so swiping never pops open the top/bottom bars, and stopped tapping **Retry** on a failed page from revealing the bars.
- **Source Picker:** Switching Discover sources resets stale inline search state, and changing sources from the Home Feed switcher stays on the Feed without jumping to Discover.
- **Tracking initial sync & auto start date:** Fixed the race where reading an unsaved title (e.g. up to Ch. 5) and marking it **Reading** left AniList showing **Planning to Read** and **Ch. 0**; new/updated tracker links now sync status, local chapter progress, and today's date as the default **Start date** unless changed.
- **Android compatibility & background updater:** Fixed API 28–37 biometric/App Lock support (`DeviceAuthSupport`), removed `java.time`/`java.util.Base64` from the background updater to prevent crashes on Android 7.0–7.1 (`minSdk 24`), guarded `BackgroundUpdateJobService.jobFinished` against `onStopJob` races, scoped and cancelled `HeadlessLibraryUpdateRunner` coroutines, and pruned already-completed chapters during background sweeps.
- **Updates, tracking, downloads & backup:** Reordered the **Updates** header so **Upcoming releases** (Calendar) sits before **Update settings**, fixed the **Color harmony** chips in **Custom theme** from expanding/reflowing on selection (and synced auto-Secondary preview), upgraded the **MyAnimeList** login screen to Koma's full WebView toolbar with Chrome Custom Tabs handoff (`koma://mal` deep link) so **Sign in with Google** and social logins work, fixed the black corner artifact when swiping Updates rows, switched `BackgroundUpdateScheduler` to multi-listener callbacks, drained pending notification actions on startup/resume, enabled secondary tracker outbox flushing without AniList and `event.chapterNumber` fallback, preserved queued `_tmp` directories in `DownloadService.sweepOrphans()` while still deleting unreferenced sibling `_tmp` folders, intercepted Back on `MangaDetailScreen` to clear chapter selection before popping, and reloaded extension repositories & muted updates after backup restore.

## [1.1.2] - 2026-12-24

### Added
- **Opt-in `Balanced` page-turn feel:** Added a third **Balanced** option (`240 ms` settle floor, `4.0×` velocity scaling, `260 ms` tap turns) alongside the untouched default **Smooth** (`340 ms` / `4.5×` / `360 ms`) and **Snappy** (`16 ms` / `4.0×` / `200 ms`) presets in both Reader Settings and Profile → Reader Settings.
- **Per-tracker auto-track on save:** Added an **Auto-track when saved** toggle in **Integrations** with per-tracker chips (**AniList**, **MyAnimeList**, **Kitsu**, **MangaUpdates**) so you can pick exactly which connected trackers automatically link when saving a title to your library.
- **Direct Reading History resume:** Tapping the play button on a Reading History entry now launches the reader directly (falling back to the series page when the source is unavailable).
- **Android 14+ predictive back & crash log redaction:** Enabled `android:enableOnBackInvokedCallback="true"` with `PopScope` predictive back and non-blocking exit progress flushing, plus automatic redaction of bearer tokens, cookies, JWTs, secrets, URL paths/queries, and device paths in exported crash logs.

### Improved
- **Discover source browse view:** Redesigned single-source browsing with a compact header (source switcher, search, grid/list layout toggle, and overflow menu), quick **Popular**, **Latest**, and **Filter** pills, and list-mode shimmer skeletons.
- **WebView header & performance:** Compacted the in-app WebView header to show the source title and scheme-stripped URL (tap to inspect or copy the full URL), streamlined trailing toolbar actions, applied the theme surface background up front, and throttled progress and title updates.
- **Homepage & Feed shimmer skeletons:** Upgraded shimmer contrast across Light, Dark, and AMOLED themes (preserving the `#000000` AMOLED base and respecting Reduced Motion), added shimmer skeletons to unified Feed loading cards, and matched the Home skeleton to the live layout.
- **Reader smoothness, GPU efficiency & memory budgeting:** Removed dual `BackdropFilter` GPU blur passes from reader top/bottom bars (using clean `90%` opaque dark surfaces), aligned sheet entrance animation duration (`460 ms`) with its spring physics, cleared hardcoded high-refresh display-mode locking so Android/LTPO adapts dynamically, narrowed `ThemeProvider` rebuilds in `ReaderScreen` via `context.select`, deferred `immersiveSticky` until route entry completes, and scaled chapter prebuffering to the active `ImageCache` budget.
- **Tall-strip tiling, prefetch & scrubber responsiveness:** Added ref-counted native `cancelSlice` cancellation and unconditional JPEG tile output on `koma/image_region`, deferred tall-strip layout swaps while scrolling, unblocked one slot for `anchor + 1` during active page loads, upgraded `MihonReaderSlider` to live preview during drags and commit on release, tightened zoomed edge-drag deadzone (`18 px → 10 px`) with `VelocityTracker` velocity continuity, and handed zoomed vertical fling overflow smoothly to the chapter strip.
- **Security, APK hygiene & cleanup:** Set `android:allowBackup="false"` and `android:usesCleartextTraffic="false"` in `AndroidManifest.xml`, kept README-only `assets/logo/koma_logo.svg` out of the APK bundle, switched the MangaDex User-Agent to use `BuildConfig.VERSION_NAME`, removed unused dead files and helpers, and consolidated duplicate Dart and Kotlin test suites.

### Fixed
- **Home Feed "See all" Latest redirect:** Tapping **See all** on a **Latest** rail now opens Discover on the **Latest** feed instead of defaulting back to **Popular**.
- **Reader settings slider truncation:** Stacked slider labels and tabular values above full-width tracks so controls like **Controls zone** no longer truncate or overflow on narrow screens.

## [1.1.1] - 2026-12-22

### Added
- **Headless background library updates:** `BackgroundUpdateJobService` and `HeadlessLibraryUpdateRunner` execute real native chapter sweeps in Kotlin against `koma_store_v1.db` (WAL-safe) with progress notifications, grouped per-title alerts (**Open**, **Mark read**, **Download** actions), and a persistent **Update Errors** screen.
- **Unified Home (`Feed ⇄ Discover`), Updates nav tab & Saved Searches:** Merged Home and Search into a swipeable **Home** screen (**Feed** first with **Continue Reading** preserved, plus up to 20 reorderable Popular, Latest, and Saved Search rails with instant SWR snapshot hydration; swipe or tap **Discover** for catalog search and per-source saved searches with long-press **Pin to Feed** and **Delete**), and promoted **Updates** to the main navigation bar (`Home · Library · Updates · Profile`) with a live unread badge.
- **Mass Migration Engine & Migrate-by-Source Hub:** Added **Profile → Migrate library** (and a multi-select **Mass migrate** shortcut inside `MigrationSheet`) featuring missing/uninstalled source badges, drag-reorderable target priority, selective transfer flags, `<= maxChapterRead` progress backfill, and local tracker link rekeying.
- **Reading & library tools:** Added day-grouped **Reading History** with session duration, **Upcoming Release Calendar**, **Settings Search**, **App Lock** (biometric/PIN with blur-on-switch), **Android Home-Screen Widgets** (Continue Reading & Updates), **Adaptive Cover Theming**, **Periodic Auto-Backup Scheduler**, **CBZ `ComicInfo.xml` metadata**, **Library Group By** (Source / Status / Tracker), and a responsive **Tablet Navigation Rail**.

### Improved
- **Toolchain & dependencies:** Upgraded to Flutter `3.50.4`, Dart `3.14.4`, `material_ui`, AGP `9.3.1`, Gradle `9.5.0`, and Kotlin `2.4.20`.
- **Extensions, Suggestions & database:** Added extension update notifications with **Update all**, actual extension repository provider names in Extension Info, progressive loading in Similar Series, SQLite schema v8 (`PRAGMA foreign_keys = ON`, cascade-safe download UPSERTs, hot bookmark columns, partial unread chapter index), per-host rate limiting, and timed image URL caching.
- **UI, navigation & Download settings polish:** Added scroll-reactive frosted glass top bars (zero blur at rest) to **Home** and **Updates**; added custom 24×24 frameless duotone animated navigation icons (with replay-on-retap and Reduced Motion support) inside a wider concentric active pill; redesigned the **Tracking** bottom sheet with clear tonal surface separation, progress bars, balanced control rows, and a refined link search view; added persistent disk & memory source logo caching; added a smooth swipe-tracking `Feed ⇄ Discover` toggle, unified **Sources & feeds** pill, and full-row tappable title-scale Feed headers; compacted the Discover search bar and filter controls; standardized bare top-bar back arrows across pushed screens; and unified download preferences (**Wi-Fi only**, **Auto-download ahead**, **Keep last read chapters**) under **Settings → Downloads** with a quick shortcut in the Download Queue.

### Fixed
- **App Lock, Library, offline downloads, Similar Series, toggle & reader hardening:** Fixed **App Lock** (`USE_BIOMETRIC` permission, opening Settings re-locking an unlocked session, `BIOMETRIC_WEAK | DEVICE_CREDENTIAL` compatibility, prompt lifecycle bounces, and safe lockout recovery); removed the **New chapters** filter pill in **Library → Saved** and the bottom-right cover play button; and fixed offline downloaded chapters jumping to the final page on open, **Discover** pill right-edge clipping in the `Feed ⇄ Discover` toggle, invisible `surfaceHigh` pill contrast inside the **Tracking** bottom sheet, Similar Series mismatched click navigation, reader auto-retry/backoff and chapter/page cache races, Cloudflare challenge URL handling, MangaDex User-Agent compliance, and multi-tracker score-format & rate-limit handling.

## [1.1.0] - 2026-12-19

### Added
- **Multi-tracker sync (AniList, MyAnimeList, Kitsu & MangaUpdates):** Zero-secret login for all four trackers (AniList Implicit Grant, MyAnimeList OAuth2 PKCE, Kitsu Password Grant, and MangaUpdates API v1 session login) with tokens stored in Android Keystore, plus a per-manga multi-tracker tracking sheet letting you link multiple trackers simultaneously to a single title and fan out chapter progress, statuses, and ratings.
- **4-source free recommendations & suggestions:** Browse recommendations and related titles powered by AniList, MyAnimeList (Jikan), Kitsu, and MangaUpdates side-by-side (with consensus ranking and source filter pills) or pick any individual source from **Integrations → Discovery** or **Suggestions**.

### Improved
- **Integrations & backup compatibility:** Redesigned Integrations with official tracker brand marks and grouped tracker rows, updated multi-tracker status/rating/profile copy and Privacy Policy, and extended `.tachibk` (Mihon sync IDs `1`/`2`/`3`/`7`) and Koma JSON backups to export and restore all linked trackers and remote entry IDs losslessly.

### Fixed
- **Tracker & backup hardening:** Prevented non-AniList tracker IDs from being exported as AniList IDs, eliminated Kitsu/MangaUpdates initial-bind duplicate entry races, isolated per-tracker 401 session expiration (`reconnectNeeded`) with toast feedback, added MangaUpdates rating clearing (`DELETE`), and made Kitsu mapping lookups fall back cleanly to title search on upstream errors.

## [1.0.13] - 2026-12-19

### Improved
- **Smaller app size (~5.8 MB saved):** Removed the unused legacy splash JPEG and converted empty-state sticker artwork to compressed alpha WebP assets (4.58 MB down to ~152 KB).
- **Smoother reader, memory use & image loading:** Fixed a native GPU `ui.Image` handle leak on paged manga pages, eliminated full-resolution double-decoding in `ReaderPageImage`, stopped off-screen `BackdropFilter` and resting shader ALU work, added concurrency caps and deduplication to native tall-strip slicing, and reduced unnecessary rebuilds across Details, Library, Unfold Archive, Search, Settings, and Data & Storage.
- **Faster networking, downloads & startup:** Moved native rate limiting to a network interceptor so OkHttp cache hits return immediately with cancellable waits, switched native image/RxJava requests to cancellable async calls, parallelized extension repository refreshes, hoisted hot-path RegExps and batched chapter/read-event deletions, skipped redundant `updates` table rewrites on mark-read, capped cached home snapshots, and bounded boot snapshot hydration.

### Fixed
- **Vertical zoom scroll-lock across chapters:** Switching chapters while zoomed in vertical mode now properly resets zoom, pan offset, and active zoom lock so the new chapter scrolls normally.
- **Reading stats heatmap & streaks across DST:** Switched stats day arithmetic to local calendar days and consistent `.toLocal()` bucketing so Daylight Saving Time transitions no longer break streaks or drop heatmap cells.
- **Backup, tracker & migration reliability:** Serialized and batched local tracker mapping writes, surfaced backup restore write errors instead of silently swallowing them, awaited tracker mapping restores, cleaned up superseded pre-canonical duplicate keys on merge, re-keyed muted update entries, guarded source migration against stale async responses while preserving ratings/IDs/update strategy without double-counting completed stats, hardened AniList queue prioritization and JSON parsing, and fixed CJK title deduplication during AniList imports.

## [1.0.12] - 2026-12-12

### Improved
- **Compact hub rows:** **Settings**, **About** and **Data & Storage** now use the same row density as **Profile**. Settings and Data & Storage inherit it from the shared list tile, and About's rows adopt the same metrics, so a two-line row measures 55 dp on every hub screen instead of three different heights.

### Fixed
- **First swipe after opening a chapter snapping back:** The release velocity reported at the end of a drag can read near-zero while the frame clock is loaded — the first second after a chapter mounts, with pages still decoding — because pointer resampling rewrites event timestamps onto vsync boundaries. `FastPageScrollPhysics` now falls back to the gesture's own wall-clock speed (measured from raw pointer down/move timestamps) when the framework velocity lands under the commit threshold, so a fast flick turns the page instead of gliding back to the one it started on. The 25 dp minimum travel gate still applies, so a short twitch cannot turn a page, and a trustworthy framework velocity always wins over the fallback.
- **Vertical reading forgetting your place:** A webtoon chapter always resumed at the top, no matter how far down you had scrolled. The strip tracked the page correctly and could restore one, but every progress write clamped it to `0`, so the bookmark, the **Continue** button and the chapter list all believed you were on page 1. Vertical now saves the real page, so a strip reopens where you left it and **Vertical → Horizontal** keeps your place across sessions too.
- **Chapter picked from the chapter list opening the wrong chapter:** While a chapter opened from the in-reader chapter list was still fetching its pages, the outgoing page stayed on screen and its transient swipe indices were still processed. A swipe that landed on a chapter trigger could start a second open and discard the chapter that was picked. The reader now ignores those indices for both entry paths (chapter list and edge swipe), using the same loading signal that every open clears.

## [1.0.11] - 2026-12-10

### Fixed
- **Fast flicks snapping back on any page:** Measured fling distance from raw `PointerDown → PointerUp` travel (matching AndroidX `ViewPager` / Mihon `DirectionalViewPager`) instead of post-touch-slop scroll delta, so very fast 1–2 frame flicks right after opening a chapter no longer get rejected and snapped back.
- **Fast swipes right after opening a chapter & Page 1 → Page 2 stalls:** Fixed front-chain insertion so a background previous-chapter load no longer invalidates the active layout mid-swipe, cancels an active drag with a post-frame jump, or traps a reader resting on **PREVIOUS** onto `START OF BOOK`. Deferred idle fallback rebuilds while a finger drag is active.
- **Mihon-style 2-page transition hysteresis:** The **FINISHED** / **PREVIOUS** panel between chapters now holds its orientation across immediate edge bounce-backs and only flips after advancing 2 pages into the destination chapter (or 2 pages back into the previous chapter), giving chapter boundaries room to breathe without flip-flopping on Page 1.
- **Fast back-and-forth between chapters:** When the previous chapter is already loaded, its pages join the reader's swipe chain directly in front of the current chapter — crossing between chapters pages through one continuous list (like Mihon) instead of remounting the reader on every crossing. Both neighbour page lists start warming the moment a chapter opens.
- **Vertical mode page indicator:** Replaced cumulative height-sum estimation with live viewport hit-testing of mounted `ListView` tiles (matching Mihon's `LinearLayoutManager`), eliminating page counter drift across async image decodes, mid-chapter resumes, and chapter transitions. Resting on the **PREVIOUS** panel also reports the first page cleanly.

## [1.0.10] - 2026-12-09

### Improved
- **Integrations sync results:** Removed the colored status dots and `"Tap a number for titles"` hint from the **Sync results** card for a cleaner layout, and added long-press to copy any comic title in the details bottom sheet.

### Fixed
- **Reader Previous / Finished panel swipe delays:** Resolved previous-chapter page lists before downloading next-chapter preview images and stopped blocking warm chapter switches on progress writes, so navigating back and forth across **PREVIOUS** and **FINISHED** panels stays immediate.
- **Chapter open blink on Frame 1:** Anchored paged and vertical scroll controllers directly onto the opening/resumed page before mounting so opening a chapter no longer briefly flashes the **PREVIOUS** or **START OF BOOK** screen.

## [1.0.9] - 2026-12-09

### Added
- **Koma Expressions:** New loading, finishing, and previous-chapter artwork, including three randomly chosen static loading illustrations. Added an **Appearance → Koma expressions** toggle that hides reader and empty-state mascots while keeping the Koma brand mark.
- **Sync results details:** The Integrations summary now opens a title list when you tap a stat, so you can see exactly which series synced, updated, or lost their mapping.

### Improved
- **Integrations sync summary:** Replaced the floating stat pills with one compact **Sync results** card, and toned the connection status chip down to a neutral pill with a semantic dot.
- **Reader artwork size:** Replaced the heavyweight source PNGs with compressed WebP assets (roughly 8 MB down to under 0.5 MB).
- **Updates tiles:** Removed the trailing play shortcut so the row itself is the only tap target for opening a title.

### Fixed
- **Updates swipe reveal:** Swiping an update now shows an opaque, high-contrast green **Mark read** action instead of a dark gap that read as a black background.

## [1.0.8] - 2026-12-08

### Improved
- **In-app Update & What's New screens:** Promoted release notes from a cramped modal dialog to a dedicated full-screen page with sticky bottom actions, grouped Markdown section headings, bold/code formatting, nested sub-bullets, and a **Skip this version** option.
- **GitHub release notes workflow:** Release CI now extracts curated version notes directly from `CHANGELOG.md` and appends an APK selection tip for `arm64-v8a` vs. `universal` builds.
- **Title Details:** Removed the collapsible Chapters accordion and nested scroll trap so chapters scroll smoothly with the rest of the page, capped at 30 chapters per page with top and bottom pagination controls.
  - Streamlined the **Jump to Page** sheet by removing the redundant chapter search input for instant 1-tap page switching.
  - Converted Genre chips and the Tracker / Status / Rate bar into single-line horizontally scrollable rows so items never orphan onto a second line.
- **Library & Chapter Updates:** Consolidated update filters by removing the redundant **Skip On-Hold titles** toggle (now managed solely in **Statuses included in updates**), narrowing **Skip finished or cancelled series** to publication status only, and adding a **Last updated** sync timestamp inside the **Automatic Schedule** card.
- **Backup & Restore:** Replaced ragged Export `FilterChip`s with a compact vertical checklist, replaced Automatic local backups pills with labeled full-width segmented controls for **Frequency** and **Format**, standardized typography onto `KomaText`, and formatted snapshot rows with human-readable timestamps.

### Fixed
- **Wrong "No source carries this title yet." on suggested titles:** A source that lists a title under a different name than AniList (e.g. *Omniscient Reader* vs. the source's *Omniscient Reader's Viewpoint*) was reported as not carrying it at all. The screen now says no exact match was found, shows the search results that came close, and lets you pick the right one — and remembers the pick, so the title opens straight into its chapters next time.
- **Suggestions section disappearing:** An empty or failed lookup no longer removes the section. It stays in place with a short "No suggestions for this title" / "Suggestions didn't load" note and a **Check again** action.
- **Reader Retry looking like a no-op:** Tapping Retry on a failed page, or on a failed chapter load, now shows the loading spinner immediately instead of leaving the failure panel up while the reload actually ran.

## [1.0.7] - 2026-12-07

### Added
- **Background library updates:** Added scheduled background update checks with per-status filtering, hiatus backoff, VPN/battery constraints, and grouped OS notifications.
- **Smoother 60/120Hz page turns:** Added Smooth & Snappy page-turn feels with quintic glide physics.

### Improved
- **Faster chapter opens & decoding:** Added cached cold-open, progressive image decode, native Android WebP/downscaled tall-strip tiling, and CPU-side border-crop detection.
- **Memory & database stability:** Enabled `largeHeap` on Android, RAM-aware image cache sizing (`128–256 MB`), SQLite WAL tuning, and DB v6 normalized updates/metadata tables.
- **Cleaner reader entry:** Chrome now stays hidden when opening a chapter for an immediate full-bleed view.

### Fixed
- **Vertical mode previous-chapter swipe:** Fixed pulling down past the top of a chapter in vertical/manhwa mode snapping back instead of switching to the previous chapter.
- **Reader & AniList reliability:** Fixed zoom, offline chapter handling, chapter-index edge cases, and cached AniList avatars locally.
