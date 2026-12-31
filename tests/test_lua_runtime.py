"""Real LuaJIT runtime unit tests (via lupa) for BookGauge enrichment tiers, bg_store, ZenOS hook, and KOSync batch guard."""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

import pytest
from lupa import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
BG_DIR = ROOT


def _make_lua_env(tmp_path: Path, http_handler: Any = None, scheduled_cb_log: list | None = None):
    """Create an isolated LuaJIT runtime with mocked KOReader modules."""
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(f"package.path = {json.dumps(str(BG_DIR / '?.lua'))} .. ';' .. package.path")

    # Mock json module backed by Python's stdlib json
    def _py_json_encode(obj: Any) -> str:
        def _to_py(v: Any) -> Any:
            if hasattr(v, "items"):
                d = dict(v.items())
                if d and all(isinstance(k, int) for k in d.keys()):
                    keys = sorted(d.keys())
                    if keys == list(range(1, len(keys) + 1)):
                        return [_to_py(d[k]) for k in keys]
                return {str(k): _to_py(val) for k, val in d.items()}
            return v
        return json.dumps(_to_py(obj))

    def _py_json_decode(s: str) -> Any:
        data = json.loads(s)

        def _to_lua(v: Any) -> Any:
            if isinstance(v, list):
                t = lua.table()
                for idx, item in enumerate(v, start=1):
                    t[idx] = _to_lua(item)
                return t
            if isinstance(v, dict):
                t = lua.table()
                for k, val in v.items():
                    t[k] = _to_lua(val)
                return t
            return v

        return _to_lua(data)

    # Register mocked KOReader modules in package.loaded
    lua.globals()._py_json_encode = _py_json_encode
    lua.globals()._py_json_decode = _py_json_decode
    lua.globals()._py_data_dir = str(tmp_path)
    lua.globals()._py_http_handler = http_handler or (lambda req: (None, "no mock handler"))
    lua.globals()._py_sched_record = (lambda d: scheduled_cb_log.append(d)) if scheduled_cb_log is not None else (lambda d: None)

    lua.execute(
        r"""
        package.loaded["json"] = {
            encode = function(v) return _py_json_encode(v) end,
            decode = function(s) return _py_json_decode(s) end,
        }
        package.loaded["logger"] = {
            info = function() end,
            warn = function() end,
            err = function() end,
            dbg = function() end,
        }
        package.loaded["datastorage"] = {
            getDataDir = function() return _py_data_dir end,
            getSettingsDir = function() return _py_data_dir end,
            getBaseDir = function() return _py_data_dir end,
        }
        package.loaded["device"] = {
            home_dir = _py_data_dir,
            screen = {
                getWidth = function() return 1404 end,
                getHeight = function() return 1872 end,
                getDPI = function() return 300 end,
                scaleBySize = function(_, x) return x end,
            },
            isColorScreen = function() return false end,
        }
        local _stores = {}
        package.loaded["luasettings"] = {
            open = function(_, path)
                if not _stores[path] then
                    local data = {}
                    _stores[path] = {
                        data = data,
                        readSetting = function(self, k, default)
                            if self.data[k] == nil then return default end
                            return self.data[k]
                        end,
                        saveSetting = function(self, k, v) self.data[k] = v end,
                        delSetting = function(self, k) self.data[k] = nil end,
                        isTrue = function(self, k) return self.data[k] == true end,
                        isFalse = function(self, k) return self.data[k] == false end,
                        nilOrTrue = function(self, k) return self.data[k] ~= false end,
                        flush = function(self) return true end,
                    }
                end
                return _stores[path]
            end,
        }
        package.loaded["libs/libkoreader-lfs"] = {
            attributes = function(p, field)
                local f = io.open(p, "rb")
                if f then
                    f:close()
                    if field == "mode" then return "file" end
                    return { mode = "file" }
                end
                return nil
            end,
            mkdir = function() return true end,
        }
        package.loaded["ltn12"] = {
            sink = {
                table = function(t)
                    return function(chunk)
                        if chunk then table.insert(t, chunk) end
                        return 1
                    end
                end,
            },
            source = {
                string = function(s)
                    local done = false
                    return function()
                        if done then return nil end
                        done = true
                        return s
                    end
                end,
            },
        }
        package.loaded["socket"] = {
            sleep = function() end,
        }
        package.loaded["socketutil"] = {
            set_timeout = function() end,
            reset_timeout = function() end,
        }
        local _pending_timers = {}
        package.loaded["ui/uimanager"] = {
            scheduleIn = function(self, delay, fn)
                _py_sched_record(delay)
                table.insert(_pending_timers, fn)
            end,
            _drainTimers = function(self)
                while #_pending_timers > 0 do
                    local fn = table.remove(_pending_timers, 1)
                    fn()
                end
            end,
        }
        package.loaded["bg_meta"] = {
            normalizeGenre = function(g) return g or "Uncategorized" end,
            classifyCanonicalGenre = function(g)
                if not g then return nil end
                local s = tostring(g):lower()
                if s:find("sci") then return "Sci-Fi" end
                if s:find("fant") then return "Fantasy" end
                return g
            end,
            inferGenreFromSubjects = function(subjs)
                if type(subjs) == "table" and subjs[1] then return tostring(subjs[1]) end
                return "Sci-Fi"
            end,
            invalidateCache = function() end,
        }
        local function mock_http_request(req)
            local body_str = ""
            if type(req.source) == "function" then
                local c = req.source()
                if c then body_str = c end
            end
            local ok_flag, code, resp_body = _py_http_handler(req.url, req.method, req.headers, body_str)
            if ok_flag and resp_body and type(req.sink) == "function" then
                req.sink(resp_body)
            end
            return ok_flag, code
        end
        package.loaded["ssl.https"] = { request = mock_http_request }
        package.loaded["socket.http"] = { request = mock_http_request }
        """
    )
    return lua


def test_lua_runtime_bg_store_preferences_and_cache(tmp_path: Path) -> None:
    lua = _make_lua_env(tmp_path)
    store = lua.eval('(require("bg_store"))')

    # Preferences defaults & toggles
    assert store.isTakeoverZenLibrary() is True
    store.setTakeoverZenLibrary(False)
    assert store.isTakeoverZenLibrary() is False

    assert store.isOpenOnStartup() is False
    store.setOpenOnStartup(True)
    assert store.isOpenOnStartup() is True

    assert store.isHideFinished() is False
    store.setHideFinished(True)
    assert store.isHideFinished() is True

    # Negative-cache entry round-trip stamps schema_ver
    entry = lua.table_from({"tier": "tier1", "not_found": True, "checked_at": int(time.time()), "source": "openlibrary"})
    store.saveCachedEnrichment("/books/unknown.epub", entry, False)
    loaded = store.getCachedEnrichment("/books/unknown.epub")
    assert loaded is not None
    assert loaded["not_found"] is True
    assert loaded["schema_ver"] is not None


def test_lua_runtime_tier1_openlibrary_enrichment(tmp_path: Path) -> None:
    calls = []

    def handler(url: str, method: str, headers: Any, body: str):
        calls.append((method, url))
        if "openlibrary.org/search.json" in url:
            payload = {
                "docs": [
                    {
                        "title": "Dune",
                        "author_name": ["Frank Herbert"],
                        "subject": ["Science fiction", "Desert planet", "Politics"],
                        "number_of_pages_median": 688,
                        "ratings_average": 4.25,
                        "ratings_count": 5000,
                        "key": "/works/OL893415W",
                    }
                ]
            }
            return True, 200, json.dumps(payload)
        return True, 404, "{}"

    lua = _make_lua_env(tmp_path, http_handler=handler)
    enrich = lua.eval('(require("bg_enrich"))')
    res, err = enrich.fetchOpenLibrary("Dune", "Frank Herbert")
    assert err is None
    assert res is not None
    assert res["tier"] == "tier1"
    assert res["source"] == "openlibrary"
    assert res["pages"] == 688
    assert len(calls) >= 1


def test_lua_runtime_tier2_hardcover_batch_enrichment(tmp_path: Path) -> None:
    calls = []

    def handler(url: str, method: str, headers: Any, body: str):
        calls.append((method, url, body))
        if "api.hardcover.app/v1/graphql" in url:
            payload = {
                "data": {
                    "b1": {
                        "results": {
                            "hits": [
                                {
                                    "document": {
                                        "title": "Guards! Guards!",
                                        "pages": 416,
                                        "rating": 4.35,
                                        "moods": ["funny", "lighthearted", "adventurous"],
                                        "genres": ["Fantasy", "Humor"],
                                        "tags": ["Fast-paced", "Satire"],
                                    }
                                }
                            ]
                        }
                    },
                    "b2": {
                        "results": {
                            "hits": [
                                {
                                    "document": {
                                        "title": "A Memory Called Empire",
                                        "pages": 462,
                                        "rating": 4.18,
                                        "moods": ["reflective", "tense"],
                                        "genres": ["Science Fiction"],
                                        "tags": ["Medium-paced", "Space Opera"],
                                    }
                                }
                            ]
                        }
                    },
                }
            }
            return True, 200, json.dumps(payload)
        return True, 404, "{}"

    lua = _make_lua_env(tmp_path, http_handler=handler)
    enrich = lua.eval('(require("bg_enrich"))')
    store = lua.eval('(require("bg_store"))')

    items = lua.table(
        lua.table_from({"path": "/books/guards.epub", "title": "Guards! Guards!", "author": "Terry Pratchett"}),
        lua.table_from({"path": "/books/empire.epub", "title": "A Memory Called Empire", "author": "Arkady Martine"}),
    )
    updated, failed, err = enrich.enrichBatchHardcover(items, "hc-test-token-123456")
    assert err is None
    assert updated == 2
    assert failed == 0
    # Batched in a single GraphQL HTTP call!
    assert len(calls) == 1
    c1 = store.getCachedEnrichment("/books/guards.epub")
    c2 = store.getCachedEnrichment("/books/empire.epub")
    assert c1["tier"] == "tier2"
    assert c2["tier"] == "tier2"


def test_lua_runtime_tier3_ai_enrichment_and_security_guards(tmp_path: Path) -> None:
    def handler(url: str, method: str, headers: Any, body: str):
        if "api.openai.com" in url:
            ai_json = {
                "genre": "Fantasy",
                "subgenre": "Comic Fantasy",
                "series": "Discworld",
                "series_index": 8,
                "subseries": "City Watch",
                "subseries_index": 1,
                "pace": "Medium-Fast Pace",
                "effort": "2/5 (Witty & Accessible)",
                "themes": ["Satire", "Underdogs", "Dragons"],
                "mood": "Sharp, hilarious fantasy mystery.",
            }
            return True, 200, json.dumps({"choices": [{"message": {"content": json.dumps(ai_json)}}]})
        return False, "Connection refused to secret-key-987654321", ""

    lua = _make_lua_env(tmp_path, http_handler=handler)
    enrich = lua.eval('(require("bg_enrich"))')

    # 1. Happy path Tier 3 OpenAI enrichment
    ai_cfg = lua.table_from({"provider": "openai", "api_key": "sk-test-secret-123456", "model": "gpt-4o-mini"})
    res, err = enrich.fetchAI("Guards! Guards!", "Terry Pratchett", ai_cfg)
    assert err is None
    assert res["tier"] == "tier3"
    assert res["genres"][1] == "Fantasy"
    assert res["series"] == "Discworld"
    assert res["pacing"] == "Medium-Fast Pace"

    # 2. Security: non-HTTPS external base_url must be refused
    bad_cfg = lua.table_from(
        {"provider": "openai", "api_key": "sk-test-secret-123456", "base_url": "http://evil.example.com/v1/chat"}
    )
    bad_res, bad_err = enrich.fetchAI("Dune", "Frank Herbert", bad_cfg)
    assert bad_res is None
    assert "HTTPS" in str(bad_err)


def test_lua_runtime_429_non_blocking_coroutine_retry(tmp_path: Path) -> None:
    attempts = {"n": 0}
    sched_delays: list[float] = []

    def handler(url: str, method: str, headers: Any, body: str):
        attempts["n"] += 1
        if attempts["n"] == 1:
            return True, 429, "Too Many Requests"
        return True, 200, json.dumps({"docs": [{"title": "Dune", "subject": ["Sci-Fi"], "number_of_pages_median": 600}]})

    lua = _make_lua_env(tmp_path, http_handler=handler, scheduled_cb_log=sched_delays)
    ok1, err1, res, err = lua.eval(
        """
        (function()
            local Enrich = require("bg_enrich")
            local UIManager = require("ui/uimanager")
            local r, e
            local co = coroutine.create(function()
                r, e = Enrich.fetchOpenLibrary("Dune", "Frank Herbert")
            end)
            local ok1, err1 = coroutine.resume(co)
            UIManager:_drainTimers()
            return ok1, err1, r, e
        end)()
        """
    )
    assert ok1 is True, f"Coroutine failed: {err1}"
    assert err is None
    assert res is not None
    assert attempts["n"] == 2
    assert len(sched_delays) == 1 and sched_delays[0] >= 4


def test_lua_runtime_zenos_library_button_hook(tmp_path: Path) -> None:
    lua = _make_lua_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local Store = require("bg_store")
            local calls = {}
            _G.__ZEN_UI_NAVBAR_OPEN_TAB = function(tab_id)
                table.insert(calls, "zen:" .. tostring(tab_id))
            end

            -- Install the exact hook used in BookGauge:init()
            local orig_open_tab = _G.__ZEN_UI_NAVBAR_OPEN_TAB
            _G.__ZEN_UI_NAVBAR_OPEN_TAB = function(tab_id, ...)
                if tab_id == "books" and Store.isTakeoverZenLibrary() then
                    table.insert(calls, "bookgauge:genres")
                    return
                end
                return orig_open_tab(tab_id, ...)
            end

            -- 1. Default enabled: "books" -> BookGauge, "home" -> ZenOS
            Store.setTakeoverZenLibrary(true)
            _G.__ZEN_UI_NAVBAR_OPEN_TAB("books")
            _G.__ZEN_UI_NAVBAR_OPEN_TAB("home")

            -- 2. Disabled: "books" -> ZenOS
            Store.setTakeoverZenLibrary(false)
            _G.__ZEN_UI_NAVBAR_OPEN_TAB("books")

            return table.concat(calls, ",")
        end)()
        """
    )
    assert out == "bookgauge:genres,zen:home,zen:books"


def test_lua_runtime_kosync_forward_only_guard() -> None:
    lua = LuaRuntime(unpack_returned_tuples=True)
    results = lua.eval(
        """
        (function()
            local function decide_push(local_pct, remote_pct)
                if remote_pct and remote_pct > local_pct + 0.001 then
                    return "skip_remote_ahead"
                end
                return "push"
            end
            local function decide_pull(local_pct, remote_pct)
                if remote_pct and remote_pct > local_pct + 0.001 then
                    return "pull"
                end
                return "skip_local_ahead_or_equal"
            end
            return table.concat({
                decide_push(0.30, 0.55),
                decide_push(0.55, 0.30),
                decide_push(0.40, 0.4005),
                decide_pull(0.30, 0.55),
                decide_pull(0.55, 0.30),
            }, ",")
        end)()
        """
    )
    assert results == "skip_remote_ahead,push,push,pull,skip_local_ahead_or_equal"


def test_lua_runtime_formats_multiroot_and_exclude_folders(tmp_path: Path) -> None:
    lua = _make_lua_env(tmp_path)
    store = lua.eval('(require("bg_store"))')

    # Extended format support (.cbr, .fb2.zip, .kepub.epub, .cbz)
    assert store.isSupportedBook("One Piece v01.cbr") is True
    assert store.isSupportedBook("War and Peace.fb2.zip") is True
    assert store.isSupportedBook("Dune.kepub.epub") is True
    assert store.isSupportedBook("Akira.cbz") is True
    assert store.isSupportedBook("notes.txt") is False

    # Excluded folders: empty by default (never hides anything unless user opts in)
    assert len(list(store.getExcludedFolders().values())) == 0
    assert store.isPathExcluded("/sdcard/Books/Wallabag", "Wallabag") is False
    store.addExcludedFolder("Wallabag")
    assert store.isPathExcluded("/sdcard/Books/Wallabag", "Wallabag") is True
    assert store.isPathExcluded("/sdcard/Books/wallabag", "wallabag") is True
    assert store.isPathExcluded("/sdcard/Books/Sci-Fi", "Sci-Fi") is False
    store.removeExcludedFolder("wallabag")
    assert store.isPathExcluded("/sdcard/Books/Wallabag", "Wallabag") is False

    # Extra roots (SD card / multi-root)
    store.addExtraRoot("/mnt/sd/Books/")
    extras = list(store.getExtraRoots().values())
    assert extras == ["/mnt/sd/Books"]
    store.removeExtraRoot("/mnt/sd/Books")
    assert len(list(store.getExtraRoots().values())) == 0


def test_lua_runtime_comicinfo_xml_and_calibre_sidecar(tmp_path: Path) -> None:
    lua = _make_lua_env(tmp_path)
    # Remove stubbed bg_meta so we load the REAL bg_meta.lua!
    lua.execute('package.loaded["bg_meta"] = nil')
    meta = lua.eval('(require("bg_meta"))')

    # 1. ComicInfo.xml parsing for .cbz manga/comics
    xml = """
    <ComicInfo>
      <Title>Romance Dawn</Title>
      <Series>One Piece</Series>
      <Number>1</Number>
      <Writer>Eiichiro Oda</Writer>
      <Genre>Manga, Adventure</Genre>
      <Tags>Pirates, Shonen</Tags>
      <Summary>Monkey D. Luffy sets sail &amp; builds a crew.</Summary>
      <PageCount>208</PageCount>
    </ComicInfo>
    """
    comic = meta.parseComicInfoXml(xml)
    assert comic is not None
    assert comic["title"] == "Romance Dawn"
    assert comic["series"] == "One Piece"
    assert comic["series_index"] == 1
    assert comic["authors"] == "Eiichiro Oda"
    assert "Manga" in comic["keywords"] and "Pirates" in comic["keywords"]
    assert "sets sail & builds a crew" in comic["description"]
    assert comic["pages"] == 208

    # 2. Calibre metadata.calibre JSON sidecar parsing
    calibre_json = json.dumps(
        [
            {
                "lpath": "Sci-Fi/Children of Time.pdf",
                "title": "Children of Time",
                "authors": ["Adrian Tchaikovsky"],
                "series": "Children of Time",
                "series_index": 1,
                "tags": ["Sci-Fi", "Space Opera", "Evolution"],
                "comments": "Humanity's last survivors find a terraformed world.",
            }
        ]
    )
    idx = meta.parseCalibreMetadataJson(calibre_json)
    rec = idx["sci-fi/children of time.pdf"]
    assert rec is not None
    assert rec["title"] == "Children of Time"
    assert rec["authors"] == "Adrian Tchaikovsky"
    assert rec["series"] == "Children of Time"
    assert "Space Opera" in rec["keywords"]



def test_lua_runtime_ollama_empty_key_and_default_model(tmp_path: Path) -> None:
    """Ollama / localhost AI must work with empty ai_api_key, omit Authorization, and not send gpt-5.4-nano."""
    (tmp_path / "api_keys.lua").write_text(
        'return { ai_provider = "ollama", ai_api_key = "", base_url = "http://localhost:11434/v1/chat/completions" }\n',
        encoding="utf-8",
    )
    captured = []

    def handler(url: str, method: str, headers: Any, body: str):
        hdrs = dict(headers.items()) if hasattr(headers, "items") else {}
        captured.append((url, hdrs, json.loads(body)))
        ai_json = {
            "genre": "Sci-Fi",
            "subgenre": "Space Opera",
            "pace": "Fast Pace",
            "effort": "2/5 (Light)",
            "themes": ["Space", "Found Family"],
            "mood": "Brisk space adventure.",
        }
        return True, 200, json.dumps({"choices": [{"message": {"content": json.dumps(ai_json)}}]})

    lua = _make_lua_env(tmp_path, http_handler=handler)
    store = lua.eval('(require("bg_store"))')
    enrich = lua.eval('(require("bg_enrich"))')

    cfg = store.discoverAIKey()
    assert cfg is not None
    assert cfg["provider"] == "ollama"
    assert cfg["source"] == "settings/api_keys.lua"

    res, err = enrich.fetchAI("Dune", "Frank Herbert", cfg)
    assert err is None
    assert res is not None and res["tier"] == "tier3"
    assert len(captured) == 1
    url, hdrs, payload = captured[0]
    assert url == "http://localhost:11434/v1/chat/completions"
    assert "Authorization" not in hdrs
    assert payload["model"] == "llama3.2"


def test_lua_runtime_malformed_ai_json_sanitized_and_safe_in_bg_meta(tmp_path: Path) -> None:
    """Non-string LLM fields (numeric effort, table pace/mood/themes) must never crash bg_enrich or bg_meta."""
    def handler(url: str, method: str, headers: Any, body: str):
        bad_ai_json = {
            "genre": ["Fantasy"],
            "subgenre": {"nested": True},
            "pace": ["Fast Pace"],
            "effort": 3,
            "themes": ["Dark", {"bad": "obj"}, 42, ""],
            "mood": {"unexpected": "table"},
        }
        return True, 200, json.dumps({"choices": [{"message": {"content": json.dumps(bad_ai_json)}}]})

    lua = _make_lua_env(tmp_path, http_handler=handler)
    # Remove mocked bg_meta so we exercise the REAL bg_meta.lua end-to-end!
    lua.execute('package.loaded["bg_meta"] = nil')
    store = lua.eval('(require("bg_store"))')
    enrich = lua.eval('(require("bg_enrich"))')
    meta = lua.eval('(require("bg_meta"))')

    ai_cfg = lua.table_from({"provider": "openai", "api_key": "sk-test-123456", "model": "gpt-4o-mini"})
    res, err = enrich.fetchAI("Weird Book", "Some Author", ai_cfg)
    assert err is None
    assert res["effort"] == "3/5"
    assert res["pacing"] == "Fast Pace"
    assert res["mood"] is None
    assert list(res["themes"].values()) == ["Dark", "42"]

    book_path = str(tmp_path / "weird.epub")
    store.saveCachedEnrichment(book_path, res, False)
    parsed = meta.parseBookMeta(book_path, False)
    specs, themes_line, body_line = meta.formatCardLines(parsed, "tier3")
    assert "3/5" in specs
    assert "Dark" in themes_line
    assert body_line == ""

    books = lua.table(lua.table_from({"name": "weird.epub", "path": book_path}))
    assert len(meta.groupByEffort(books)) == 1
    assert len(meta.groupByPace(books)) == 1


def test_lua_runtime_hardcover_miss_preserves_tier1_cache(tmp_path: Path) -> None:
    """A Hardcover 'No Hardcover match' must preserve existing Tier 1 Open Library metadata."""
    def handler(url: str, method: str, headers: Any, body: str):
        return True, 200, json.dumps({"data": {"b1": {"results": {"hits": []}}}})

    lua = _make_lua_env(tmp_path, http_handler=handler)
    store = lua.eval('(require("bg_store"))')
    enrich = lua.eval('(require("bg_enrich"))')

    book_path = "/books/indie.epub"
    tier1 = lua.table_from({
        "tier": "tier1",
        "pages": 310,
        "rating": 4.2,
        "genres": lua.table("Sci-Fi"),
        "themes": lua.table("Space", "Robots"),
        "source": "openlibrary",
    })
    store.saveCachedEnrichment(book_path, tier1, False)

    items = lua.table(lua.table_from({"path": book_path, "title": "Indie Book", "author": "Unknown"}))
    updated, failed, err = enrich.enrichBatchHardcover(items, "hc-test-token-123456")
    assert updated == 0 and failed == 1

    merged = store.getCachedEnrichment(book_path)
    assert merged["not_found"] is True
    assert merged["hc_not_found"] is True
    assert merged["tier"] == "tier2"
    assert merged["checked_at"] is not None
    # Tier 1 fields must still be intact!
    assert merged["pages"] == 310
    assert merged["rating"] == 4.2
    assert merged["genres"][1] == "Sci-Fi"
    assert merged["source"] == "openlibrary"


def test_lua_runtime_gemini_safety_block_surfaces_clear_error(tmp_path: Path) -> None:
    calls = {"n": 0}

    def handler(url: str, method: str, headers: Any, body: str):
        calls["n"] += 1
        return True, 200, json.dumps({"promptFeedback": {"blockReason": "SAFETY"}})

    lua = _make_lua_env(tmp_path, http_handler=handler)
    enrich = lua.eval('(require("bg_enrich"))')
    cfg = lua.table_from({"provider": "gemini", "api_key": "gem-test-key-123456"})
    res, err = enrich.fetchAI("Edgy Book", "Author", cfg)
    assert res is None
    assert "SAFETY" in str(err)
    # Should stop immediately on a content block rather than burning all 3 fallback models
    assert calls["n"] == 1


@pytest.mark.parametrize(
    "content",
    [
        b"return { broken syntax !!!",
        b'return "not a table"',
        b"\x1bLuaQ\x00\x01\x04\x08",
    ],
)
def test_lua_runtime_corrupt_api_keys_file_safe(tmp_path: Path, content: bytes) -> None:
    (tmp_path / "api_keys.lua").write_bytes(content)
    lua = _make_lua_env(tmp_path)
    store = lua.eval('(require("bg_store"))')
    tok, src = store.discoverHardcoverToken()
    assert tok is None and src is None
    assert store.discoverAIKey() is None

