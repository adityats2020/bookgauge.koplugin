# BookGauge (`bookgauge.koplugin`) — Technical Specification

## 1. Goals & Non-Goals
* **Goal:** Provide a fast, borderless e-ink library browser for KOReader with cached offline browsing that helps readers pick their next book using structured **Pace**, **Effort to Read (`1/5–5/5` + reason)**, **Themes**, and **spoiler-free Mood**.
* **Non-Goals:**
  * Replacing KOReader's reader engine, file management operations (rename/delete), or full home-screen UIs like **SimpleUI** or **Bookshelf**.
  * Replicating 2-way reading tracker sync (Goodreads / StoryGraph / Hardcover progress sync — leave to dedicated plugins like `ShelfSync`).
  * Replicating reading statistics dashboards (streaks, daily charts — leave to KOReader's built-in Statistics / SimpleUI).
  * OPDS cloud browsing, fanfiction (AO3) downloading, or manga/comic readers.

## 2. Module Architecture

| File | Responsibility |
| :--- | :--- |
| `_meta.lua` | KOReader plugin descriptor (`name = "bookgauge"`, `fullname = "Book Mood Browser"`). |
| `bg_store.lua` | Portable `LuaSettings` persistence (`DataStorage:getSettingsDir()/bookgauge.lua` & `bookgauge_cache.lua`), portable library root (`G_reader_settings:readSetting("home_dir")`), `ReadHistory.hist` reader, universal credential auto-discovery, and debug tier override (`debug_mode` defaults to `false`). |
| `bg_meta.lua` | `BookInfoManager` wrapper (lazy cover extraction with `COVER_SPECS = { max_cover_w = 400, max_cover_h = 600 }`), OPF + `bookgauge_cache.lua` parsing, `ReadCollection` integration (`Collections` source), length/reading-time buckets, dynamic groupers, and Tier 1/2/3 card formatting. |
| `bg_enrich.lua` | On-device Wi-Fi enrichment client (Open Library for Tier 1, Hardcover GraphQL for Tier 2, Gemini / OpenAI-compatible APIs for Tier 3) writing non-destructively to `settings/bookgauge_cache.lua`. |
| `main.lua` | Borderless e-ink UI (`GenreGridScreen`, `BookCardsScreen`, Hold-to-Preview + Collection picker), `Dispatcher:registerAction("bookgauge_open", ...)`, optional SimpleUI `QA.register(...)` integration, and Tools menu settings. |

## 3. Embedded Metadata Schema (EPUB OPF)

Stored directly inside each EPUB's OPF `<metadata>` so KOReader caches everything offline in `bookinfo_cache.sqlite3`:

* **`dc:subject` (ordered):**
  1. `Pace: <Fast Pace | Medium-Fast Pace | Steady Pace | Slow-Burn>`
  2. `Effort to Read: <1-5>/5 (<Nuanced Reason>)` (e.g., `3/5 (Idea-Heavy)`, `4/5 (Long & Heavy)`)
  3. `<Theme 1>`, `<Theme 2>`, `<Theme 3>`
  4. `<Genre>`, `<Sub-Genre>`
* **`dc:description`:**
  ```text
  Mood: <Plain-English, spoiler-free mood sentence>
  Pacing: <Pace> | Effort to Read: <Effort>
  Themes: <Theme 1> · <Theme 2> · <Theme 3>
  ```
  *Note:* KOReader's EPUB metadata extractor collapses `\n` into spaces in `dc:description`. `bg_meta.lua` parses `Mood:` using `Mood:%s*(.-)%s*Pacing:` to prevent overflow.

## 4. 3-Tier Degradation & Credential Auto-Discovery

1. **Tier 1 (Zero-Setup):** Works immediately on any EPUB library using `home_dir`, `pages`/length buckets, `dc:subject` tags, and cleaned `dc:description`. Top tabs: `Genres · Length · Authors · Reading`.
2. **Tier 2 (Hardcover):** Activated when a Hardcover token is found in `settings/bookgauge.lua`, `settings/api_keys.lua`, `plugins/hardcoverapp.koplugin/hardcover_config.lua`, or `settings/hardcoversync.lua`. Top tabs: `Genres · Pace · Moods · Authors · Reading`.
3. **Tier 3 (Full AI):** Activated when an AI key is found in `settings/bookgauge.lua`, `settings/api_keys.lua`, `plugins/assistant.koplugin/configuration.lua`, or `settings/assistant.lua` (or when EPUBs already carry `Effort to Read:` / `Mood:` metadata). Top tabs: `Genres · Effort · Pace · Authors · Reading`.

## 5. Performance & Memory Invariants
* **No `Blitbuffer` leaks:** Every `ImageWidget` created from `BookInfoManager:getBookInfo(filepath, true).cover_bb` MUST pass `image_disposable = true`, and every screen widget MUST free `self[1]` in `onCloseWidget()` and before rebuilding UI.
* **No wasted cover decodes:** Dynamic grouping (`groupByEffort`, `groupByPace`, `groupByAuthor`, `groupByLength`, `groupByMoodTags`) MUST call `parseBookMeta(path, false)` (metadata-only, `get_cover = false`).
* **Flat-library safety:** `scanTopGenres(root)` falls back to an `"All Books"` tile when `root` has loose EPUBs without genre subfolders.

## 6. Compatibility & Verification
* **Verified UIs:** SimpleUI (`simpleui.koplugin`), Bookshelf (`AndyHazz/bookshelf.koplugin`), and Native KOReader.
* **Shared Collections:** Reads and writes KOReader's `ReadCollection` (`settings/collection.lua`) so collections created or edited in BookGauge stay synchronized with SimpleUI and Bookshelf.
* **Verification:** Tested on physical e-ink hardware (Nook GlowLight / Android KOReader) across responsive screen profiles, Native KOReader settings, Bookshelf coexistence, clean `.zip` release installs, and Collections management.

## 7. Future Roadmap & TODOs
- [ ] **Better Collections Integration (Later):** Deeper integration with native KOReader / SimpleUI / Bookshelf collections (`ReadCollection`) — e.g., 1-tap export of BookGauge Genres or Series into native collections, filtering by collection inside Mood Picker, and smoother bulk collection management.
- [ ] **Large-Library Scale & Stress Testing (1,000+ Books):** Benchmark and optimize scanning, indexing, and grouping for 1,000–5,000+ books (e.g., querying `bookinfo_cache.sqlite3` directly via SQL instead of per-file `lfs` + Lua loops, plus an automated synthetic 1,000-book stress test suite).
