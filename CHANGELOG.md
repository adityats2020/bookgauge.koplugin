# Changelog

All notable changes to `bookgauge.koplugin` will be documented in this file.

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
