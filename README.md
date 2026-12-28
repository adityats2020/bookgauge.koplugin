# BookGauge (`bookgauge.koplugin`)

<p>
  <img src="https://img.shields.io/badge/KOReader-Plugin-222?style=flat" height="20" alt="KOReader Plugin" />
  <img src="https://img.shields.io/badge/License-MIT-222?style=flat" height="20" alt="MIT License" />
  <img src="https://img.shields.io/badge/Platforms-Kobo%20%7C%20Kindle%20%7C%20PocketBook%20%7C%20Android-555?style=flat" height="20" alt="Platforms" />
  <img src="https://img.shields.io/badge/Browsing-Cached%20Offline-333?style=flat" height="20" alt="Cached Offline Browsing" />
</p>

A clean, modern **KOReader** plugin to quickly gauge and pick your next book by **Genre**, **Effort to Read** (`1/5–5/5`), **Pace**, **Themes**, and **spoiler-free Mood** — designed for grayscale e-ink screens and compatible with **SimpleUI**, **Bookshelf**, and **native KOReader**.

## Screenshots

| Browse by Genre | Browse by Pace | Browse by Collections |
| :---: | :---: | :---: |
| ![Genres](screenshots/genres.png) | ![Pace](screenshots/pace.png) | ![Collections](screenshots/collections.png) |

| Tier 1: Zero-Setup | Tier 2: Hardcover Community | Tier 3: Full AI Experience |
| :---: | :---: | :---: |
| ![Tier 1](screenshots/tier1_books.png) | ![Tier 2](screenshots/tier2_books.png) | ![Tier 3](screenshots/tier3_books.png) |

| Hold-to-Preview & Collections | Bookshelf Coexistence |
| :---: | :---: |
| ![Hold Preview](screenshots/hold_preview.png) | ![Bookshelf Coexistence](screenshots/bookshelf_coexistence.png) |

---

## Features

* **Modern Borderless E-Ink UI:** Clean 2-column cover-strip grids for categories and full-width hairline-separated book rows (3 per page) with zero text clipping or cover-overlay clutter.
* **Dynamic Categorization:** 1-tap top bar to browse by **Genres** (or **Collections** / **Topics**), **Effort to Read** (`1/5–5/5`), **Pace**, **Authors**, **Length**, or **Currently Reading & Recent**.
* **Hold-to-Preview & Shared Collections:** Long-press any book row for full details, **Add / Remove Collection** (synced with native KOReader `ReadCollection`, SimpleUI, and Bookshelf), or **Open Book**.
* **Unread Filter & Paging:** Toggle `All` / `Unread ✓` in the footer, tap `Page X / Y` to jump to any page, or turn pages with swipes and hardware page buttons.
* **Automatic & On-Demand Wi-Fi Sync (Non-Destructive):** When Wi-Fi is already connected, new books auto-sync silently in the background (`Auto-Sync New Books`). When offline with unsynced books, BookGauge shows a `Sync (N)` footer badge and a 1-time **Enable Wi-Fi & Sync** prompt. All metadata is cached in `koreader/settings/bookgauge_cache.lua` without modifying your EPUB files.
* **Cached Offline Browsing:** Once book metadata is cached in `bookgauge_cache.lua` or KOReader's `bookinfo_cache.sqlite3`, browsing genres, moods, and covers works offline without Wi-Fi.
* **Works With Any KOReader UI:**
  * **Native KOReader:** Opens from **Top Menu → Tools → Book Mood Browser**, or bind **Book Mood Browser** (`bookgauge_open`) in **Gesture Manager**.
  * **SimpleUI (optional plugin):** Automatically registers via SimpleUI's `QA.register(...)` API so you can pin **Moods** to your Bottom Bar or Quick Actions with 1 tap (no file patching).
  * **Bookshelf (optional plugin):** Bookshelf doesn't have a separate "Library" button (its wooden shelf *is* the home screen). Open BookGauge from Bookshelf's bottom-left **`☰` Start Menu → Tools → Book Mood Browser**, or pin **Book Mood Browser** (`bookgauge_open`) in **Bookshelf Settings → Start menu** / **KOReader Gesture Manager**. Collections stay shared via KOReader `ReadCollection`.

---

## 3-Tier Metadata Experience

| Tier | Setup Required | Top Bar Tabs | What Each Book Row Shows |
| :--- | :--- | :--- | :--- |
| **Tier 1: Zero-Setup** | None (works out of the box) | `Genres · Length · Authors · Reading` | Cover, Title/Author, Reading Time / Length bucket, Genre/Sub-Genre, topics & blurb |
| **Tier 2: Hardcover** | Free Hardcover.app token + **Sync Metadata over Wi-Fi** | `Genres · Pace · Moods · Authors · Reading` | Adds community-voted **Pace** and **Mood tags** |
| **Tier 3: Full AI** | BYO Gemini / OpenAI / Claude key + **Sync Metadata over Wi-Fi** | `Genres · Effort · Pace · Authors · Reading` | Adds **`Effort to Read: 1/5–5/5 (<reason>)`**, **3 Themes**, and a **plain-English, spoiler-free Mood** |

> **Tip:** Tier 1 works immediately using EPUB metadata cached by KOReader's built-in **Cover Browser** plugin (and optional Open Library Wi-Fi lookup). To populate Tier 2 or Tier 3 metadata for existing books, enter your token in **Configure Tokens (Tier 2 & 3)** and run **Sync Metadata over Wi-Fi**.

---

## Installation

1. Download **`bookgauge.koplugin.zip`** from [**GitHub Releases**](https://github.com/adityats2020/bookgauge.koplugin/releases) *(do not use GitHub's green "Code → Download ZIP" button, as that adds a branch suffix KOReader ignores)*.
2. Unzip it so you have a `bookgauge.koplugin` folder containing `main.lua` directly inside it (`bookgauge.koplugin/main.lua`).
3. Copy `bookgauge.koplugin` into your KOReader `plugins/` folder over USB:
   * **Kobo:** `<Kobo USB drive>/.adds/koreader/plugins/bookgauge.koplugin/` *(Note: `.adds` is hidden — press `Cmd+Shift+.` on Mac or enable **Hidden items** in Windows Explorer)*
   * **Kindle:** `<Kindle USB drive>/koreader/plugins/bookgauge.koplugin/` *(path on device: `/mnt/us/koreader/plugins/bookgauge.koplugin/`)*
   * **Android / Nook:** `Internal Storage/koreader/plugins/bookgauge.koplugin/` *(path on device: `/sdcard/koreader/plugins/bookgauge.koplugin/`)*
4. Safely eject USB and **restart KOReader**.
5. Make sure your books folder is set as **Home** in KOReader (long-press your books folder → **Set as Home**), since BookGauge scans your KOReader Home directory (`EPUB, KEPUB, MOBI, AZW3, PDF, FB2, CBZ, DJVU`).
6. Open it from **Top Menu** *(swipe down from top)* **→ Tools (wrench) → Book Mood Browser → Open Book Mood Browser** (if missing, check **Tools → More tools → Plugin management**).

### Installation & Settings Screenshots

| Tools Menu Entry | How Your Library Is Grouped (`Genre Source`) | Configure Tokens (Tier 2 & 3) |
| :---: | :---: | :---: |
| ![Tools Menu](screenshots/install_tools_menu.png) | ![Genre Source](screenshots/settings_genre_source.png) | ![Configure Tokens](screenshots/settings_tokens.png) |

---

## Grouping Your Library (`Genre Source`)

You **do not** need to manually organize folders to use BookGauge. Choose how your first tab is grouped under **Tools → Book Mood Browser → Genre Source**:
* **Folders** *(default)*: Uses your existing `Genre/` (and optional `Genre/Sub-Genre/`) folders if you already sort files that way. If your books are in one flat folder with no subfolders, BookGauge **automatically falls back to Book Tags** so you still get genre tiles instead of a single flat list.
* **Book Tags** *(automatic — zero folder setup)*: Automatically groups books using genres fetched by **Sync Metadata over Wi-Fi** (Open Library, Hardcover, or AI) and your EPUBs' built-in subject/Calibre tags. Recommended if you use Calibre's default `Author/Book.epub` folders.
* **Collections**: Uses your existing KOReader / SimpleUI / Bookshelf collections as the first tab (**Collections**). Falls back to **Genres** automatically if all collections are empty.

---

## Setting Up Tier 2 & Tier 3 (Tokens & Wi-Fi Sync)

### Already Using Hardcover or AI Assistant Plugins? (Zero Re-Entry)
You **do not** need to re-enter API keys if you already use other KOReader plugins. `bookgauge.koplugin` automatically discovers existing tokens in this order:
1. **Plugin settings:** `koreader/settings/bookgauge.lua`
2. **Shared keys file:** `koreader/settings/api_keys.lua` (see [`api_keys.example.lua`](api_keys.example.lua))
3. **Existing Hardcover plugins:** `plugins/hardcoverapp.koplugin/hardcover_config.lua` or `settings/hardcoversync.lua`
4. **Existing AI Assistant plugin:** `plugins/assistant.koplugin/configuration.lua` or `settings/assistant.lua`

Tap **Tools → Book Mood Browser → Configure Tokens (Tier 2 & 3) → Detected Credentials Status** to verify your keys were auto-detected, then run **Sync Metadata over Wi-Fi**.

### Manual Setup: Tier 2 (Hardcover Community — Free)
1. Create or sign in to a free account at [**Hardcover.app**](https://hardcover.app/).
2. Open [**Hardcover API Settings**](https://hardcover.app/account/api) and copy your personal API token.
3. In KOReader, open **Top Menu → Tools → Book Mood Browser → Configure Tokens (Tier 2 & 3) → Set Hardcover Token (Tier 2)** and paste your token.
4. Run **Sync Metadata over Wi-Fi** to fetch community-voted **Pace** and **Mood** tags.

### Manual Setup: Tier 3 (Full AI Experience — BYO API Key)
1. Get an API key from your preferred provider:
   * **Google Gemini (free tier available):** [**Google AI Studio — Get API Key**](https://aistudio.google.com/app/apikey)
   * **OpenAI:** [**OpenAI Platform — API Keys**](https://platform.openai.com/api-keys)
   * **Anthropic Claude:** [**Anthropic Console — API Keys**](https://console.anthropic.com/settings/keys)
   * **Ollama (local / self-hosted, free):** [**Ollama**](https://ollama.com/) *(set `ai_provider = "ollama"` and `base_url` in `koreader/settings/api_keys.lua`)*
2. In KOReader, open **Top Menu → Tools → Book Mood Browser → Configure Tokens (Tier 2 & 3) → Set AI Provider & Key (Tier 3)** and enter your provider (`gemini`, `openai`, or `claude`) and key.
3. Tap **Detected Credentials Status** to confirm `Active Tier: T3: Full AI`, then run **Sync Metadata over Wi-Fi** *(caches `Genre`, `Effort to Read`, `Themes`, and spoiler-free `Mood` in `koreader/settings/bookgauge_cache.lua` without modifying EPUB files)*.

---

## Architecture & Docs

* See [SPEC.md](SPEC.md) for module architecture and metadata format details.
* See [CHANGELOG.md](CHANGELOG.md) for release notes.
* See [AGENTS.md](AGENTS.md) for contributor coding conventions.
