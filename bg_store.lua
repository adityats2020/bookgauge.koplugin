-- bg_store.lua — Portable settings, enrichment cache, history, and universal token auto-discovery.

local DataStorage = require("datastorage")
local Device = require("device")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")

local M = {}

local SETTINGS_PATH = DataStorage:getSettingsDir() .. "/bookgauge.lua"
local CACHE_PATH = DataStorage:getSettingsDir() .. "/bookgauge_cache.lua"
local _settings = nil
local _cache = nil

M.CACHE_SCHEMA_VERSION = 2

local SUPPORTED_EXTS = {
    epub = true,
    kepub = true,
    mobi = true,
    azw3 = true,
    pdf = true,
    fb2 = true,
    cbz = true,
    cbr = true,
    djvu = true,
}

function M.isSupportedBook(filename)
    if not filename then return false end
    local low = filename:lower()
    if low:match("%.fb2%.zip$") then return true end
    local ext = low:match("%.([^%.]+)$")
    return ext ~= nil and SUPPORTED_EXTS[ext] == true
end

function M.getSettings()
    if not _settings then
        _settings = LuaSettings:open(SETTINGS_PATH)
    end
    return _settings
end

function M.save()
    if _settings then
        _settings:flush()
    end
end

local ok_ffi, ffiUtil = pcall(require, "ffi/util")
local _norm_cache = {}

function M.normalizePath(filepath)
    if not filepath then return nil end
    local cached = _norm_cache[filepath]
    if cached then return cached end
    local res
    if ok_ffi and ffiUtil and ffiUtil.realpath then
        local rp = ffiUtil.realpath(filepath)
        if rp and rp ~= "" then res = rp end
    end
    if not res then
        res = (filepath:gsub("^/sdcard/", "/storage/emulated/0/"))
    end
    _norm_cache[filepath] = res
    return res
end

function M.invalidatePathCache()
    _norm_cache = {}
end

function M.getCache()
    if not _cache then
        _cache = LuaSettings:open(CACHE_PATH)
    end
    return _cache
end

function M.getCachedEnrichment(filepath)
    if not filepath then return nil end
    local books = M.getCache():readSetting("books")
    if type(books) == "table" then
        local norm = M.normalizePath(filepath)
        return books[norm] or books[filepath]
    end
    return nil
end

function M.saveCachedEnrichment(filepath, entry, defer_flush)
    if not filepath or type(entry) ~= "table" then return end
    entry.schema_ver = M.CACHE_SCHEMA_VERSION
    local cache = M.getCache()
    local books = cache:readSetting("books")
    if type(books) ~= "table" then books = {} end
    books[M.normalizePath(filepath)] = entry
    cache:saveSetting("books", books)
    if not defer_flush then
        cache:flush()
    end
end

function M.flushCache()
    if _cache then
        _cache:flush()
    end
end

function M.clearBookEnrichment(filepath)
    if not filepath then return end
    local cache = M.getCache()
    local books = cache:readSetting("books")
    if type(books) ~= "table" then return end
    local norm = M.normalizePath(filepath)
    books[norm] = nil
    books[filepath] = nil
    cache:saveSetting("books", books)
    cache:flush()
end

function M.clearEnrichmentCache()
    local cache = M.getCache()
    cache:saveSetting("books", {})
    cache:flush()
end

-- Preferences
function M.isDebugMode()
    return M.getSettings():readSetting("debug_mode") == true
end

local function trim(v)
    if type(v) ~= "string" then return nil end
    local s = v:match("^%s*(.-)%s*$")
    return (s ~= "") and s or nil
end

function M.setDebugMode(val)
    local enabled = val and true or false
    M.getSettings():saveSetting("debug_mode", enabled)
    if not enabled then
        M.getSettings():saveSetting("debug_tier", "auto")
    end
    M.save()
end

function M.getDebugTier()
    return M.getSettings():readSetting("debug_tier") or "auto"
end

function M.setDebugTier(tier)
    M.getSettings():saveSetting("debug_tier", tier)
    M.save()
end

function M.cycleDebugTier()
    local order = { "tier1", "tier2", "tier3", "auto" }
    local cur = M.getDebugTier()
    local next_tier = "tier1"
    for i, t in ipairs(order) do
        if t == cur then
            next_tier = order[(i % #order) + 1]
            break
        end
    end
    M.setDebugTier(next_tier)
    return next_tier
end

-- "tags" (default, automatic) | "folders" | "collections"
function M.getGenreSource()
    return M.getSettings():readSetting("genre_source") or "tags"
end

function M.setGenreSource(src)
    M.getSettings():saveSetting("genre_source", src)
    M.save()
end

function M.isHideBanner()
    return M.getSettings():readSetting("hide_banner") == true
end

function M.setHideBanner(flag)
    M.getSettings():saveSetting("hide_banner", flag and true or false)
    M.save()
end

function M.isOpenOnStartup()
    return M.getSettings():readSetting("open_on_startup") == true
end

function M.setOpenOnStartup(flag)
    M.getSettings():saveSetting("open_on_startup", flag and true or false)
    M.save()
end

function M.isTakeoverZenLibrary()
    local v = M.getSettings():readSetting("takeover_zen_library")
    if v == nil then return true end
    return v == true
end

function M.setTakeoverZenLibrary(flag)
    M.getSettings():saveSetting("takeover_zen_library", flag and true or false)
    M.save()
end

-- "nested" (default: Series -> Sub-Series + All) | "flat" (Publication Order) | "subseries" (Arcs Top-Level)
function M.getSeriesMode()
    local m = M.getSettings():readSetting("series_mode")
    if m == "flat" or m == "subseries" or m == "nested" then
        return m
    end
    return "nested"
end

function M.setSeriesMode(mode)
    M.getSettings():saveSetting("series_mode", mode)
    M.save()
end

-- Per-tab intermediate screen view style: "grid" (cover strips) | "list" (compact rows).
-- Defaults to "list" for Authors (avoids 1-book cover-tile clutter) and "grid" for all other tabs.
function M.getViewStyle(mode_id)
    local styles = M.getSettings():readSetting("view_styles")
    if type(styles) == "table" and mode_id and (styles[mode_id] == "grid" or styles[mode_id] == "list") then
        return styles[mode_id]
    end
    if mode_id == "authors" then return "list" end
    return "grid"
end

function M.setViewStyle(mode_id, style)
    if not mode_id or (style ~= "grid" and style ~= "list") then return end
    local cur = M.getSettings():readSetting("view_styles")
    local copy = {}
    if type(cur) == "table" then
        for k, v in pairs(cur) do copy[k] = v end
    end
    copy[mode_id] = style
    M.getSettings():saveSetting("view_styles", copy)
    M.save()
end

function M.isColorAccentsEnabled()
    return M.getSettings():nilOrTrue("color_accents")
end

function M.setColorAccentsEnabled(val)
    M.getSettings():saveSetting("color_accents", val and true or false)
    M.save()
end

function M.isHideFinished()
    return M.getSettings():readSetting("hide_finished") == true
end

function M.setHideFinished(val)
    M.getSettings():saveSetting("hide_finished", val and true or false)
    M.save()
end

function M.isAutoSyncOnline()
    return M.getSettings():isTrue("auto_sync_online")
end

function M.setAutoSyncOnline(val)
    M.getSettings():saveSetting("auto_sync_online", val and true or false)
    M.save()
end

function M.getVisibleTabs()
    local t = M.getSettings():readSetting("visible_tabs")
    return type(t) == "table" and t or {}
end

function M.setTabVisible(tab_id, enabled)
    local t = M.getVisibleTabs()
    local copy = {}
    for k, v in pairs(t) do copy[k] = v end
    copy[tab_id] = enabled and true or false
    M.getSettings():saveSetting("visible_tabs", copy)
    M.save()
end

function M.resetVisibleTabs()
    M.getSettings():saveSetting("visible_tabs", nil)
    M.save()
end

function M.setHardcoverToken(token)
    M.getSettings():saveSetting("hardcover_token", trim(token))
    M.save()
end

function M.setAIConfig(provider, api_key, model)
    local s = M.getSettings()
    s:saveSetting("ai_provider", trim(provider) or "gemini")
    s:saveSetting("ai_api_key", trim(api_key))
    s:saveSetting("ai_model", trim(model))
    M.save()
end

function M.getBooksRoot()
    local custom = M.getSettings():readSetting("books_root")
    if custom and lfs.attributes(custom, "mode") == "directory" then
        return custom
    end
    if G_reader_settings then
        local home = G_reader_settings:readSetting("home_dir")
        if home and lfs.attributes(home, "mode") == "directory" then
            return home
        end
    end
    if Device.home_dir and lfs.attributes(Device.home_dir, "mode") == "directory" then
        return Device.home_dir
    end
    local env_home = os.getenv("HOME")
    if env_home and env_home ~= "" and lfs.attributes(env_home, "mode") == "directory" then
        return env_home
    end
    return DataStorage:getDataDir()
end

function M.setBooksRoot(path)
    M.getSettings():saveSetting("books_root", (path and path ~= "") and path or nil)
    M.save()
end

-- Additional book roots (e.g. external microSD card or secondary folder). Empty by default.
function M.getExtraRoots()
    local list = M.getSettings():readSetting("extra_books_roots")
    return type(list) == "table" and list or {}
end

function M.setExtraRoots(list)
    local clean = {}
    local seen = {}
    if type(list) == "table" then
        for _, p in ipairs(list) do
            if type(p) == "string" then
                local trimmed = p:match("^%s*(.-)%s*$"):gsub("/+$", "")
                if trimmed ~= "" and not seen[trimmed] then
                    seen[trimmed] = true
                    table.insert(clean, trimmed)
                end
            end
        end
    end
    M.getSettings():saveSetting("extra_books_roots", #clean > 0 and clean or nil)
    M.save()
end

function M.addExtraRoot(path)
    if type(path) ~= "string" then return end
    local trimmed = path:match("^%s*(.-)%s*$"):gsub("/+$", "")
    if trimmed == "" then return end
    local cur = M.getExtraRoots()
    local copy = {}
    for _, p in ipairs(cur) do table.insert(copy, p) end
    table.insert(copy, trimmed)
    M.setExtraRoots(copy)
end

function M.removeExtraRoot(path)
    local cur = M.getExtraRoots()
    local copy = {}
    for _, p in ipairs(cur) do
        if p ~= path then table.insert(copy, p) end
    end
    M.setExtraRoots(copy)
end

function M.getAllBookRoots(primary_root)
    local roots = {}
    local seen = {}
    local function pushRoot(r)
        if type(r) ~= "string" or r == "" then return end
        local canon = M.normalizePath(r) or r
        if not seen[canon] and lfs.attributes(r, "mode") == "directory" then
            seen[canon] = true
            table.insert(roots, r)
        end
    end
    pushRoot(primary_root or M.getBooksRoot())
    for _, extra in ipairs(M.getExtraRoots()) do
        pushRoot(extra)
    end
    return roots
end

-- Optional user-configured excluded folders (empty by default — nothing is excluded unless the user adds it).
function M.getExcludedFolders()
    local list = M.getSettings():readSetting("excluded_folders")
    return type(list) == "table" and list or {}
end

function M.setExcludedFolders(list)
    local clean = {}
    local seen = {}
    if type(list) == "table" then
        for _, item in ipairs(list) do
            if type(item) == "string" then
                local trimmed = item:match("^%s*(.-)%s*$"):gsub("/+$", "")
                local key = trimmed:lower()
                if trimmed ~= "" and not seen[key] then
                    seen[key] = true
                    table.insert(clean, trimmed)
                end
            end
        end
    end
    M.getSettings():saveSetting("excluded_folders", #clean > 0 and clean or nil)
    M.save()
end

function M.addExcludedFolder(name)
    if type(name) ~= "string" then return end
    local trimmed = name:match("^%s*(.-)%s*$"):gsub("/+$", "")
    if trimmed == "" then return end
    local cur = M.getExcludedFolders()
    local copy = {}
    for _, item in ipairs(cur) do table.insert(copy, item) end
    table.insert(copy, trimmed)
    M.setExcludedFolders(copy)
end

function M.removeExcludedFolder(name)
    local cur = M.getExcludedFolders()
    local copy = {}
    local target = tostring(name or ""):lower()
    for _, item in ipairs(cur) do
        if item:lower() ~= target then table.insert(copy, item) end
    end
    M.setExcludedFolders(copy)
end

function M.isPathExcluded(full_path, entry_name)
    local excluded = M.getExcludedFolders()
    if #excluded == 0 then return false end
    local low_name = type(entry_name) == "string" and entry_name:lower() or ""
    local low_full = type(full_path) == "string" and full_path:gsub("/+$", ""):lower() or ""
    for _, ex in ipairs(excluded) do
        local low_ex = ex:lower()
        if low_ex ~= "" then
            if low_name ~= "" and low_name == low_ex then
                return true
            end
            if low_full ~= "" and (low_full == low_ex or low_full:sub(-(#low_ex + 1)) == "/" .. low_ex) then
                return true
            end
        end
    end
    return false
end

local function safeDofile(path)
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    -- Reject empty files and Lua/LuaJIT bytecode chunks (starting with ESC / 0x1b).
    if not content or content == "" or content:byte(1) == 27 then
        return nil
    end
    local fn
    if setfenv then
        fn = loadstring(content, "@" .. path)
        if not fn then return nil end
        setfenv(fn, {})
    else
        fn = load(content, "@" .. path, "t", {})
        if not fn then return nil end
    end
    local ok, res = pcall(fn)
    if ok and type(res) == "table" then return res end
    return nil
end

function M.getHistoryBooks()
    local books = {}
    local seen = {}
    local function addIfValid(f)
        if f and M.isSupportedBook(f) and not seen[f] and lfs.attributes(f, "mode") == "file" then
            seen[f] = true
            local name = f:match("([^/]+)$") or f
            table.insert(books, { name = name, path = f })
        end
    end

    local ok_rh, ReadHistory = pcall(require, "readhistory")
    if ok_rh and ReadHistory and ReadHistory.hist then
        for _, item in ipairs(ReadHistory.hist) do
            addIfValid(item and item.file)
        end
        return books
    end

    local hist_path = DataStorage:getDataDir() .. "/history.lua"
    local hist = safeDofile(hist_path)
    if type(hist) == "table" then
        for _, item in ipairs(hist) do
            addIfValid(item and item.file)
        end
    end
    return books
end

function M.discoverHardcoverToken()
    local own = M.getSettings():readSetting("hardcover_token")
    if own and own ~= "" then return own, "bookgauge" end

    local settings_dir = DataStorage:getSettingsDir()
    local data_dir = DataStorage:getDataDir()

    local shared = safeDofile(settings_dir .. "/api_keys.lua")
    if shared and shared.hardcover_token and shared.hardcover_token ~= "" then
        return shared.hardcover_token, "settings/api_keys.lua"
    end

    local hc_app = safeDofile(data_dir .. "/plugins/hardcoverapp.koplugin/hardcover_config.lua")
    if hc_app and (hc_app.token or hc_app.api_token or hc_app.api_key) then
        local tok = hc_app.token or hc_app.api_token or hc_app.api_key
        if tok ~= "" then return tok, "hardcoverapp.koplugin" end
    end

    local hc_sync = safeDofile(settings_dir .. "/hardcoversync.lua")
    if hc_sync and (hc_sync.api_token or hc_sync.token or hc_sync.api_key) then
        local tok = hc_sync.api_token or hc_sync.token or hc_sync.api_key
        if tok ~= "" then return tok, "hardcoversync.lua" end
    end

    return nil, nil
end

local function nonEmpty(v)
    return (type(v) == "string" and v ~= "") and v or nil
end

local function isLocalhostUrl(url)
    if type(url) ~= "string" then return false end
    local host = url:match("^http://([^/:%?#]+)")
    if not host then return false end
    host = host:lower()
    return host == "localhost" or host == "127.0.0.1" or host == "[::1]"
end

local function isOllamaOrLocalAI(provider, base_url)
    local p = type(provider) == "string" and provider:match("^%s*(.-)%s*$"):lower() or ""
    if p == "ollama" then return true end
    return isLocalhostUrl(base_url)
end

local function pickAssistantProvider(provider_settings)
    if type(provider_settings) ~= "table" then return nil end
    local fallback = nil
    for prov_key, pcfg in pairs(provider_settings) do
        if type(pcfg) == "table" then
            local handler = (tostring(prov_key):match("^([^_]+)") or tostring(prov_key)):lower()
            local base_url = nonEmpty(pcfg.base_url)
            local api_key = nonEmpty(pcfg.api_key)
            if api_key or isOllamaOrLocalAI(handler, base_url) then
                local entry = {
                    provider = handler,
                    api_key = api_key or "",
                    model = nonEmpty(pcfg.model),
                    base_url = base_url,
                }
                if pcfg.default == true then
                    return entry
                end
                if not fallback then fallback = entry end
            end
        end
    end
    return fallback
end

function M.discoverAIKey()
    local own_prov = nonEmpty(M.getSettings():readSetting("ai_provider"))
    local own = nonEmpty(M.getSettings():readSetting("ai_api_key"))
    local own_base = nonEmpty(M.getSettings():readSetting("ai_base_url"))
    if own or isOllamaOrLocalAI(own_prov, own_base) then
        return {
            provider = own_prov or "gemini",
            api_key = own or "",
            model = nonEmpty(M.getSettings():readSetting("ai_model")),
            base_url = own_base,
            source = "bookgauge",
        }
    end

    local settings_dir = DataStorage:getSettingsDir()
    local data_dir = DataStorage:getDataDir()

    local shared = safeDofile(settings_dir .. "/api_keys.lua")
    if shared then
        local s_prov = nonEmpty(shared.ai_provider)
        local s_key = nonEmpty(shared.ai_api_key)
        local s_base = nonEmpty(shared.base_url) or nonEmpty(shared.ai_base_url)
        if s_key or isOllamaOrLocalAI(s_prov, s_base) then
            return {
                provider = s_prov or "gemini",
                api_key = s_key or "",
                model = nonEmpty(shared.ai_model),
                base_url = s_base,
                source = "settings/api_keys.lua",
            }
        end
    end

    local asst_cfg = safeDofile(data_dir .. "/plugins/assistant.koplugin/configuration.lua")
    if asst_cfg then
        local picked = pickAssistantProvider(asst_cfg.provider_settings)
        if picked then
            picked.source = "assistant.koplugin"
            return picked
        end
    end

    local asst_set = safeDofile(settings_dir .. "/assistant.lua")
    if asst_set then
        local picked = pickAssistantProvider(asst_set.provider_settings)
        if picked then
            picked.source = "settings/assistant.lua"
            return picked
        end
    end

    return nil
end

-- Auto-detects effective tier honestly: only uses Tier 3 if AI key OR enriched Tier 3 metadata exists.
function M.getEffectiveTier(has_tier3_meta, has_tier2_meta)
    if M.isDebugMode() then
        local dbg = M.getDebugTier()
        if dbg == "tier1" or dbg == "tier2" or dbg == "tier3" then
            return dbg
        end
    end
    if M.discoverAIKey() or has_tier3_meta then return "tier3" end
    if M.discoverHardcoverToken() or has_tier2_meta then return "tier2" end
    return "tier1"
end

return M
