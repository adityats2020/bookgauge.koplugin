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

local SUPPORTED_EXTS = {
    epub = true,
    kepub = true,
    mobi = true,
    azw3 = true,
    pdf = true,
    fb2 = true,
    cbz = true,
    djvu = true,
}

function M.isSupportedBook(filename)
    if not filename then return false end
    local ext = filename:lower():match("%.([^%.]+)$")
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

function M.normalizePath(filepath)
    if not filepath then return nil end
    if ok_ffi and ffiUtil and ffiUtil.realpath then
        local rp = ffiUtil.realpath(filepath)
        if rp and rp ~= "" then return rp end
    end
    return (filepath:gsub("^/sdcard/", "/storage/emulated/0/"))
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

function M.saveCachedEnrichment(filepath, entry)
    if not filepath or type(entry) ~= "table" then return end
    local cache = M.getCache()
    local books = cache:readSetting("books")
    if type(books) ~= "table" then books = {} end
    books[M.normalizePath(filepath)] = entry
    cache:saveSetting("books", books)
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

function M.isHideFinished()
    return M.getSettings():readSetting("hide_finished") == true
end

function M.setHideFinished(val)
    M.getSettings():saveSetting("hide_finished", val and true or false)
    M.save()
end

function M.isAutoSyncOnline()
    return M.getSettings():nilOrTrue("auto_sync_online")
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
    if lfs.attributes("/storage/emulated/0/NOOK", "mode") == "directory" then
        return "/storage/emulated/0/NOOK"
    end
    return Device.home_dir or "/storage/emulated/0"
end

function M.setBooksRoot(path)
    M.getSettings():saveSetting("books_root", (path and path ~= "") and path or nil)
    M.save()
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
    local ok, hist = pcall(dofile, hist_path)
    if ok and type(hist) == "table" then
        for _, item in ipairs(hist) do
            addIfValid(item and item.file)
        end
    end
    return books
end

local function safeDofile(path)
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local ok, res = pcall(dofile, path)
    if ok and type(res) == "table" then return res end
    return nil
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

local function pickAssistantProvider(provider_settings)
    if type(provider_settings) ~= "table" then return nil end
    local fallback = nil
    for prov_key, pcfg in pairs(provider_settings) do
        if type(pcfg) == "table" and pcfg.api_key and pcfg.api_key ~= "" then
            local handler = (tostring(prov_key):match("^([^_]+)") or tostring(prov_key)):lower()
            local entry = {
                provider = handler,
                api_key = pcfg.api_key,
                model = nonEmpty(pcfg.model),
                base_url = nonEmpty(pcfg.base_url),
            }
            if pcfg.default == true then
                return entry
            end
            if not fallback then fallback = entry end
        end
    end
    return fallback
end

function M.discoverAIKey()
    local own = M.getSettings():readSetting("ai_api_key")
    if own and own ~= "" then
        return {
            provider = nonEmpty(M.getSettings():readSetting("ai_provider")) or "gemini",
            api_key = own,
            model = nonEmpty(M.getSettings():readSetting("ai_model")),
            base_url = nonEmpty(M.getSettings():readSetting("ai_base_url")),
            source = "bookgauge",
        }
    end

    local settings_dir = DataStorage:getSettingsDir()
    local data_dir = DataStorage:getDataDir()

    local shared = safeDofile(settings_dir .. "/api_keys.lua")
    if shared and shared.ai_api_key and shared.ai_api_key ~= "" then
        return {
            provider = nonEmpty(shared.ai_provider) or "gemini",
            api_key = shared.ai_api_key,
            model = nonEmpty(shared.ai_model),
            base_url = nonEmpty(shared.base_url),
            source = "settings/api_keys.lua",
        }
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
