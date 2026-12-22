<div align="center">

<img src="assets/logo/koma_logo.svg" alt="Koma Logo" width="112" />

# Koma

**Your manga, your library.**

A fast, local-first, open-source Android manga and comic reader built with Flutter and Kotlin.

[![Latest Release](https://img.shields.io/github/v/release/90377Sednaaa/koma-reader?label=Release&style=flat-square&color=6E85F7)](https://github.com/90377Sednaaa/koma-reader/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/90377Sednaaa/koma-reader/ci.yml?branch=main&label=CI&style=flat-square)](https://github.com/90377Sednaaa/koma-reader/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/Platform-Android%207.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white)](#downloads--releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?style=flat-square&logo=flutter&logoColor=white)](#building-from-source)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue?style=flat-square)](LICENSE)

[Website](https://koma-site.sedna90377.workers.dev) • [Downloads & Releases](#downloads--releases) • [Koma Unfold](#koma-unfold) • [Features](#key-features) • [Build from Source](#building-from-source) • [Contributing](#contributing--support)

</div>

> [!IMPORTANT]
> **Disclaimer:** Koma is a general-purpose reader client. It **hosts no content**, **ships with no built-in online sources or extension repositories**, and has **no affiliation with any content providers or third-party extension repositories**. You are solely responsible for the local files and any third-party repositories you choose to configure.

---

## Koma Unfold

**Koma Unfold** turns your on-device reading log into a personal reading journal — computed **100% locally** with zero cloud tracking or analytics.

- **Yearly Unfold Stories** — Animated *"Your year in panels."* story recaps with total chapters, series read, top titles, top genres, reading personas, and shareable summary cards.
- **Monthly Unfold Digests** — Month-by-month breakdowns showing chapters read, estimated reading time, active days, top series, and Reading Highlights (such as *The Midnight Binger* and longest streak).
- **Milestones** — Custom collectible badges unlocked as you hit chapter, series, minute, and reading-streak milestones throughout the year.

<div align="center">
<table>
  <tr>
    <td align="center" width="33%">
      <img src="screenshots/unfold_yearly.jpg" alt="Koma Unfold Yearly Story" width="235" />
      <br />
      <sub><b>Yearly Unfold</b> — Animated year-in-panels story</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/unfold_monthly.jpg" alt="Koma Unfold Monthly Digest" width="235" />
      <br />
      <sub><b>Monthly Unfold</b> — Top manga &amp; reading highlights</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/unfold_milestones.jpg" alt="Koma Unfold Milestones" width="235" />
      <br />
      <sub><b>Milestones</b> — Streaks, chapters, series &amp; minutes</sub>
    </td>
  </tr>
</table>
</div>

---

## Downloads & Releases

Pre-built signed Android APKs are published on the [**GitHub Releases**](https://github.com/90377Sednaaa/koma-reader/releases) page with `SHA256SUMS.txt` checksums.

| Variant | Target Devices | Notes |
| --- | --- | --- |
| `arm64-v8a` | Modern 64-bit Android phones & tablets | **Recommended** — smallest install size |
| `armeabi-v7a` | Older 32-bit ARM Android devices | Legacy compatibility |
| `x86_64` | Android emulators / x86 tablets | Testing & Chromebooks |
| `universal` | Any Android architecture | Single APK if unsure |

You can also check for new releases directly inside the app via **Profile → About Koma → Check for updates**.

---

## Key Features

- **Local Manga Reader (`LocalSource`):** Read your own `.cbz`, `.zip`, and image-folder manga offline out of the box with zero setup or account required, including `ComicInfo.xml` metadata support.
- **Koma Unfold, Reading History & Stats:** Yearly stories, monthly digests, milestone badges, reading streaks, activity heatmaps, and day-grouped reading history with session durations computed strictly on-device.
- **Multi-Tracker Sync, 4-Source Suggestions & AniList Library Import:** Sync progress, statuses, and ratings across **AniList**, **MyAnimeList**, **Kitsu**, and **MangaUpdates** (multiple trackers can be linked simultaneously on the same title), enrich covers/synopses from AniList, browse free recommendations and related titles from all four databases side-by-side or individually, and use **one-tap AniList library import** to match your AniList titles against your configured sources and mark previously read chapters as read.
- **Unified Feed, Saved Searches & Headless Updates:** Toggle `Discover | Feed` in Search to pin up to 20 reorderable Popular, Latest, or saved-search rails with instant cached hydration; check updates natively in the background with grouped chapter alerts and an upcoming release calendar.
- **Customizable Reader & App Polish:** Left-to-Right, Right-to-Left, Webtoon/Vertical strip, double-page spreads (`Off`, `Smart Pan`, `Split Halves`), auto border crop, volume-key page turning, per-series reader overrides, adaptive cover theming, biometric/PIN app lock, and Android home-screen widgets.
- **100% Local-First Library & Mass Migration:** Stored on-device in SQLite with custom drag-to-reorder categories, offline chapter downloads with storage management, automatic & manual `.tachibk` / `.json` backup and restore, and a **Migrate library** hub for parallel batch migration with target priority and selective transfer flags.
- **Optional User-Supplied Extensions:** Compatible with standard Mihon extension repositories that you add manually, including SHA-256 package signature verification and WebView session handling.
- **Private & Clean:** No user accounts, no cloud backend, no ads, and no telemetry.

---

## Building from Source

### Prerequisites
- Flutter `3.50.4` (Dart SDK `^3.14.0`)
- Java 21 (JDK 21) + Android SDK (for Android builds, AGP 9.3 Lint & Kotlin unit tests)

### Local Setup

```bash
flutter pub get
```

*(Optional)* All four trackers (**AniList**, **MyAnimeList**, **Kitsu**, and **MangaUpdates**) and all four public suggestion sources work out of the box with zero build configuration using Koma's public OAuth client IDs (`koma://anilist` Implicit Grant and `koma://mal` OAuth2 PKCE). Forks or custom builds can optionally override them by copying `anilist_secrets.example.json` to `anilist_secrets.json` (no client secrets are required):

```json
{
  "ANILIST_CLIENT_ID": "YOUR_ANILIST_OAUTH_CLIENT_ID",
  "MAL_CLIENT_ID": "YOUR_MAL_OAUTH_CLIENT_ID"
}
```

### Verification & Building APKs

```bash
# Static analysis & Dart/Flutter tests
flutter analyze
flutter test

# Android Kotlin unit tests
cd android && ./gradlew :app:testDebugUnitTest && cd ..

# Build release APKs (omit --dart-define-from-file if building without AniList/MAL OAuth)
flutter build apk --release --split-per-abi --dart-define-from-file=anilist_secrets.json
```

---

## Contributing & Support

Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening an issue or pull request.

- **Bug reports & feature requests:** Use the structured forms under [**GitHub Issues**](https://github.com/90377Sednaaa/koma-reader/issues/new/choose), or tap **Profile → About Koma → Report a bug** in-app.
- **Policy note:** Issues, discussions, or pull requests that link to, recommend, or request built-in scrapers, third-party extension repositories, or copyrighted content will be closed immediately.

---

## Credits & License

- Inspired by and compatible with [Mihon](https://github.com/mihonapp/mihon) / Tachiyomi extension and `.tachibk` backup formats.
- See [NOTICE](NOTICE) and **Profile → About Koma → Open source licenses** inside the app for full third-party attributions.
- Licensed under the [Apache License 2.0](LICENSE).
