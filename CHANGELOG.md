# Changelog

All notable changes to `bookgauge.koplugin` will be documented in this file.

## [0.3.0] - 2026-12-31

### Added
* **Minimal-Interference Background Sync (`> 10` books)**: First-open sync prompt now offers **Sync in Background** as the primary action, running batched AI (`8 books/call`) and Hardcover (`6 books/call`) requests while letting you keep browsing.
* **Live Footer Sync Status Pill & Popup**: While background sync runs, the footer pill updates live in-place (`Sync 24/1000` / `Sync Paused`), and tapping it (or `Sync Status (X/Y)` in Tools) opens a status dialog with `%`, active source, **Refresh View Now**, and **Pause Sync**.
* **Reading-Aware Auto-Pause & Auto-Refresh**: Background sync automatically pauses while a book is open in `ReaderUI`, resumes when you return, flushes progress after every batch, and automatically refreshes the Genres grid on completion.
* **CI Test Suite**: Bundled full LuaJIT runtime, security, layout, and 1,000-book scale tests (`tests/`) and ADB verification harnesses (`scripts/`) directly in the repo and wired `pytest` into GitHub Actions.

### Fixed
* **Large-library retry freeze**: Guarded `nonBlockingWait` inside `Trapper:wrap` so transient HTTP `429`/`503` retries never freeze the sync progress dialog.
* **Gemini `503` resilience**: Added `503`/`unavailable`/`overloaded` model fallback and prioritized `gemini-flash-lite-latest` with fallbacks (`gemini-4-hydrogen`, `gemini-3.5-flash-lite`).
* **First-impression polish**: Fixed stale `"Configure Tokens"` popup wording to `"Configure API Keys"`, restricted the Tier 1 upgrade tip banner to Tier 1 only, flushed negative-cache misses at end of sync, and normalized Android `BookInfoManager` cache lookup via `realpath`.

## [0.2.0] - 2026-12-30

### Added
* Responsive auto-fitting footer across 6" e-readers, 7"–7.8" e-readers, and tall phones (`20:9`).
* Unified Filter & Discover popups, nested/flat/sub-series grouping, and batched Hardcover/AI enrichment with negative caching.
* TLS peer verification (`data/ca-bundle.crt` + system CA fallback), secret scrubbing, and sandboxed config loading.

## [0.1.0] - 2026-12-28

### Added
* Modern borderless e-ink **Genre / Sub-Genre Grid** (2-column cover-strip cards) and **Book Mood Rows** (3 per page).
* Dynamic categorization switcher: **Genres** (or **Collections** / **Topics**), **Effort to Read (`1/5–5/5`)**, **Pace**, **Authors**, **Length**, **Moods**, and **Currently Reading & Recent**.
* **3-Tier Metadata Architecture** (Tier 1 Zero-Setup, Tier 2 Hardcover Community, Tier 3 Full AI Experience) with non-destructive on-device **Sync Metadata over Wi-Fi** (`bg_enrich.lua` → `settings/bookgauge_cache.lua`).
* **Shared Collections & Hold-to-Preview:** Long-press any book row for full details, `Open Book`, or `Add / Remove Collection` synced with KOReader `ReadCollection`, SimpleUI, and Bookshelf (plus `Manage Collections` with delete confirmation).
* **Unread Filter & Paging:** `All` / `Unread ✓` footer toggle, tap-to-jump `SpinWidget` pagination, swipe gestures, and hardware page-turn buttons.
* **Universal Token Auto-Discovery** across `settings/bookgauge.lua`, `settings/api_keys.lua`, `hardcoverapp.koplugin`, `hardcoversync.lua`, and `assistant.koplugin`.
* Native integration with **SimpleUI** (`QA.register`), **Bookshelf**, and **stock KOReader** (`Dispatcher` + Tools menu).
* `Blitbuffer` memory-safe cover rendering (`image_disposable = true` + `onCloseWidget` cleanup) and flat-library / empty-collections fallbacks.
