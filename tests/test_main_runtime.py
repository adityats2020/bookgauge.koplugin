"""Real Lua runtime tests for plugins/bookgauge.koplugin/main.lua."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from lupa import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
BG_DIR = ROOT


def _make_main_env(tmp_path: Path):
    """Create an isolated Lua runtime with KOReader UI widget stubs and load real main.lua."""
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(f"package.path = {json.dumps(str(BG_DIR / '?.lua'))} .. ';' .. package.path")

    books_root = tmp_path / "books"
    books_root.mkdir(parents=True, exist_ok=True)
    lua.globals()._py_data_dir = str(tmp_path)
    lua.globals()._py_books_root = str(books_root)

    lua.execute(
        r"""
        local function makeClass(name)
            local cls = { _cls = name }
            cls.__index = cls
            function cls:extend(o)
                o = o or {}
                setmetatable(o, self)
                o.__index = o
                return o
            end
            function cls:new(o)
                o = o or {}
                setmetatable(o, self)
                if type(o.init) == "function" then
                    o:init()
                end
                return o
            end
            function cls:getSize()
                if self._cls == "horizontalspan" then
                    return { w = self.width or 0, h = 0 }
                end
                if self._cls == "horizontalgroup" then
                    local total_w, max_h = 0, 0
                    for i = 1, #self do
                        local child = self[i]
                        if type(child) == "table" and type(child.getSize) == "function" then
                            local sz = child:getSize()
                            total_w = total_w + (sz.w or 0)
                            if (sz.h or 0) > max_h then max_h = sz.h or 0 end
                        end
                    end
                    return { w = total_w, h = max_h }
                end
                if self._cls == "button" then
                    if self.width then return { w = self.width, h = self.height or 40 } end
                    local txt = tostring(self.text or "")
                    -- Count UTF-8 characters (not bytes) for realistic e-ink text width estimation
                    local chars = 0
                    for _ in txt:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
                        chars = chars + 1
                    end
                    local fsz = self.text_font_size or 16
                    local pad_l = self.padding_left or self.padding_h or self.padding or 10
                    local pad_r = self.padding_right or self.padding_h or self.padding or 10
                    local border = (self.bordersize or 0) * 2
                    local char_w = math.max(8, math.floor(fsz * 0.68))
                    return { w = chars * char_w + pad_l + pad_r + border, h = self.height or 40 }
                end
                return { w = self.width or 100, h = self.height or 40 }
            end
            function cls:free() self._freed = true end
            function cls:onShowKeyboard() end
            function cls:getInputText() return self._input_text or "" end
            function cls:getFields() return self._fields or {} end
            return cls
        end

        local _shown = {}
        local _closed = {}
        local _timers = {}
        local _unscheduled = 0
        local _logger_errs = {}
        local _qa_registrations = {}
        local _indexed_paths = {}

        local UIManager = {
            _shown = _shown,
            _closed = _closed,
            _timers = _timers,
            show = function(self, w)
                table.insert(_shown, w)
            end,
            close = function(self, w)
                if not w then return end
                table.insert(_closed, w)
                if type(w.onCloseWidget) == "function" then
                    w:onCloseWidget()
                end
                -- KOReader's InfoMessage:onCloseWidget invokes dismiss_callback when closed
                if w._cls == "InfoMessage" and type(w.dismiss_callback) == "function" then
                    w.dismiss_callback()
                end
            end,
            scheduleIn = function(self, delay, fn)
                table.insert(_timers, { delay = delay, fn = fn, active = true })
                return fn
            end,
            unschedule = function(self, fn)
                for _, t in ipairs(_timers) do
                    if t.fn == fn and t.active then
                        t.active = false
                        _unscheduled = _unscheduled + 1
                    end
                end
            end,
            nextTick = function(self, fn)
                table.insert(_timers, { delay = 0, fn = fn, active = true })
            end,
            forceRePaint = function() end,
            setDirty = function() end,
            _drainTimers = function(self, max_steps)
                local steps = 0
                local limit = max_steps or 100
                while #_timers > 0 and steps < limit do
                    local t = table.remove(_timers, 1)
                    if t.active then
                        steps = steps + 1
                        t.fn()
                    end
                end
            end,
            _getUnscheduledCount = function() return _unscheduled end,
        }

        local widget_modules = {
            "ui/widget/button",
            "ui/widget/buttondialog",
            "ui/widget/container/centercontainer",
            "ui/widget/confirmbox",
            "ui/widget/container/framecontainer",
            "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan",
            "ui/widget/imagewidget",
            "ui/widget/infomessage",
            "ui/widget/container/inputcontainer",
            "ui/widget/inputdialog",
            "ui/widget/container/leftcontainer",
            "ui/widget/container/rightcontainer",
            "ui/widget/linewidget",
            "ui/widget/multiinputdialog",
            "ui/widget/spinwidget",
            "ui/widget/textboxwidget",
            "ui/widget/textwidget",
            "ui/widget/container/topcontainer",
            "ui/widget/verticalgroup",
            "ui/widget/verticalspan",
            "ui/widget/container/widgetcontainer",
        }
        for _, m in ipairs(widget_modules) do
            local short = m:match("([^/]+)$")
            local cls_name = (short == "infomessage") and "InfoMessage" or short
            package.loaded[m] = makeClass(cls_name)
        end

        package.loaded["ui/uimanager"] = UIManager
        package.loaded["ffi/blitbuffer"] = {
            COLOR_WHITE = 0,
            COLOR_BLACK = 15,
            COLOR_GRAY = 8,
            COLOR_GRAY_3 = 3,
            COLOR_GRAY_5 = 5,
            COLOR_GRAY_7 = 7,
            COLOR_GRAY_9 = 9,
            COLOR_GRAY_B = 11,
            COLOR_GRAY_D = 13,
            COLOR_GRAY_E = 14,
            COLOR_LIGHT_GRAY = 12,
            COLOR_DARK_GRAY = 4,
            colorFromString = function(s) return s end,
        }
        package.loaded["device"] = {
            home_dir = _py_books_root,
            screen = {
                getWidth = function() return 1404 end,
                getHeight = function() return 1872 end,
                getDPI = function() return 300 end,
                scaleBySize = function(_, x) return x end,
            },
            isColorScreen = function() return false end,
            hasKeys = function() return false end,
        }
        package.loaded["dispatcher"] = { registerAction = function() end }
        package.loaded["ui/font"] = { getFace = function(n, s) return { name = n, size = s } end }
        package.loaded["ui/geometry"] = { new = function(_, t) return t or {} end }
        package.loaded["ui/gesturerange"] = { new = function(_, t) return t or {} end }
        package.loaded["apps/reader/readerui"] = { showReader = function() end }
        package.loaded["gettext"] = function(s) return s end
        package.loaded["logger"] = {
            info = function() end,
            warn = function() end,
            dbg = function() end,
            err = function(...)
                local parts = {}
                for i = 1, select("#", ...) do
                    table.insert(parts, tostring(select(i, ...)))
                end
                table.insert(_logger_errs, table.concat(parts, " "))
            end,
            _errs = _logger_errs,
        }
        package.loaded["datastorage"] = {
            getDataDir = function() return _py_data_dir end,
            getSettingsDir = function() return _py_data_dir end,
            getBaseDir = function() return _py_data_dir end,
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
                        nilOrTrue = function(self, k) return self.data[k] ~= false end,
                        flush = function(self) return true end,
                    }
                end
                return _stores[path]
            end,
        }
        package.loaded["libs/libkoreader-lfs"] = {
            attributes = function(p, field)
                if p == _py_books_root then
                    return field == "mode" and "directory" or { mode = "directory" }
                end
                return nil
            end,
            dir = function()
                return function() return nil end
            end,
        }
        package.loaded["json"] = { encode = function() return "{}" end, decode = function() return {} end }
        package.loaded["ltn12"] = { sink = { table = function() return function() return 1 end end }, source = { string = function() return function() return nil end end } }
        package.loaded["socket"] = { sleep = function() end }
        package.loaded["socketutil"] = { set_timeout = function() end, reset_timeout = function() end }
        package.loaded["sui_quickactions"] = {
            register = function(entry) table.insert(_qa_registrations, entry) end,
            _registrations = _qa_registrations,
        }
        package.loaded["bookinfomanager"] = {
            getBookInfo = function() return nil end,
            extractBookInfo = function(_, fp)
                table.insert(_indexed_paths, fp)
                return true
            end,
            _indexed = _indexed_paths,
        }
        """
    )
    return lua, books_root


def test_main_run_foreground_index_does_not_self_cancel_and_preserves_utf8(tmp_path: Path) -> None:
    """P0 #1 + P1 #5: Closing prior progress InfoMessage must not fire dismiss_callback as cancel, and UTF-8 titles must stay valid."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local BookGauge = require("main")
            local UIManager = require("ui/uimanager")
            local BIM = require("bookinfomanager")
            local show_mode_calls = 0
            local bg_index_calls = 0
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            bg.showMode = function(self, mode_id) show_mode_calls = show_mode_calls + 1 end
            bg.runBackgroundIndex = function(self, rem) bg_index_calls = bg_index_calls + 1 end

            local missing = {
                { name = "日本語の長い本のタイトルテスト用のファイル名です_第1巻.epub", path = "/books/jp1.epub" },
                { name = "book2.epub", path = "/books/b2.epub" },
                { name = "book3.epub", path = "/books/b3.epub" },
                { name = "book4.epub", path = "/books/b4.epub" },
            }
            bg:runForegroundIndex(missing, "genres")
            UIManager:_drainTimers(50)

            local first_msg = ""
            for _, w in ipairs(UIManager._shown) do
                if w._cls == "InfoMessage" and w.text and w.text:find("Preparing library", 1, true) then
                    first_msg = w.text
                    break
                end
            end
            return #BIM._indexed, show_mode_calls, bg_index_calls, first_msg
        end)()
        """
    )
    indexed_count, show_mode_calls, bg_index_calls, first_msg = out
    assert indexed_count == 4, f"Expected all 4 books indexed, got {indexed_count}"
    assert show_mode_calls == 1
    assert bg_index_calls == 0
    # Verify UTF-8 string did not get split mid-character (decodes cleanly as UTF-8)
    first_msg.encode("utf-8").decode("utf-8")
    assert "Preparing library: 1 / 4" in first_msg


def test_main_readerui_lifecycle_does_not_hijack_globals_and_cleans_timers(tmp_path: Path) -> None:
    """P0 #7: ReaderUI BookGauge must not overwrite _G._bookgauge_open or QA.register; FM onCloseWidget cancels timers."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local Store = require("bg_store")
            Store.setOpenOnStartup(true)
            local BookGauge = require("main")
            local UIManager = require("ui/uimanager")
            local QA = require("sui_quickactions")

            local fm_calls = 0
            local rdr_calls = 0
            local fm_bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            fm_bg.showMode = function() fm_calls = fm_calls + 1 end

            local rdr_bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end }, document = {} },
            }
            rdr_bg.showMode = function() rdr_calls = rdr_calls + 1 end

            -- Close ReaderUI instance; global hook must still point to FileManager instance
            rdr_bg:onCloseWidget()
            _G._bookgauge_open()

            local qa_count = #QA._registrations
            -- Closing FileManager instance must clear _G._bookgauge_open and unschedule startup timer
            fm_bg:onCloseWidget()
            local cleared = (_G._bookgauge_open == nil)
            return fm_calls, rdr_calls, qa_count, cleared, UIManager:_getUnscheduledCount()
        end)()
        """
    )
    fm_calls, rdr_calls, qa_count, cleared, unsched = out
    assert fm_calls == 1
    assert rdr_calls == 0
    assert qa_count == 1
    assert cleared is True
    assert unsched >= 1


def test_main_show_mode_error_no_debug_file_and_no_raw_traceback(tmp_path: Path) -> None:
    """P0 #8: Errors in showMode must log via logger.err, never write bookgauge_err.txt, and never show raw traceback."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local BookGauge = require("main")
            local Meta = require("bg_meta")
            local UIManager = require("ui/uimanager")
            local logger = require("logger")

            Meta.scanTopGenres = function() error("simulated boom") end
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            bg:showMode("genres", true)

            local shown_text = ""
            for _, w in ipairs(UIManager._shown) do
                if w._cls == "InfoMessage" and w.text then
                    shown_text = w.text
                end
            end
            return shown_text, #logger._errs
        end)()
        """
    )
    shown_text, err_count = out
    assert not (tmp_path / "bookgauge_err.txt").exists()
    assert err_count >= 1
    assert "stack traceback" not in shown_text.lower()
    assert shown_text != ""


def test_main_create_collection_when_readcollection_coll_is_nil(tmp_path: Path) -> None:
    """P0 #6: Creating a collection when ReadCollection.coll is nil must not crash."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local added = {}
            local written = 0
            package.loaded["readcollection"] = {
                coll = nil,
                addCollection = function(self, name)
                    self.coll = self.coll or {}
                    self.coll[name] = {}
                    table.insert(added, name)
                end,
                write = function() written = written + 1 end,
            }
            local BookGauge = require("main")
            local UIManager = require("ui/uimanager")
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            bg:promptCreateCollection()
            local dlg = UIManager._shown[#UIManager._shown]
            dlg._input_text = "Cozy Reads"
            -- Invoke the "Create" button callback
            dlg.buttons[1][2].callback()
            return #added, added[1], written
        end)()
        """
    )
    count, name, written = out
    assert count == 1
    assert name == "Cozy Reads"
    assert written == 1


def test_main_sync_double_tap_race_guarded_during_run_when_online(tmp_path: Path) -> None:
    """P1 #3: Calling syncMetadataOverWifi twice while runWhenOnline is pending must only enqueue one sync."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local queued = 0
            package.loaded["ui/network/manager"] = {
                runWhenOnline = function(_, cb)
                    queued = queued + 1
                end,
            }
            local BookGauge = require("main")
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            bg:syncMetadataOverWifi(false)
            bg:syncMetadataOverWifi(false)
            return queued
        end)()
        """
    )
    assert out == 1


def test_main_responsive_footer_fits_all_widths_and_overflows_cleanly(tmp_path: Path) -> None:
    """Responsive footer must never exceed content_w across narrow/medium/Nook/wide screens and must overflow into '⋯'."""
    lua, _ = _make_main_env(tmp_path)
    results = lua.eval(
        """
        (function()
            local Device = require("device")
            local UIManager = require("ui/uimanager")
            local BookGauge = require("main")
            local results = {}

            local scenarios = {
                { name = "narrow_480",  sw = 480,  dpi = 160 },
                { name = "medium_758",  sw = 758,  dpi = 212 },
                { name = "nook_1404",   sw = 1404, dpi = 300 },
                { name = "wide_1872",   sw = 1872, dpi = 227 },
            }

            for _, sc in ipairs(scenarios) do
                local scale = sc.dpi / 160.0
                Device.screen.getWidth = function() return sc.sw end
                Device.screen.scaleBySize = function(_, x)
                    return math.max(1, math.floor(x * scale + 0.5))
                end
                local margin_h = math.max(Device.screen:scaleBySize(12), math.min(Device.screen:scaleBySize(22), math.floor(sc.sw * 0.032)))
                local content_w = sc.sw - 2 * margin_h

                local fired = {}
                local actions = {
                    { id = "discover", label = "Discover", menu_text = "Discover (Mood Picker)", callback = function() fired.discover = true end },
                    { id = "search",   label = "Search",   menu_text = "Search Library",         callback = function() fired.search = true end },
                    { id = "filter",   label = "Filter",   menu_text = "Filter: Unread Only (Off)", callback = function() fired.filter = true end },
                    { id = "sort",     label = "Sort",     menu_text = "Sort Books",             callback = function() fired.sort = true end },
                    { id = "sync",     label = "Sync (5)", menu_text = "Sync (5)",               callback = function() fired.sync = true end },
                    { id = "layout",   label = "Layout",   menu_text = "Layout: Switch to List View", callback = function() fired.layout = true end },
                }

                local footer = BookGauge.buildResponsiveFooter({
                    content_w = content_w,
                    page = 2,
                    total_pages = 5,
                    on_prev = function() end,
                    on_next = function() end,
                    on_goto_page = function() end,
                    on_close = function() end,
                    actions = actions,
                })

                local labels = {}
                local more_btn = nil
                for i = 1, #footer do
                    local child = footer[i]
                    if child._cls == "button" then
                        table.insert(labels, child.text)
                        if child.text == "⋯" then
                            more_btn = child
                        end
                    end
                end

                local overflow_menu_texts = {}
                local overflow_cb_fired = false
                if more_btn then
                    local before = #UIManager._shown
                    more_btn.callback()
                    local dlg = UIManager._shown[#UIManager._shown]
                    if #UIManager._shown > before and dlg and dlg.buttons then
                        for _, row in ipairs(dlg.buttons) do
                            local b = row[1]
                            if b and b.text ~= "Close" then
                                table.insert(overflow_menu_texts, b.text)
                            end
                        end
                        -- Trigger the last overflow action (Layout) to verify wiring
                        local last_action_row = dlg.buttons[#dlg.buttons - 1]
                        if last_action_row and last_action_row[1] and last_action_row[1].callback then
                            last_action_row[1].callback()
                            overflow_cb_fired = (fired.layout == true)
                        end
                    end
                end

                results[sc.name] = {
                    footer_w = footer:getSize().w,
                    content_w = content_w,
                    labels = table.concat(labels, "|"),
                    has_overflow = footer._has_overflow == true,
                    overflow_count = #(footer._overflow_actions or {}),
                    overflow_menu = table.concat(overflow_menu_texts, "|"),
                    overflow_cb_fired = overflow_cb_fired,
                }
            end
            return results
        end)()
        """
    )

    for name in ("narrow_480", "medium_758", "nook_1404", "wide_1872"):
        r = results[name]
        assert r["footer_w"] <= r["content_w"], f"{name}: footer_w={r['footer_w']} > content_w={r['content_w']}"
        labels = r["labels"].split("|")
        # Mandatory controls always visible when total_pages > 1
        assert "← Prev" in labels, f"{name}: missing ← Prev in {labels}"
        assert "2 / 5" in labels, f"{name}: missing page counter in {labels}"
        assert "Next →" in labels, f"{name}: missing Next → in {labels}"
        assert "Close" in labels, f"{name}: missing Close in {labels}"

    # Narrow 480px must overflow lower-priority items into '⋯' with descriptive menu_text
    narrow = results["narrow_480"]
    assert narrow["has_overflow"] is True
    assert narrow["overflow_count"] >= 1
    assert "⋯" in narrow["labels"].split("|")
    assert "Layout: Switch to List View" in narrow["overflow_menu"]
    assert narrow["overflow_cb_fired"] is True

    # Wide 1872px should fit all intuitive action pills inline without overflow
    wide = results["wide_1872"]
    wide_labels = wide["labels"].split("|")
    assert wide["has_overflow"] is False
    for expected in ("Discover", "Search", "Filter", "Sort", "Sync (5)", "Layout"):
        assert expected in wide_labels, f"wide_1872: missing {expected} in {wide_labels}"


def test_main_genre_grid_uses_intuitive_footer_labels(tmp_path: Path) -> None:
    """GenreGridScreen footer must use Filter/Filter ✓, Discover, Layout, ← Prev, Next →, Close (no Pick/List/Grid/All)."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local Device = require("device")
            Device.screen.getWidth = function() return 1872 end
            Device.screen.getHeight = function() return 1404 end
            Device.screen.scaleBySize = function(_, x) return x end

            local Store = require("bg_store")
            Store.setHideFinished(true)
            local Meta = require("bg_meta")
            Meta.scanTopGenres = function()
                local g = {}
                for i = 1, 15 do
                    table.insert(g, {
                        label = "Genre " .. i,
                        books = { { name = "b" .. i .. ".epub", path = "/books/b" .. i .. ".epub" } },
                        subgenres = {},
                    })
                end
                return g
            end
            Meta.getLibraryBooks = function() return {} end

            local UIManager = require("ui/uimanager")
            local BookGauge = require("main")
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            bg:showMode("genres", true)

            local grid = nil
            for _, w in ipairs(UIManager._shown) do
                if w._cls == "inputcontainer" and w.active_mode == "genres" then
                    grid = w
                end
            end
            -- Walk widget tree to collect all Button texts
            local texts = {}
            local function walk(node)
                if type(node) ~= "table" then return end
                if node._cls == "button" and node.text then
                    table.insert(texts, node.text)
                end
                for i = 1, #node do
                    walk(node[i])
                end
            end
            walk(grid)
            return table.concat(texts, "|")
        end)()
        """
    )
    labels = out.split("|")
    for expected in ("← Prev", "Next →", "Filter ✓", "Search", "Layout", "Close"):
        assert expected in labels, f"Missing expected label {expected!r} in {labels}"
    for legacy in ("Pick", "Discover", "All", "Unread ✓", "List", "Grid"):
        assert legacy not in labels, f"Legacy/duplicate label {legacy!r} should not appear in {labels}"


def test_main_export_and_remove_bg_collections(tmp_path: Path) -> None:
    """Opt-in collection export creates 'BG: <Genre>' collections and cleanup removes only 'BG: ' entries."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local rc = {
                coll = {
                    ["Favorites"] = { ["/books/fav.epub"] = { order = 1 } },
                    ["Vacation"] = { ["/books/vac.epub"] = { order = 1 } },
                },
                writes = 0,
                addCollection = function(self, name)
                    self.coll = self.coll or {}
                    self.coll[name] = self.coll[name] or {}
                end,
                addItem = function(self, fp, name)
                    self.coll[name] = self.coll[name] or {}
                    self.coll[name][fp] = { order = 1 }
                end,
                removeCollection = function(self, name)
                    if self.coll then self.coll[name] = nil end
                end,
                write = function(self) self.writes = self.writes + 1 end,
            }
            package.loaded["readcollection"] = rc

            local Meta = require("bg_meta")
            Meta.scanTopGenres = function()
                return {
                    { label = "Sci-Fi", books = { { path = "/books/dune.epub" }, { path = "/books/empire.epub" } } },
                    { label = "Fantasy", books = { { path = "/books/guards.epub" } } },
                }
            end

            local BookGauge = require("main")
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }

            local exp_colls, exp_books = bg:exportGenresToCollections(true)
            local has_scifi = rc.coll["BG: Sci-Fi"] ~= nil and rc.coll["BG: Sci-Fi"]["/books/dune.epub"] ~= nil
            local has_fantasy = rc.coll["BG: Fantasy"] ~= nil
            local kept_personal_1 = rc.coll["Vacation"] ~= nil

            local removed = bg:removeExportedCollections()
            local gone_scifi = rc.coll["BG: Sci-Fi"] == nil
            local kept_personal_2 = rc.coll["Favorites"] ~= nil and rc.coll["Vacation"] ~= nil

            return exp_colls, exp_books, has_scifi, has_fantasy, kept_personal_1, removed, gone_scifi, kept_personal_2, rc.writes
        end)()
        """
    )
    exp_colls, exp_books, has_scifi, has_fantasy, kept_1, removed, gone_scifi, kept_2, writes = out
    assert exp_colls == 2
    assert exp_books == 3
    assert has_scifi is True and has_fantasy is True and kept_1 is True
    assert removed == 2 and gone_scifi is True and kept_2 is True
    assert writes == 2


def test_main_1000_book_background_sync_pause_resume_and_status(tmp_path: Path) -> None:
    """1,000-book background sync: 125 AI batches (8/batch), ReaderUI auto-pause/resume, user pause/resume, and live status."""
    lua, _ = _make_main_env(tmp_path)
    out = lua.eval(
        """
        (function()
            local Store = require("bg_store")
            local Enrich = require("bg_enrich")
            local UIManager = require("ui/uimanager")
            local ReaderUI = require("apps/reader/readerui")
            package.loaded["ui/network/manager"] = {
                isOnline = function() return true end,
            }
            Store.setAIConfig("gemini", "test_key_1000", "gemini-flash-lite-latest")

            local batch_calls = 0
            local synced_paths = {}
            Enrich.enrichBatchAI = function(batch_items, ai_cfg)
                batch_calls = batch_calls + 1
                for _, it in ipairs(batch_items) do
                    synced_paths[it.path] = true
                    Store.saveCachedEnrichment(it.path, {
                        tier = "tier3",
                        source = "ai:gemini",
                        genres = { "Sci-Fi" },
                        pacing = "Fast Pace",
                        effort = "2/5 (Easy)",
                        mood = "Fun adventure.",
                    }, true)
                end
                Store.flushCache()
                return #batch_items, 0, nil
            end

            local BookGauge = require("main")
            local bg = BookGauge:new{
                ui = { menu = { registerToMainMenu = function() end } },
            }
            UIManager:_drainTimers(10)

            local pending = {}
            for i = 1, 1000 do
                table.insert(pending, {
                    name = string.format("Book_%04d.epub", i),
                    path = string.format("/books/Book_%04d.epub", i),
                })
            end

            -- 1. Start 1,000-book background sync
            bg:startPassiveSync(pending, {
                max_books = 1000,
                notify_done = true,
                pace_delay = 0,
                initial_delay = 0,
                reader_poll_delay = 0,
            })
            local st = bg:getBackgroundSyncState()
            local active_at_start = st.active
            local total_at_start = st.total

            -- 2. Drain first 25 batches (200 books)
            UIManager:_drainTimers(25)
            local done_after_25 = st.done

            -- 3. User opens a book in ReaderUI -> sync must auto-pause without calling API
            ReaderUI.instance = { document = {} }
            local calls_before_reader = batch_calls
            UIManager:_drainTimers(5)
            local paused_for_reader = st.paused_for_reader
            local calls_during_reader = batch_calls - calls_before_reader

            -- 4. User closes book -> resumes; run 25 more batches (400 books) then user taps Pause Sync
            ReaderUI.instance = nil
            UIManager:_drainTimers(25)
            local done_after_50 = st.done
            st.cancel_requested = true
            UIManager:_drainTimers(5)
            local active_after_cancel = st.active

            -- 5. Resume remaining 600 books to 1,000/1,000
            local remaining = {}
            for i = 1, 1000 do
                local b = pending[i]
                if not synced_paths[b.path] then
                    table.insert(remaining, b)
                end
            end
            local rem_count = #remaining
            bg:startPassiveSync(remaining, {
                max_books = #remaining,
                notify_done = true,
                pace_delay = 0,
                initial_delay = 0,
            })
            UIManager:_drainTimers(200)

            local total_synced = 0
            for _ in pairs(synced_paths) do total_synced = total_synced + 1 end
            return active_at_start, total_at_start, done_after_25, paused_for_reader, calls_during_reader,
                   done_after_50, active_after_cancel, rem_count, total_synced, batch_calls, st.active
        end)()
        """
    )
    (
        active_at_start,
        total_at_start,
        done_after_25,
        paused_for_reader,
        calls_during_reader,
        done_after_50,
        active_after_cancel,
        rem_count,
        total_synced,
        batch_calls,
        active_at_end,
    ) = out
    assert active_at_start is True
    assert total_at_start == 1000
    assert done_after_25 == 200
    assert paused_for_reader is True
    assert calls_during_reader == 0
    assert done_after_50 == 400
    assert active_after_cancel is False
    assert rem_count == 600
    assert total_synced == 1000
    assert batch_calls == 125  # 1000 / 8 = 125 batched AI calls!
    assert active_at_end is False


