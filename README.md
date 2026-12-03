# Koma

**Your manga, your library.** A fast, local-first, open-source Android manga and comic reader built with Flutter and Kotlin.

[![Latest Release](https://img.shields.io/github/v/release/90377Sednaaa/koma-reader?label=Download%20Latest&style=flat-square)](https://github.com/90377Sednaaa/koma-reader/releases/latest)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg?style=flat-square)](LICENSE)

> **Disclaimer:** Koma is a general-purpose reader client. It **hosts no content**, **ships with no built-in online sources or extension repositories**, and has **no affiliation with any content providers or third-party extension repositories**. You are solely responsible for the local files and any third-party repositories you choose to configure.

---

## Key Features

- **Local Manga Reader (`LocalSource`):** Read your own `.cbz`, `.zip`, and image-folder manga offline out of the box with zero setup or account required.
- **AniList-First Tracking & Metadata:** Official AniList OAuth two-way progress sync, canonical cover/synopsis enrichment, and AniList library import.
- **Customizable Reader:** Left-to-Right, Right-to-Left, Webtoon/Vertical strip, double-page spreads, crop/fit modes, volume-key navigation, and per-series reader overrides.
- **100% Local-First Library:** Stored on-device in SQLite with custom drag-to-reorder categories, offline chapter downloads, `.tachibk` backup/restore, Reading Stats, and **Koma Unfold** reading recaps.
- **Optional User-Supplied Extensions:** Compatible with standard Mihon extension repositories that you add manually, including SHA-256 package signature verification and WebView session handling.
- **Private & Clean:** No user accounts, no cloud backend, no ads, and no telemetry.

---

## Building from Source

### Prerequisites
- Flutter `3.47.0` (Dart SDK `^3.13.0`)
- Java 17 + Android SDK (for Android builds & Kotlin unit tests)

### Local Setup

```bash
flutter pub get
```

*(Optional)* To enable AniList OAuth in your own build, register an OAuth application on AniList with redirect URI `koma://anilist`, copy `anilist_secrets.example.json` to `anilist_secrets.json`, and fill in your credentials:

```json
{
  "ANILIST_CLIENT_ID": "YOUR_ANILIST_OAUTH_CLIENT_ID",
  "ANILIST_CLIENT_SECRET": "YOUR_ANILIST_OAUTH_CLIENT_SECRET"
}
```

### Verification & Building APKs

```bash
# Static analysis & Dart/Flutter tests
flutter analyze
flutter test

# Android Kotlin unit tests
cd android && gradle :app:testDebugUnitTest && cd ..

# Build release APKs (omit --dart-define-from-file if building without AniList OAuth)
flutter build apk --release --split-per-abi --dart-define-from-file=anilist_secrets.json
```

---

## Contributing & Support

Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening an issue or pull request.

**Policy note:** Issues, discussions, or pull requests that link to, recommend, or request built-in scrapers, third-party extension repositories, or copyrighted content will be closed immediately.

---

## Credits & License

- Inspired by and compatible with [Mihon](https://github.com/mihonapp/mihon) / Tachiyomi extension and `.tachibk` backup formats.
- See [NOTICE](NOTICE) and **Profile → About Koma → Open source licenses** inside the app for full third-party attributions.
- Licensed under the [Apache License 2.0](LICENSE).
