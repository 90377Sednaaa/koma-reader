# Handoff — Backup & Restore plan

> Written 2026-12-04. Hand this file to any agent picking up the work.
> It is the **state of the plan**, not a wishlist: everything under "Shipped"
> is in the tree and covered by tests. Everything under "Remaining" is not.

---

## 0. Read this first

**The audit document does not exist in this repo.** Earlier notes reference
`koma_vs_mihon_audit_and_implementation_plan.md`; it was supplied in a prior
conversation and was never committed. Do not go looking for it. This file is
the surviving record of it — where this file and your own inference disagree,
this file wins.

**Koma** is a 100% local-first Flutter + Kotlin Android manga reader, a
Mihon/Tachiyomi-compatible client. It writes `.tachibk` files that Mihon can
read and reads Mihon backups. The whole plan is about making that round trip
lossless in both directions.

---

## 1. Non-negotiables

### Verification gates (from `AGENTS.md`)

```bash
flutter analyze
flutter test
cd android && gradle :app:testDebugUnitTest     # only if Kotlin changed
```

If `HTTP_PROXY`/`HTTPS_PROXY` are exported, prefix `flutter test` with
`NO_PROXY=localhost,127.0.0.1` or `flutter_tester`'s localhost WebSockets get
intercepted and unrelated tests fail.

### Repo conventions that will bite you

- **`dart format` is NOT enforced.** The tree is unformatted. Running it
  produces a huge unrelated diff. Gate on `flutter analyze` + tests only.
- **`.gitattributes` forces `eol=lf` in the index**; the working tree is CRLF.
- **Never bundle built-in site scrapers, site headers, or default extension
  repo URLs.** `MihonExtensionService` starts with an empty repository list.
- **`version:` in `pubspec.yaml` must stay in sync** with
  `_version`/`_buildNumber` in `lib/services/app_version_service.dart`.

### Design context

`.impeccable.md` holds the product's design context (users, tone, anti-
references, five principles). Read it before touching UI. Tone is
**precise · calm · tactile**; never dim or hide a user's own library to make a
state look tidy.

---

## 2. Shipped

### Phase 0 — UX / a11y patch

- Chip contrast across all 9 presets × 2 brightnesses
  (`lib/theme/app_theme.dart`). `chipTheme.secondaryLabelStyle` is a **no-op**
  on `RawChip` in Flutter 3.47 — only `labelStyle` is read.
- `BackupScreen` state isolation: `_BackupOp` enum + three notice slots
  (`_exportNotice` / `_importNotice` / `_autoNotice`) + `_NoticeTone`. Replaced
  a single shared `_busy`/`_status` pair.

### Phase 1a — canonical bookmark keys

Two bugs, not one, both in `lib/services/backup/backup_sources.dart`:

1. `bookmarkFromMihon` built `'$prefix$sourceKey'` raw, while every other
   writer goes through `Bookmark.keyFor` → `sanitizeDocumentKey` (escapes `/`
   and `%`). Restores therefore created duplicates instead of merging.
2. `keyPrefixForSource('local')` returned `'loc'`, but `LocalSource.keyPrefix`
   is `'local:'`. **Every** restored local title missed the row already on
   disk. This must stay identical to `ChapterSource.keyPrefix`.

Helpers added: `canonicalBookmarkKey(Bookmark)`, `rekeyedBookmark(Bookmark, key)`
(needed because `copyWith` deliberately cannot change a key),
`canonicalKeyForSource`, `legacyKeyForSource`.

### Phase 1b — one-time dedupe migration

`lib/services/backup/library_key_migration.dart`. Collapses each
legacy/canonical pair into one canonical row and moves **every** tier that
references a bookmark key onto it: reading log, update baselines, mutes,
per-series reader modes, device-local progress, downloads (registry **and**
the on-disk directory — `sanitize()` maps the two key forms to different dirs).
Journalled, so it resumes if interrupted.

### Phase 1c — stub sources, counts, batching

**Stub sources.** A restore no longer drops a title whose extension isn't
installed. `sourceIdForMihonId(..., allowUninstalled: true)` keeps it under its
original source; `RestorePlan.stubSources` records the extension's name.

- `lib/models/stub_source.dart`, `lib/services/stub_source_store.dart` (KV
  `stub_sources_v1`). The store supplies only the **label** — "is this a stub?"
  is always derived live via `isMissingSource(sourceId, installedIds)` in
  `lib/screens/library/library_grid.dart`, so installing the extension clears
  the marker with no migration and a stale entry can never mislabel a real
  source.
- Library tile: 24×24 icon-only `extension_off_rounded` chip, **bottom-left**
  (top-left is count badges, top-right is the tracker badge).
- Detail screen: `_MissingSourceBlock` replaces what used to be a *silently
  empty chapter card with an enabled Continue FAB*. Copy names the extension,
  reassures, then offers one primary action. FAB gated on
  `missingSourceId == null`.

**Count invariant.** `_planFor` used to replace a row already present in
`savedWrites` **and** do `merged++`. The extras path that caused it was deleted
with the auto-resolve flow, so `added + merged == savedWrites.length` now holds
by construction. A debug `assert` in `_planFor` guards it.

**Batch writes.** Three O(n²) loops in `_applyPlan` (each row re-encoded a whole
JSON blob) became single writes: `ReadEventStore.recordAll`,
`ReaderPrefsStore.setModes`, `UpdateKnownStore.putAll`. Note `putAll` is
**monotonic** — restoring an older backup must never lower a baseline and
re-announce chapters.

### Phase 2 — complete

**Per-chapter progress — done.** `KomaDatabase` is schema **v2** with a
`chapters` table keyed `(bookmark_key, chapter_id)`:

```
name, number, scanlator, read, bookmarked, last_page_read,
source_order, date_upload_ms, last_read_ms, read_duration_ms
index on (bookmark_key, source_order)
```

- `lib/models/chapter_record.dart` — model + Mihon merge semantics.
- `lib/services/chapter_store.dart` — `forBookmark`, `forBookmarks` (chunked at
  500 for SQLite's bound-variable cap), `pageProgress`, `readChapterIds`,
  `upsertAll`, `setRead`, `setBookmarked`, `setPage`, `recordReading`,
  `clearFor`, `rekey`, `deleteAll`.
- `onUpgrade(1→2)` backfills read state from the `saved_bookmarks_v1` blob.
- Reader writes through `BookmarkProvider.saveProgress` → `_recordChapterProgress`
  (and the tail of `_saveLocalProgress`).
- Codec: `MihonBackupChapter` gained scanlator (3), bookmark (5), dateFetch (7),
  dateUpload (8), chapterNumber (9, **fixed32 float**, wire type 5).
- `MihonBackupManga.history` is a **list** of `MihonBackupHistory` (url 1,
  lastRead 2, readDuration 3) for repeated field 104 — it used to be one
  overwritten url+timestamp. This also seeds `ReadEventStore`, which fixed
  "a Mihon restore leaves Reading Stats and Unfold empty".
- `RestorePlan.chapters` flows through restore → apply → `ChapterStore`.

**Codec fields 105 / 106 — done.**
`update_strategy` (105) and `last_modified_at` (106) now round-trip.

- `Bookmark.updateStrategy` (`0` always update, `1` fetch once). **Nothing acts
  on it yet** — Koma has no update-strategy UI. It is carried so a Koma → Mihon
  export does not silently reset every title the user had set to "only fetch
  once". Do not delete it as dead weight; it is fidelity, not a feature.
- `MihonBackupManga.lastModifiedMs` feeds `Bookmark.updatedAt`, and
  `bookmarkFromMihon` **prefers 106 over the reading timestamp** — a reading
  event and a row modification are different things, and conflating them made
  merges pick the wrong side.
- `mergeBookmarks` takes the strategy from the newer row (a setting, not a
  position, so it follows `position`, not an OR).

**Per-extension settings — done.** Mihon stores these in
`SharedPreferences("source_<id>")` and exports them in `.tachibk` via root
protobuf field `105` (`BackupSourcePreferences`). Koma currently carries them
in the Koma field-50 JSON `sourcePrefs` tier (`sourceId -> {key: value}`) for
Koma ↔ Koma round trips with zero Kotlin changes; wiring root field `105` in
`backup_codec.dart` remains a future enhancement for Mihon ↔ Koma source
settings. Both channel methods (`getSourcePreferences` / `setSourcePreference`)
already existed — only the wiring was missing, so this touched no Kotlin.

- New `sourcePrefs` payload tier (`sourceId -> {key: value}`), omitted when
  empty. Values are stored without their UI descriptors (type/title/entries):
  those are re-derived from the extension at restore, and storing them would
  pin a backup to one version of a preference screen.
- `sourcePreferenceValue` is the one shape rule — a `multiselect` reports
  `values`, everything else `value`. Pure, so it is testable off-device.
- Restore writes per key through the native setter, which also fires the
  extension's own `onPreferenceChangeListener`.

**Two deliberate limits**, both inputs to Phase 3:
1. A stub's settings cannot be written (its extension is not installed), so
   they are dropped. Keep them and apply on install if this ever bites.
2. Settings apply on **merge** as well as replace, so an older backup can
   overwrite a newer setting. The scope banner should say so.

### Extras shipped alongside

- **Tracker mapping self-heal** — `TrackerProvider._absorbMappings` repairs a
  mapping whose `bookmarkKey` is the exact pre-fix shape
  (`legacyKeyForSource`) and persists it. Deliberately does **not** repair
  "any key that isn't canonical": a key that differs because the title moved
  to another source is legitimate.
- **Resolver repurposed** — the restore-time resolver and its sheet were
  deleted (~500 lines). `lib/services/source_matcher.dart` (`SourceMatcher`)
  now powers an on-demand **"Match to another source"** action on the detail
  screen's missing-source state. `migrateToSource` drops
  `completedChapterIds` (chapter ids belong to the old source) but keeps
  `lastChapterIndex` + `page`, and merges with any existing row at the target
  key.
- **Home header logo is vector** — `assets/logo/koma_mark.svg` (1.8 KB, traced
  from `Koma.png`, IoU 0.983) + `lib/widgets/koma_mark.dart`. Transparent,
  tinted to `textPrimary`, 30px (below ~28 the hairline orbit collapses).

### Phase 3 — complete

1. **Selective create/restore options** — `BackupSelection` in `backup_model.dart`
   drives `FilterChip` toggles (`Local progress`, `History`, `Trackers`,
   `Extension settings`) on both `_ExportCard` and the restore preview sheet.
2. **Scope banner** — `_previewAndConfirm` renders a factual scope banner
   (`backup_scope_banner`) distinguishing Koma full backups from Mihon-only
   backups and warning when Merge mode will overwrite extension settings.
3. **Grouped missing-source warnings** — `groupedMissingSources(plan)` collapses
   missing extensions into one row per extension with title counts
   (`backup_missing_sources_group`).
4. **Import button hierarchy** — `_ImportCard` keeps `Restore backup` as the
   single primary CTA, with a secondary `Restore latest snapshot` button when
   local snapshots exist and subtle `TextButton` rows in `_AutoBackupCard`.

### Phase 4 — `BookmarkStore` migrated (schema v3)

`KomaDatabase` is now schema **v3** with a relational `bookmarks` table
(`key TEXT PRIMARY KEY, payload TEXT NOT NULL, updated_at_ms INTEGER`).
`BookmarkStore` keeps its public API identical while performing single-row
upserts/deletes and batch commits against SQLite, with an `onUpgrade(2→3)`
backfill from `kv_store`'s `saved_bookmarks_v1` blob and automatic
`SharedPreferences` fallback for headless tests.

### Audit fixes & Phase 1/2 edge cases (1.0.2)

- `_backfillChapters()` passes `read: false` for unfinished `lastChapterId` rows.
- `writeSaved()` no longer increments `mergedCount` when folding a duplicate key
  in-place, preserving `addedCount + mergedCount == savedWrites.length`.
- `LibraryKeyMigration` accepts `ChapterStore` (wired in `main.dart`) and
  re-keys `chapters` alongside all other dependent stores.
- `AutoBackupService` forwards `chaptersByKey` through `writeSnapshot()` to
  `encodeBackupFileAsync`, and `runStartupBackupIfDue` collects `chaptersByKey`
  and `sourcePreferences`.
- Standalone `.json` backups carry `chapters` (`ChapterRecord` rows).
- Mihon `favorite == false` entries route to `localWrites` instead of `savedWrites`.
- Mihon `BackupTracking` (AniList) imports into `plan.trackerMappings`, and
  `backup_codec.dart` falls back to legacy field 3 (`mediaIdInt`).
- `BackupCategory.order` (field 2) sorts decoded categories, and `_applyPlan`
  persists `plan.categoriesSeen` into `BookmarkProvider`.
- Replace-mode wipe clears secondary stores (`ReadEventStore`,
  `UpdateKnownStore`, `StubSourceStore`, `MihonMemoStore`, `TrackerProvider`),
  `restoreLocalRows` uses batched `LocalProgressStore.upsertAll`, and the
  Replace chip + Apply button use `AppColors.danger`.

---

## 3. Remaining

### Optional future enhancements

- **Mihon ↔ Koma source settings (proto field 105):** Wire root protobuf field
  `105` (`BackupSourcePreferences`) in `backup_codec.dart` so extension settings
  also transfer directly from/to Mihon `.tachibk` files.
- **Remaining five KV blob stores:** `DownloadStore`, `ReadEventStore`,
  `LocalProgressStore`, `UpdatesStore`, and `LocalTrackerRepository` remain in
  `kv_store` until collection sizes warrant dedicated tables.

---

## 4. Traps already hit — do not rediscover these

1. **`saveProgress` must update memory synchronously.** Awaiting anything
   before the optimistic in-memory write breaks its contract and fails 7 tests
   in `bookmark_progress_test.dart`. Chapter writes go **after**
   `_writeProgress`, in `_recordChapterProgress`.
2. **`inMemoryDatabasePath` is cached per factory.** Every `KomaDatabase`
   instance shares one `:memory:` DB, so tests leak into each other. Use a
   unique temp file per test (see `test/chapter_store_test.dart`).
3. **Never `batch().commit()` inside `onUpgrade`.** It already runs in a
   transaction and a nested batch is not portable across sqflite
   implementations; the `catch` would hide the failure and leave the table
   silently empty. Insert sequentially.
4. **`upsertAll` folds duplicate chapter ids within one batch** before
   writing. A Mihon backup can list the same chapter URL twice; without the
   fold the last write wins and the merge is lost.
5. **`setPage` is monotonic in time, `recordReading` is not.** A late-finishing
   old session must not rewind a newer position (restores), but a live rewind
   must stick (reader).
6. **A source that throws must not fail a search.** `SourceMatcher.searchAll`
   skips it; one dead extension must not hide the others.
7. **`BookmarkProvider.remove` must NOT clear chapter rows** — unsaving a title
   would lose progress that `_progressMemory` exists to preserve. This is why
   matching a stub leaves orphan rows (see below).

---

## 5. Known issues, not in any phase

- **Two pre-existing test flakes**, both pass in isolation:
  `download_service_test` "politeness" (fails only under full-suite load) and
  `detail_download_ui_test` multi-select (`flutter_cache_manager` pending
  timer). Unrelated to any of this work.
- **Orphaned chapter rows.** Matching a stub removes the bookmark but leaves
  its `ChapterStore` rows under the old key. Nothing references them. A sweep
  over "chapter keys with no bookmark" would collect them — do it in the
  migration framework, not ad hoc.
- **`assets/logo/Koma.png` (202 KB) is still used in four places**:
  `BrandLogo` (profile + onboarding), `unfold_home_banner`,
  `unfold_replay_poster`, `profile_screen`. The SVG is ready; those call sites
  have not been migrated.

---

## 6. Current state

```
flutter analyze  → No issues found
flutter test     → 1671 tests (1 known flake, passes in isolation)
```

Schema version: **3**. Backup payload schema: see `kKomaBackupSchemaVersion`.

Files created by this work:

```
lib/models/chapter_record.dart
lib/models/stub_source.dart
lib/services/chapter_store.dart
lib/services/stub_source_store.dart
lib/services/source_matcher.dart
lib/services/backup/library_key_migration.dart
lib/screens/detail/widgets/match_source_sheet.dart
lib/widgets/koma_mark.dart
assets/logo/koma_mark.svg
.impeccable.md
```

Files deleted:

```
lib/services/backup/backup_unsupported_resolver.dart
test/services/backup_unsupported_resolver_test.dart
_UnresolvedSourcesSheetContent (inside lib/screens/backup/backup_screen.dart)
```

---

## 7. Suggested order for the next agent

1. **Release 1.0.1.** Phase 2 is complete, so "a Koma backup is lossless" is
   now true. Do the manual smoke test first (see below), then tag.
2. **Phase 3** — design work. Do it when you can actually look at the screens.
3. **Phase 4** — `BookmarkStore` only. Leave the other five as blobs until
   something forces the issue.

### Smoke test before tagging 1.0.1

Tests prove units, not the app - it has never been launched with this work.
Check, on a device:
- Restore a real Mihon `.tachibk`: no duplicate titles, progress intact.
- A title from an uninstalled extension: cover badge, explained detail state,
  Continue disabled, "Match to another source" reachable.
- Per-chapter resume: read ch.1 to p.17 and ch.2 to p.4, reopen - both hold.
- **Launch on a device that already holds a v1 database** and confirm the
  `onUpgrade` backfill kept read state. Tests build a v1 DB synthetically; they
  never exercise the real file a dev build leaves behind.
- Set an extension preference, export, wipe, restore - the setting survives.

Do not start Phase 4 before Phase 2: Phase 2 changes what a bookmark row
carries, and migrating a shape twice is wasted work.
