# AGENTS.md — Engineering Guidelines for `bookgauge.koplugin`

## Project Overview
`bookgauge.koplugin` is a standalone KOReader Lua plugin for browsing ebooks by Genre, Effort to Read, Pace, Themes, and spoiler-free Mood (with cached offline browsing). See [SPEC.md](SPEC.md) for architecture and metadata schema.

## KOReader Lua / LuaJIT Rules
1. **Always free `Blitbuffer`s:** Any `ImageWidget` initialized with `BookInfoManager:getBookInfo(path, true).cover_bb` MUST set `image_disposable = true`. Screens (`InputContainer` subclasses) MUST implement `onCloseWidget()` to call `self[1]:free()`.
2. **`InputContainer` has no `:clear()`:** Free `self[1]` explicitly before rebuilding UI; only `VerticalGroup`/`HorizontalGroup` have `:clear()`.
3. **Pass children into `VerticalGroup:new(tbl)`:** Do not `table.insert` into a `VerticalGroup` after construction.
4. **Guard optional integrations with `pcall`:** Never assume `sui_quickactions` (SimpleUI) or `bookinfomanager` (CoverBrowser) is installed; always wrap `require(...)` and `QA.register(...)` in `pcall`.
5. **Preserve portability:** Never hardcode device-specific paths (`/sdcard/NOOK`, `/mnt/us`, etc.). Always use `DataStorage:getSettingsDir()`, `G_reader_settings:readSetting("home_dir")`, and `ReadHistory.hist`.
6. **`dc:description` newlines:** KOReader collapses `\n` into spaces when caching EPUB descriptions. Never rely solely on `[^\r\n]+` to delimit fields inside `info.description`.
7. **`LuaSettings` files:** Always write with Unix LF line endings and valid Lua table syntax (`return { ["key"] = value }`). Never push settings files while KOReader is running (stop KOReader first or it will overwrite on flush).

## Security & Release Hygiene
* **Never commit secrets or tokens** (`api_keys.lua`, `hardcover_config.lua`, `bookgauge.lua`, or any personal API keys).
* **Keep `debug_mode` default `false`** in `bg_store.lua` so public releases never show the debug tier switcher badge unless explicitly enabled in local settings.

## Verification Commands
* **Python unit tests:**
  ```bash
  python -m unittest discover -s tests -v
  ```
* **ADB end-to-end UI tests (Android/Nook connected via USB):**
  ```bash
  adb shell svc power stayon usb
  python scripts/adb_test_bookgauge.py
  adb shell svc power stayon false
  ```
* Always check `/sdcard/koreader/crash.log` and `/sdcard/koreader/bookgauge_err.txt` are absent after device tests.
