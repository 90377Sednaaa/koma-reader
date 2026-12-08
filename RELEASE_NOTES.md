## What's Changed

### Title Details
- **Unified scrolling chapter list:** Removed the collapsible Chapters accordion and nested scroll trap so chapters scroll smoothly with the rest of the page.
- **30-chapter pagination with top & bottom controls:** Capped chapter pages to 30 rows with matching page controls at both the top and bottom of the list.
- **Streamlined Jump to Page sheet:** Removed the numeric chapter search bar so page ranges can be picked in a single tap without opening the keyboard.
- **Single-line Genre chips & Tracker bar:** Converted genre chips and the Tracker / Status / Rate pills to single-line horizontally scrollable rows so items no longer orphan onto a second line, lifting the Chapters card cleanly above the FAB.

### Library & Chapter Updates
- **Consolidated update rules:** Removed the redundant **Skip On-Hold titles** toggle (now managed solely in **Statuses included in updates**), moved **Statuses included in updates** above **Smart Update Rules**, and narrowed **Skip finished or cancelled series** to publication status only so it never conflicts with user reading statuses.
- **Sync status visibility:** Added a **Last updated** indicator directly inside the **Automatic Schedule** card showing when the last chapter update sweep ran.

### Backup & Restore
- **Cleaner settings controls:** Replaced the Export `FilterChip` wrap with a compact vertical checklist and replaced the Automatic local backups pill wraps with labeled full-width segmented controls for **Frequency** and **Format**.
- **Consistent typography & snapshot rows:** Standardized headers, descriptions, and button labels onto `KomaText`, eliminated oversized inline `TextButton`s and `FittedBox`-shrunk text, and formatted local snapshots with human-readable timestamps and file sizes.
