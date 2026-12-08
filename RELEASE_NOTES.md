## What's Changed

### Reader & Performance
- **Smoother 60/120Hz page turns:** Added Smooth & Snappy page-turn feels with Mihon-style quintic glide physics, fixing snap-physics overrides and eliminating micro-stutter on swipes.
- **Faster chapter opens & decoding:** Added cached cold-open, progressive image decode, native Android WebP/downscaled tall-strip tiling, and CPU-side border-crop detection (removing GPU readbacks).
- **Better memory stability:** Enabled `largeHeap` on Android and added RAM-aware image cache sizing (`128–256 MB` by device RAM) to prevent background kills on 4–6 GB devices.
- **Cleaner reader entry:** Chrome now stays hidden when opening a chapter for an immediate full-bleed view.
- **Faster database & download queue:** Added SQLite WAL tuning, DB v6 normalized updates/metadata tables, orphan row cleanup, and lazy virtualization for large download queues.

### Library & Background Updates
- **Background library updates:** Added scheduled background update checks with per-status filtering, hiatus backoff, VPN/battery constraints, and grouped OS notifications with the Koma icon.
- **Host-windowed downloads & repo polish:** Improved download scheduling per host and refined the extension repository UI.

### Fixes
- **Vertical mode previous-chapter swipe:** Fixed pulling down past the top of a chapter in vertical/manhwa mode snapping back instead of switching to the previous chapter.
- **Reader reliability:** Fixed zoom, offline chapter handling, and chapter-index edge cases.
- **AniList & Suggestions:** Cached AniList avatars locally and decoupled Suggestions from blocking core views.
