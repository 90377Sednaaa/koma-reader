# Contributing to Koma

Thank you for your interest in contributing to Koma!

## Content & Legal Policy

To keep this project safe and sustainable:

- **No built-in scrapers or site-specific code:** Pull requests that add built-in online content scrapers, site-specific CDN/hotlink headers, or default third-party extension repository URLs will not be accepted.
- **No extension repository links:** Do not post, request, or link to third-party extension repositories or copyrighted manga/comics in Issues, Discussions, or Pull Requests.
- **Original / properly licensed assets only:** Any artwork, icons, fonts, or screenshots added to the repository must be original or explicitly licensed under an Apache-2.0-compatible open license (e.g., CC0, CC-BY, MIT, OFL).

## Development Workflow

1. Fork the repository and create a topic branch from `main`.
2. Install dependencies:
   ```bash
   flutter pub get
   ```
3. Write or update tests covering your change.
4. Run all verification checks before opening a PR:
   ```bash
   flutter analyze
   flutter test
   cd android && gradle :app:testDebugUnitTest
   ```
5. Keep commits focused and descriptive.

## License

By contributing to Koma, you agree that your contributions will be licensed under the [Apache License 2.0](LICENSE).
