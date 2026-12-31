-- bg_meta.lua — Book metadata extraction, session index cache, Tier 1/2/3 formatting, and dynamic grouping.

local lfs = require("libs/libkoreader-lfs")
local Store = require("bg_store")

local M = {}

local COVER_SPECS = { max_cover_w = 400, max_cover_h = 600 }
local _books_cache = {}
local _meta_cache = {}
local _calibre_cache = {}
local _comic_cache = {}
local _defer_sync_extract = false

function M.setDeferSyncExtract(enabled)
    _defer_sync_extract = enabled == true
end

local HTML_ENTITIES = {
    ["&amp;"]   = "&",
    ["&lt;"]    = "<",
    ["&gt;"]    = ">",
    ["&quot;"]  = '"',
    ["&apos;"]  = "'",
    ["&#39;"]   = "'",
    ["&nbsp;"]  = " ",
    ["&rsquo;"] = "’",
    ["&lsquo;"] = "‘",
    ["&rdquo;"] = "”",
    ["&ldquo;"] = "“",
    ["&mdash;"] = "—",
    ["&ndash;"] = "–",
    ["&hellip;"]= "…",
    ["&#8217;"] = "’",
    ["&#8216;"] = "‘",
    ["&#8220;"] = "“",
    ["&#8221;"] = "”",
    ["&#8212;"] = "—",
    ["&#8211;"] = "–",
}

function M.decodeHtmlEntities(str)
    if type(str) ~= "string" or str == "" then return "" end
    return (str:gsub("&[#%w]+;", function(ent)
        return HTML_ENTITIES[ent] or ent
    end))
end

function M.invalidateCache()
    _books_cache = {}
    _meta_cache = {}
    _calibre_cache = {}
    _comic_cache = {}
    if Store.invalidatePathCache then
        Store.invalidatePathCache()
    end
end

-- Parse ComicInfo.xml content (used by .cbz manga/comics where MuPDF reports blank metadata).
function M.parseComicInfoXml(xml)
    if type(xml) ~= "string" or xml == "" then return nil end
    local function tagVal(tag)
        local v = xml:match("<" .. tag .. "[^>]*>(.-)</" .. tag .. ">")
        if not v then return nil end
        v = M.decodeHtmlEntities(v):gsub("%s+", " "):match("^%s*(.-)%s*$")
        return v ~= "" and v or nil
    end
    local title = tagVal("Title")
    local series = tagVal("Series")
    local number = tagVal("Number")
    local writer = tagVal("Writer") or tagVal("Penciller")
    local genre_raw = tagVal("Genre")
    local tags_raw = tagVal("Tags")
    local summary = tagVal("Summary")
    local pages = tonumber(tagVal("PageCount"))
    if not (title or series or writer or genre_raw or tags_raw or summary) then
        return nil
    end
    local keywords = {}
    if genre_raw then
        for part in genre_raw:gmatch("[^,;]+") do
            local p = part:match("^%s*(.-)%s*$")
            if p ~= "" then table.insert(keywords, p) end
        end
    end
    if tags_raw then
        for part in tags_raw:gmatch("[^,;]+") do
            local p = part:match("^%s*(.-)%s*$")
            if p ~= "" then table.insert(keywords, p) end
        end
    end
    return {
        title = title or (series and number and (series .. " #" .. number)) or series,
        authors = writer,
        series = series,
        series_index = tonumber(number) or number,
        keywords = #keywords > 0 and table.concat(keywords, "\n") or nil,
        description = summary,
        pages = pages,
    }
end

function M.getComicInfo(filepath)
    if type(filepath) ~= "string" or not filepath:lower():match("%.cbz$") then
        return nil
    end
    if _comic_cache[filepath] ~= nil then
        return _comic_cache[filepath] or nil
    end
    local ok_ar, Archiver = pcall(require, "ffi/archiver")
    if not ok_ar or not Archiver or not Archiver.Reader then
        _comic_cache[filepath] = false
        return nil
    end
    local parsed = nil
    pcall(function()
        local arc = Archiver.Reader:new()
        if arc:open(filepath) then
            for entry in arc:iterate() do
                if entry.mode == "file" and entry.path and entry.path:lower():match("comicinfo%.xml$") then
                    local xml = arc:extractToMemory(entry.index)
                    if xml and xml ~= "" then
                        parsed = M.parseComicInfoXml(xml)
                    end
                    break
                end
            end
            arc:close()
        end
    end)
    _comic_cache[filepath] = parsed or false
    return parsed
end

-- Parse Calibre's metadata.calibre JSON sidecar (written by Calibre USB & Wireless transfers).
function M.parseCalibreMetadataJson(raw_json)
    if type(raw_json) ~= "string" or raw_json == "" then return {} end
    local ok_j, json = pcall(require, "json")
    if not ok_j or not json then return {} end
    local ok_p, arr = pcall(json.decode, raw_json)
    if not ok_p or type(arr) ~= "table" then return {} end
    local index = {}
    for _, item in ipairs(arr) do
        if type(item) == "table" and type(item.lpath) == "string" and item.lpath ~= "" then
            local lpath_norm = item.lpath:gsub("\\", "/"):lower()
            local base_norm = lpath_norm:match("([^/]+)$") or lpath_norm
            local authors = nil
            if type(item.authors) == "table" and #item.authors > 0 then
                authors = table.concat(item.authors, ", ")
            elseif type(item.authors) == "string" and item.authors ~= "" then
                authors = item.authors
            end
            local keywords = nil
            if type(item.tags) == "table" and #item.tags > 0 then
                keywords = table.concat(item.tags, "\n")
            end
            local rec = {
                title = (type(item.title) == "string" and item.title ~= "") and item.title or nil,
                authors = authors,
                series = (type(item.series) == "string" and item.series ~= "") and item.series or nil,
                series_index = item.series_index,
                keywords = keywords,
                description = (type(item.comments) == "string" and item.comments ~= "") and item.comments or nil,
            }
            index[lpath_norm] = rec
            if not index[base_norm] then
                index[base_norm] = rec
            end
        end
    end
    return index
end

function M.loadCalibreMetadata(root)
    if type(root) ~= "string" or root == "" then return {} end
    local key = Store.normalizePath(root) or root
    if _calibre_cache[key] then return _calibre_cache[key] end
    local sidecar = root:gsub("/+$", "") .. "/metadata.calibre"
    if lfs.attributes(sidecar, "mode") ~= "file" then
        _calibre_cache[key] = {}
        return _calibre_cache[key]
    end
    local f = io.open(sidecar, "rb")
    if not f then
        _calibre_cache[key] = {}
        return _calibre_cache[key]
    end
    local raw = f:read("*a")
    f:close()
    _calibre_cache[key] = M.parseCalibreMetadataJson(raw)
    return _calibre_cache[key]
end

function M.getCalibreMeta(filepath)
    if type(filepath) ~= "string" or filepath == "" then return nil end
    local low_fp = filepath:gsub("\\", "/"):lower()
    local base = low_fp:match("([^/]+)$") or low_fp
    for _, r in ipairs(Store.getAllBookRoots()) do
        local idx = M.loadCalibreMetadata(r)
        if next(idx) ~= nil then
            local low_r = (r:gsub("\\", "/"):gsub("/+$", "") .. "/"):lower()
            if low_fp:sub(1, #low_r) == low_r then
                local rel = low_fp:sub(#low_r + 1)
                if idx[rel] then return idx[rel] end
            end
            if idx[base] then return idx[base] end
        end
    end
    return nil
end

function M.getBookInfo(filepath, get_cover)
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok_bim or not BookInfoManager then return nil end

    local canon = Store.normalizePath(filepath) or filepath
    local want_cov = get_cover and true or false
    local info = BookInfoManager:getBookInfo(canon, want_cov)
    if (not info or not info.cover_fetched) and canon ~= filepath then
        local alt = BookInfoManager:getBookInfo(filepath, want_cov)
        if alt and alt.cover_fetched then info = alt end
    end
    -- Only trigger synchronous EPUB unzip + cover decode when a cover is actually being rendered
    -- and synchronous extraction is not deferred (e.g. during background library prep).
    if get_cover and not _defer_sync_extract and (not info or not info.cover_fetched) then
        pcall(function() BookInfoManager:extractBookInfo(canon, COVER_SPECS) end)
        info = BookInfoManager:getBookInfo(canon, true)
    end
    return info
end

function M.getUnindexedBooks(root)
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok_bim or not BookInfoManager then return {} end
    local all = M.getLibraryBooks(root)
    local missing = {}
    for _, b in ipairs(all) do
        local canon = Store.normalizePath(b.path) or b.path
        local info = BookInfoManager:getBookInfo(canon, false)
        if (not info or not info.cover_fetched) and canon ~= b.path then
            info = BookInfoManager:getBookInfo(b.path, false)
        end
        if not info or not info.cover_fetched then
            table.insert(missing, b)
        end
    end
    return missing
end

function M.indexSingleBook(filepath)
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok_bim or not BookInfoManager then return false end
    local canon = Store.normalizePath(filepath) or filepath
    local ok = pcall(function()
        BookInfoManager:extractBookInfo(canon, COVER_SPECS)
    end)
    _meta_cache[filepath] = nil
    return ok
end

function M.getBookInfoWithCover(filepath)
    return M.getBookInfo(filepath, true)
end

function M.normalizePace(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    local l = raw:lower()
    if l:match("medium%-fast") or l:match("moderate%-fast") or l:match("med%-fast") then
        return "Medium-Fast Pace"
    elseif l:match("fast") or l:match("quick") or l:match("brisk") or l:match("relentless") then
        return "Fast Pace"
    elseif l:match("slow") or l:match("gentle") or l:match("leisure") or l:match("unhurried") then
        return "Slow-Burn"
    elseif l:match("steady") or l:match("medium") or l:match("moderate") or l:match("even")
            or l:match("standard") or l:match("normal") or l:match("regular") then
        return "Steady Pace"
    end
    return raw
end

-- Estimate pages from file size when KOReader hasn't opened an EPUB yet.
local function estimatePagesFromFile(filepath)
    local sz = lfs.attributes(filepath, "size")
    if not sz or sz <= 0 then return nil end
    -- Typical text EPUB ~3.5 KB/page (clamped cleanly for image-heavy EPUBs)
    local est = math.floor(sz / 3800)
    if est < 90 then est = 90 end
    if est > 950 then est = 950 end
    return est
end

function M.getLengthBucket(pages, filepath)
    local p = tonumber(pages)
    local is_est = false
    if not p or p <= 0 then
        p = estimatePagesFromFile(filepath)
        is_est = true
    end
    if not p or p <= 0 then
        return "Medium (200–450p)", "Medium Read"
    end
    local hrs = math.max(1, math.floor((p / 55) * 2 + 0.5) / 2)
    local hrs_str = (hrs == math.floor(hrs)) and string.format("~%d hrs", hrs) or string.format("~%.1f hrs", hrs)
    local prefix = is_est and "Est. " or ""
    if p < 200 then
        return "Quick (<200p)", "Quick Read (" .. prefix .. hrs_str .. ")"
    elseif p < 450 then
        return "Medium (200–450p)", "Medium Read (" .. prefix .. hrs_str .. ")"
    elseif p < 700 then
        return "Long (450–700p)", "Long Read (" .. prefix .. hrs_str .. ")"
    else
        return "Epic (700p+)", "Epic Read (" .. prefix .. hrs_str .. ")"
    end
end

-- Check reading status & progress % from KOReader's sidecar metadata (if opened).
-- Returns: is_finished (bool), pct (0-100 or nil), reading_status ("finished"|"abandoned"|"on_hold"|"reading"|"unread")
function M.getReadingProgress(filepath)
    local ok_ds, DocSettings = pcall(require, "docsettings")
    if not ok_ds or not DocSettings or not DocSettings:hasSidecarFile(filepath) then
        return false, nil, "unread"
    end
    local ok, ds = pcall(DocSettings.open, DocSettings, filepath)
    if not ok or not ds then return false, nil, "unread" end
    local summary = ds:readSetting("summary")
    local sum_status = (type(summary) == "table" and type(summary.status) == "string") and summary.status:lower() or ""
    local raw_pct = tonumber(ds:readSetting("percent_finished")) or 0
    local pct = math.floor(raw_pct * 100 + 0.5)
    if sum_status == "abandoned" then
        return false, pct > 0 and pct or nil, "abandoned"
    end
    if sum_status == "on_hold" or sum_status == "onhold" or sum_status == "paused" then
        return false, pct > 0 and pct or nil, "on_hold"
    end
    if sum_status == "complete" or raw_pct >= 0.99 then
        return true, 100, "finished"
    end
    if pct > 0 or sum_status == "reading" then
        return false, pct > 0 and pct or 1, "reading"
    end
    return false, nil, "unread"
end

function M.isBookFinished(filepath)
    local finished = M.getReadingProgress(filepath)
    return finished
end

-- Tokenize EPUB and PDF keyword blobs (PDFs/Calibre often pack multiple tags with ';', '|', or ',' on one line).
function M.splitKeywords(raw, filepath)
    local out = {}
    if type(raw) ~= "string" or raw == "" then return out end
    local is_pdf = type(filepath) == "string" and filepath:lower():match("%.pdf$") ~= nil
    local seen = {}
    local function pushToken(tok)
        local t = tok:match("^%s*(.-)%s*$")
        if t ~= "" and not seen[t:lower()] then
            seen[t:lower()] = true
            table.insert(out, t)
        end
    end
    for line in raw:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
            -- Preserve structured key: value tags intact (e.g. "Mood: Fun, fast, witty")
            local is_structured = trimmed:match("^#?[A-Za-z][A-Za-z ]*:%s*.+$") ~= nil
            if not is_structured and (is_pdf or trimmed:find(";", 1, true) or trimmed:find("|", 1, true)) then
                local sep_pat = is_pdf and "[^;|,]+" or "[^;|]+"
                for part in trimmed:gmatch(sep_pat) do
                    pushToken(part)
                end
            else
                pushToken(trimmed)
            end
        end
    end
    return out
end

function M.parseBookMeta(filepath, with_cover)
    local cached_meta = _meta_cache[filepath]
    if cached_meta then
        if not with_cover then
            return cached_meta
        end
        -- Reuse already-parsed metadata/DocSettings and only fetch the cover blitbuffer for visible rows.
        local info_cov = M.getBookInfo(filepath, true)
        local copy = {}
        for k, v in pairs(cached_meta) do copy[k] = v end
        if info_cov then
            copy.cover_bb = info_cov.cover_bb
            copy.cover_w = info_cov.cover_w
            copy.cover_h = info_cov.cover_h
            if not copy.title and info_cov.title then copy.title = info_cov.title end
            if not copy.authors and info_cov.authors then copy.authors = info_cov.authors end
        end
        return copy
    end

    local info = M.getBookInfo(filepath, with_cover)
    local comic = M.getComicInfo(filepath)
    local calibre = M.getCalibreMeta(filepath)
    if comic or calibre then
        local merged = {}
        if type(info) == "table" then
            for k, v in pairs(info) do merged[k] = v end
        end
        local function fillFrom(src)
            if type(src) ~= "table" then return end
            if (not merged.title or merged.title == "") and src.title then merged.title = src.title end
            if (not merged.authors or merged.authors == "") and src.authors then merged.authors = src.authors end
            if (not merged.series or merged.series == "") and src.series then
                merged.series = src.series
                if merged.series_index == nil and src.series_index ~= nil then
                    merged.series_index = src.series_index
                end
            end
            if (not merged.keywords or merged.keywords == "") and src.keywords then merged.keywords = src.keywords end
            if (not merged.description or merged.description == "") and src.description then merged.description = src.description end
            if (not merged.pages or tonumber(merged.pages) == 0) and src.pages then merged.pages = src.pages end
        end
        fillFrom(comic)
        fillFrom(calibre)
        info = merged
    end
    local cached = Store.getCachedEnrichment(filepath)

    local pacing, effort, custom_mood
    local custom_genres = {}
    local themes = {}
    if info and info.keywords and info.keywords ~= "" then
        for _, t in ipairs(M.splitKeywords(info.keywords, filepath)) do
            local low = t:lower()
            if low:match("^#?pace:%s*") then
                pacing = M.normalizePace(t:gsub("^#?[Pp][Aa][Cc][Ee]:%s*", ""))
            elseif low:match("^#?effort to read:%s*") or low:match("^#?effort:%s*") then
                effort = t:gsub("^#?[Ee][Ff][Ff][Oo][Rr][Tt][^:]*:%s*", "")
            elseif low:match("^readability:%s*") then
                effort = t:gsub("^[Rr][Ee][Aa][Dd][Aa][Bb][Ii][Ll][Ii][Tt][Yy]:%s*", "")
            elseif low:match("^diff:%s*") then
                effort = t:gsub("^[Dd][Ii][Ff][Ff]:%s*", "")
            elseif low:match("^#?genre:%s*") then
                local g = t:gsub("^#?[Gg][Ee][Nn][Rr][Ee]:%s*", ""):match("^%s*(.-)%s*$")
                if g ~= "" then table.insert(custom_genres, g) end
            elseif low:match("^#?mood:%s*") then
                local m = t:gsub("^#?[Mm][Oo][Oo][Dd]:%s*", ""):match("^%s*(.-)%s*$")
                if m ~= "" then custom_mood = m end
            else
                table.insert(themes, t)
            end
        end
    end

    local mood, raw_blurb
    if info and info.description and info.description ~= "" then
        mood = info.description:match("Mood:%s*(.-)%s*Pacing:")
            or info.description:match("Mood:%s*([^\r\n]+)")
        if mood then
            mood = M.decodeHtmlEntities(mood:gsub("<[^>]+>", "")):gsub("%s+", " "):match("^%s*(.-)%s*$")
        end
        raw_blurb = M.decodeHtmlEntities(info.description:gsub("<[^>]+>", " ")):gsub("%s+", " "):match("^%s*(.-)%s*$")
    end
    if custom_mood then
        mood = custom_mood
    end

    -- Overlay on-device Wi-Fi enrichment cache if present
    local pages = (info and tonumber(info.pages) and tonumber(info.pages) > 0) and tonumber(info.pages) or nil
    local raw_series = (info and type(info.series) == "string" and info.series ~= "") and info.series or nil
    local series, subseries = raw_series, nil
    local series_index = info and info.series_index or nil
    local subseries_index = nil
    -- Support hierarchical Calibre series notation (e.g. "Discworld.City Watch" or "Discworld: City Watch")
    if raw_series then
        local parent, child = raw_series:match("^(.-)%s*[:%.]%s*(.+)$")
        if parent and child and parent ~= "" and child ~= "" and not raw_series:match("^[A-Za-z]%.") then
            series = parent:match("^%s*(.-)%s*$")
            subseries = child:match("^%s*(.-)%s*$")
            subseries_index = series_index
        end
    end
    local genres = nil
    local rating = nil
    if type(cached) == "table" then
        if type(cached.pacing) == "string" and cached.pacing ~= "" then pacing = M.normalizePace(cached.pacing) end
        if type(cached.effort) == "string" and cached.effort ~= "" then effort = cached.effort end
        if type(cached.mood) == "string" and cached.mood ~= "" then mood = cached.mood end
        if not pages and tonumber(cached.pages) and tonumber(cached.pages) > 0 then
            pages = tonumber(cached.pages)
        end
        if not series and type(cached.series) == "string" and cached.series ~= "" then
            series = cached.series
            if cached.series_index ~= nil and tostring(cached.series_index) ~= "" then
                series_index = cached.series_index
            end
        elseif series and (series_index == nil or tostring(series_index) == "")
                and cached.series_index ~= nil and tostring(cached.series_index) ~= "" then
            series_index = cached.series_index
        end
        if not subseries and type(cached.subseries) == "string" and cached.subseries ~= "" then
            if not series or cached.subseries:lower() ~= series:lower() then
                subseries = cached.subseries
                if cached.subseries_index ~= nil and tostring(cached.subseries_index) ~= "" then
                    subseries_index = cached.subseries_index
                end
            end
        elseif subseries and (subseries_index == nil or tostring(subseries_index) == "")
                and cached.subseries_index ~= nil and tostring(cached.subseries_index) ~= "" then
            subseries_index = cached.subseries_index
        end
        if cached.rating then rating = tonumber(cached.rating) end
        if type(cached.genres) == "table" and #cached.genres > 0 then
            local clean_g = {}
            for _, g in ipairs(cached.genres) do
                if type(g) == "string" and g ~= "" then table.insert(clean_g, g) end
            end
            if #clean_g > 0 then genres = clean_g end
        end
        if type(cached.themes) == "table" and #cached.themes > 0 then
            local clean_t = {}
            for _, t in ipairs(cached.themes) do
                if type(t) == "string" and t ~= "" then table.insert(clean_t, t) end
            end
            if #clean_t > 0 then themes = clean_t end
        end
    end

    if #custom_genres > 0 then
        genres = custom_genres
    end

    local len_bucket, len_label = M.getLengthBucket(pages, filepath)
    local is_finished, pct_finished, reading_status = M.getReadingProgress(filepath)

    local result = {
        title = info and info.title or nil,
        authors = info and info.authors or nil,
        series = series,
        series_index = series_index,
        subseries = subseries,
        subseries_index = subseries_index,
        cover_bb = with_cover and info and info.cover_bb or nil,
        cover_w = with_cover and info and info.cover_w or nil,
        cover_h = with_cover and info and info.cover_h or nil,
        pacing = pacing,
        effort = effort,
        genres = genres,
        themes = themes,
        mood = mood,
        raw_blurb = raw_blurb,
        pages = pages,
        rating = rating,
        length_bucket = len_bucket,
        length_label = len_label,
        is_finished = is_finished,
        percent_finished = pct_finished,
        reading_status = reading_status,
    }

    if not with_cover then
        _meta_cache[filepath] = result
    end
    return result
end

-- Check whether sampled books already carry Tier 3 or Tier 2 metadata.
function M.detectLibraryTierCapabilities(books)
    local has_t3, has_t2 = false, false
    for i = 1, math.min(5, #books) do
        local m = M.parseBookMeta(books[i].path, false)
        if m.effort or m.mood then has_t3 = true end
        if m.pacing then has_t2 = true end
        if has_t3 then break end
    end
    return has_t3, has_t2
end

local function formatIndexNum(v)
    if v == nil or tostring(v) == "" then return nil end
    local num = tonumber(v)
    if num then
        return (num == math.floor(num)) and string.format("%d", num) or tostring(num)
    end
    return tostring(v):gsub("^#", "")
end

function M.formatSeriesBadge(meta)
    if not meta or not meta.series or meta.series == "" then return nil end
    local main_idx = formatIndexNum(meta.series_index)
    local main_str = main_idx and (meta.series .. " #" .. main_idx) or meta.series
    if meta.subseries and meta.subseries ~= "" and meta.subseries:lower() ~= meta.series:lower() then
        local sub_idx = formatIndexNum(meta.subseries_index)
        local sub_str = sub_idx and (meta.subseries .. " #" .. sub_idx) or meta.subseries
        return main_str .. " · " .. sub_str
    end
    return main_str
end

function M.formatCardLines(meta, tier)
    local themes = meta.themes or {}
    local genre_tags = {}
    local genre_seen = {}
    if type(meta.genres) == "table" and #meta.genres > 0 then
        for i = 1, math.min(2, #meta.genres) do
            local g = meta.genres[i]
            if type(g) == "string" and g ~= "" and not genre_seen[g:lower()] then
                genre_seen[g:lower()] = true
                table.insert(genre_tags, g)
            end
        end
    else
        local canonical = M.classifyCanonicalGenre(themes)
        if canonical then
            genre_seen[canonical:lower()] = true
            table.insert(genre_tags, canonical)
            local t4 = themes[4]
            local t5 = themes[5]
            if type(t4) == "string" and t4:lower() == canonical:lower()
                    and type(t5) == "string" and t5 ~= "" and not genre_seen[t5:lower()] then
                genre_seen[t5:lower()] = true
                table.insert(genre_tags, t5)
            end
        else
            for i = 4, math.min(5, #themes) do
                local g = themes[i]
                if type(g) == "string" and g ~= "" and not genre_seen[g:lower()] then
                    genre_seen[g:lower()] = true
                    table.insert(genre_tags, g)
                end
            end
        end
    end

    local t3 = {}
    local t3_seen = {}
    for i = 1, math.min(3, #themes) do
        local t = themes[i]
        if type(t) == "string" and t ~= "" and not genre_seen[t:lower()] and not t3_seen[t:lower()] then
            t3_seen[t:lower()] = true
            table.insert(t3, t)
        end
    end

    if tier == "tier1" then
        -- Zero-Setup: Reading Time / Length + Rating + Clean deduplicated topics + cleaned blurb
        local specs = {}
        if meta.length_label then table.insert(specs, meta.length_label) end
        if meta.rating then table.insert(specs, string.format("%.1f★", meta.rating)) end

        local topics = {}
        local seen = {}
        for _, g in ipairs(genre_tags) do
            if not seen[g:lower()] then seen[g:lower()] = true; table.insert(topics, g) end
        end
        for _, t in ipairs(t3) do
            if #topics < 4 and not seen[t:lower()] then seen[t:lower()] = true; table.insert(topics, t) end
        end

        local body = ""
        if meta.raw_blurb and meta.raw_blurb ~= "" and not meta.raw_blurb:match("^Mood:") then
            body = meta.raw_blurb
        end
        return table.concat(specs, "  ·  "), table.concat(topics, " · "), body

    elseif tier == "tier2" then
        -- Hardcover Community Mode: Community Pace + Length + Rating + Genres + Moods
        local specs = {}
        if meta.pacing then table.insert(specs, meta.pacing) end
        if meta.length_label then table.insert(specs, meta.length_label) end
        if meta.rating then table.insert(specs, string.format("%.1f★", meta.rating)) end
        local genre_line = #genre_tags > 0 and ("Genres: " .. table.concat(genre_tags, " · ")) or ""
        local moods_line = #t3 > 0 and ("Moods: " .. table.concat(t3, " · ")) or ""
        return table.concat(specs, "  ·  "), genre_line, moods_line

    else
        -- Tier 3 (Full BookGauge): Pace + Effort to Read (1/5-5/5) + Themes + Full Plain-English Mood
        local specs = {}
        local has_pace = type(meta.pacing) == "string" and meta.pacing ~= ""
        local has_effort = type(meta.effort) == "string" and meta.effort ~= ""
        if has_pace then table.insert(specs, meta.pacing) end
        if has_effort then table.insert(specs, "Effort to Read: " .. meta.effort) end
        if not has_pace and not has_effort then
            if meta.length_label then table.insert(specs, meta.length_label) end
            if tonumber(meta.rating) then table.insert(specs, string.format("%.1f★", tonumber(meta.rating))) end
        end
        local body = (type(meta.mood) == "string") and meta.mood or ""
        return table.concat(specs, "  ·  "), table.concat(t3, " · "), body
    end
end

function M.collectBooks(dir, _visited)
    local books = {}
    local visited = _visited or {}
    local canon = Store.normalizePath(dir) or dir
    if visited[canon] then return books end
    visited[canon] = true

    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return books end
    for entry in iter, obj do
        if entry ~= "." and entry ~= ".." and not entry:match("^%.") then
            local full = dir .. "/" .. entry
            local mode = lfs.attributes(full, "mode")
            if mode == "file" and Store.isSupportedBook(entry) then
                table.insert(books, { name = entry, path = full })
            elseif mode == "directory" and not entry:match("%.sdr$") and not Store.isPathExcluded(full, entry) then
                for _, sub_book in ipairs(M.collectBooks(full, visited)) do
                    table.insert(books, sub_book)
                end
            end
        end
    end
    if not _visited then
        table.sort(books, function(a, b) return a.name:lower() < b.name:lower() end)
    end
    return books
end

function M.getLibraryBooks(root, force_rescan)
    local roots = Store.getAllBookRoots(root)
    local cache_key = table.concat(roots, "|")
    if cache_key == "" then cache_key = tostring(root or "") end
    if force_rescan or not _books_cache[cache_key] then
        local combined = {}
        local seen_paths = {}
        for _, r in ipairs(roots) do
            for _, b in ipairs(M.collectBooks(r)) do
                local canon = Store.normalizePath(b.path) or b.path
                if not seen_paths[canon] then
                    seen_paths[canon] = true
                    table.insert(combined, b)
                end
            end
        end
        table.sort(combined, function(a, b) return a.name:lower() < b.name:lower() end)
        _books_cache[cache_key] = combined
    end
    local all = _books_cache[cache_key]
    if not Store.isHideFinished() then
        return all
    end
    local unread = {}
    for _, b in ipairs(all) do
        local m = M.parseBookMeta(b.path, false)
        if not m.is_finished and m.reading_status ~= "abandoned" then
            table.insert(unread, b)
        end
    end
    return unread
end

function M.filterBooks(books)
    if not Store.isHideFinished() then return books end
    local out = {}
    for _, b in ipairs(books) do
        local m = M.parseBookMeta(b.path, false)
        if not m.is_finished and m.reading_status ~= "abandoned" then
            table.insert(out, b)
        end
    end
    return out
end

function M.hasCollections()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection or type(ReadCollection.coll) ~= "table" then
        return false
    end
    for _, items in pairs(ReadCollection.coll) do
        if type(items) == "table" then
            for fp in pairs(items) do
                if type(fp) == "string" and Store.isSupportedBook(fp) and lfs.attributes(fp, "mode") == "file" then
                    return true
                end
            end
        end
    end
    return false
end

function M.getEffectiveGenreSource()
    local src = Store.getGenreSource()
    if src == "collections" and not M.hasCollections() then
        return "folders"
    end
    return src
end

function M.scanTopGenres(root)
    local src = M.getEffectiveGenreSource()
    if src == "tags" then
        return M.scanTagGenres(root)
    elseif src == "collections" then
        return M.scanCollections()
    end
    local genres = {}
    local ok, iter, obj = pcall(lfs.dir, root)
    if not ok then return genres end
    for g_entry in iter, obj do
        if g_entry ~= "." and g_entry ~= ".." and not g_entry:match("^%.") and not g_entry:match("%.sdr$") then
            local g_path = root .. "/" .. g_entry
            if lfs.attributes(g_path, "mode") == "directory" and not Store.isPathExcluded(g_path, g_entry) then
                local subgenres = {}
                local sub_ok, sub_iter, sub_obj = pcall(lfs.dir, g_path)
                if sub_ok then
                    for s_entry in sub_iter, sub_obj do
                        if s_entry ~= "." and s_entry ~= ".." and not s_entry:match("^%.") and not s_entry:match("%.sdr$") then
                            local s_path = g_path .. "/" .. s_entry
                            if lfs.attributes(s_path, "mode") == "directory" then
                                local s_books = M.filterBooks(M.collectBooks(s_path))
                                if #s_books > 0 then
                                    table.insert(subgenres, {
                                        label = s_entry,
                                        full_label = g_entry .. " / " .. s_entry,
                                        books = s_books,
                                    })
                                end
                            end
                        end
                    end
                end
                table.sort(subgenres, function(a, b) return a.label:lower() < b.label:lower() end)
                local all_books = M.filterBooks(M.collectBooks(g_path))
                if #all_books > 0 then
                    table.insert(genres, {
                        label = g_entry,
                        books = all_books,
                        subgenres = subgenres,
                    })
                end
            end
        end
    end
    table.sort(genres, function(a, b) return a.label:lower() < b.label:lower() end)
    if #genres == 0 then
        -- Flat library (no genre subfolders): auto-group by EPUB/synced tags if available
        local tag_genres = M.scanTagGenres(root)
        if #tag_genres > 1 or (#tag_genres == 1 and tag_genres[1].label ~= "Uncategorized") then
            return tag_genres
        end
        local loose = M.getLibraryBooks(root)
        if #loose > 0 then
            table.insert(genres, { label = "All Books", books = loose, subgenres = {} })
        end
    end
    return genres
end

local CANONICAL_GENRE_RULES = {
    { "Fantasy",                   { "fantasy", "discworld", "magic", "wizards", "witches", "dragons", "mythology" } },
    { "Sci-Fi",                    { "science fiction", "sci%-fi", "space opera", "cyberpunk", "dystopi", "artificial intelligence", "time travel", "robots" } },
    { "Horror",                    { "horror", "ghost stories", "supernatural fiction", "occult fiction", "haunted" } },
    { "Mystery & Thriller",        { "mystery", "detective", "thriller", "suspense", "crime fiction", "espionage", "spy stories", "murder" } },
    { "True Crime",                { "true crime", "serial murder", "criminal investigation", "murderers" } },
    { "Biography & Memoir",        { "biography", "biographies", "autobiography", "memoir", "personal narratives" } },
    { "History",                   { "history", "world war", "vietnam war", "cold war", "nazi", "third reich", "nuclear weapons", "shipwreck", "historical" } },
    { "Business & Tech",           { "silicon valley", "technology", "computer", "software", "business", "startup", "corporate", "internet", "facebook", "minicomputers" } },
    { "Philosophy & Productivity", { "time management", "productivity", "self%-help", "philosophy", "psychology", "work%-life" } },
    { "Science & Nature",          { "science", "poison", "forensic", "chemistry", "physics", "mountaineering", "expedition", "nature" } },
    { "Classics & Literary",       { "classics", "literary fiction", "western", "adventure stories", "family saga" } },
    { "Non-Fiction",               { "nonfiction", "non%-fiction", "journalism", "politics", "democracy", "fascism", "economics", "sociology" } },
}

-- Map noisy library-catalog (MARC / Open Library) subjects to a clean canonical genre.
function M.classifyCanonicalGenre(subjects)
    if type(subjects) ~= "table" or #subjects == 0 then return nil end
    local lowered = {}
    for _, s in ipairs(subjects) do
        if type(s) == "string" and s ~= "" then
            table.insert(lowered, s:lower())
        end
    end
    local joined = table.concat(lowered, " | ")
    for _, rule in ipairs(CANONICAL_GENRE_RULES) do
        local canonical, patterns = rule[1], rule[2]
        for _, pat in ipairs(patterns) do
            if joined:find(pat) then
                return canonical
            end
        end
    end
    return nil
end

function M.scanTagGenres(root)
    local all_books = M.getLibraryBooks(root)
    local buckets = {}
    for _, b in ipairs(all_books) do
        local cached = Store.getCachedEnrichment(b.path)
        local genre, subgenre = nil, nil
        if cached and cached.source == "openlibrary" then
            -- Normalize raw Open Library MARC subjects into clean canonical genres
            local combined = {}
            if type(cached.genres) == "table" then
                for _, s in ipairs(cached.genres) do table.insert(combined, s) end
            end
            if type(cached.themes) == "table" then
                for _, s in ipairs(cached.themes) do table.insert(combined, s) end
            end
            genre = M.classifyCanonicalGenre(combined)
        elseif cached and type(cached.genres) == "table" and type(cached.genres[1]) == "string" and cached.genres[1] ~= "" then
            genre = cached.genres[1]
            if type(cached.genres[2]) == "string" and cached.genres[2] ~= "" and cached.genres[2]:lower() ~= genre:lower() then
                subgenre = cached.genres[2]
            end
        elseif cached and type(cached.themes) == "table" and type(cached.themes[1]) == "string" and cached.themes[1] ~= "" then
            genre = cached.themes[1]
            if type(cached.themes[2]) == "string" and cached.themes[2] ~= "" and cached.themes[2]:lower() ~= genre:lower() then
                subgenre = cached.themes[2]
            end
        end
        if not genre then
            local m = M.parseBookMeta(b.path, false)
            local themes = m.themes or {}
            if type(m.genres) == "table" and type(m.genres[1]) == "string" and m.genres[1] ~= "" then
                genre = m.genres[1]
                if type(m.genres[2]) == "string" and m.genres[2] ~= "" and m.genres[2]:lower() ~= genre:lower() then
                    subgenre = m.genres[2]
                end
            else
                local canonical = M.classifyCanonicalGenre(themes)
                local t4 = (type(themes[4]) == "string" and themes[4] ~= "") and themes[4] or nil
                local t1 = (type(themes[1]) == "string" and themes[1] ~= "") and themes[1] or nil
                genre = canonical or t4 or t1 or "Uncategorized"
                if type(themes[5]) == "string" and themes[5] ~= "" and themes[5]:lower() ~= genre:lower() then
                    if (not canonical and t4) or (canonical and t4 and t4:lower() == canonical:lower()) then
                        subgenre = themes[5]
                    end
                end
            end
        end
        -- Normalize BISAC paths like "FICTION / Fantasy / Epic" -> genre="Fantasy", subgenre="Epic"
        if type(genre) == "string" and genre:find("/") then
            local parts = {}
            for seg in genre:gmatch("[^/]+") do
                table.insert(parts, seg:match("^%s*(.-)%s*$"))
            end
            genre = parts[2] or parts[1] or genre
            if (not subgenre) and parts[3] and parts[3] ~= "" and parts[3]:lower() ~= genre:lower() then
                subgenre = parts[3]
            end
        end
        if not buckets[genre] then
            buckets[genre] = { label = genre, books = {}, subgenres = {}, _sub_map = {} }
        end
        table.insert(buckets[genre].books, b)
        local sg_key = (subgenre and subgenre ~= "") and subgenre or "__none__"
        if not buckets[genre]._sub_map[sg_key] then
            buckets[genre]._sub_map[sg_key] = {}
        end
        table.insert(buckets[genre]._sub_map[sg_key], b)
    end

    local genres = {}
    for _, g in pairs(buckets) do
        -- Build automatic Sub-Genres only when a genre has >= 6 books and >= 2 real sub-genres (each >= 2 books)
        if #g.books >= 6 then
            local real_subs = {}
            local other_books = {}
            for sg_name, sg_books in pairs(g._sub_map) do
                if sg_name ~= "__none__" and #sg_books >= 2 then
                    table.insert(real_subs, {
                        label = sg_name,
                        full_label = g.label .. " · " .. sg_name,
                        books = sg_books,
                    })
                else
                    for _, ob in ipairs(sg_books) do
                        table.insert(other_books, ob)
                    end
                end
            end
            if #real_subs >= 2 then
                table.sort(real_subs, function(a, b) return a.label:lower() < b.label:lower() end)
                if #other_books > 0 then
                    table.insert(real_subs, {
                        label = "General",
                        full_label = g.label .. " · General",
                        books = other_books,
                    })
                end
                g.subgenres = real_subs
            end
        end
        g._sub_map = nil
        table.insert(genres, g)
    end
    -- Put largest real genres first, and pin "Uncategorized" to the end
    table.sort(genres, function(a, b)
        local au = (a.label == "Uncategorized")
        local bu = (b.label == "Uncategorized")
        if au ~= bu then return not au end
        if #a.books ~= #b.books then return #a.books > #b.books end
        return a.label:lower() < b.label:lower()
    end)
    return genres
end

-- Return sorted list of KOReader collection names containing this book (shared with SimpleUI & Bookshelf).
function M.getCollectionsForBook(filepath)
    local out = {}
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection or type(ReadCollection.coll) ~= "table" then
        return out
    end
    local norm = Store.normalizePath(filepath)
    for coll_name, items in pairs(ReadCollection.coll) do
        if type(items) == "table" and (items[filepath] or (norm and items[norm])) then
            table.insert(out, coll_name)
        end
    end
    table.sort(out, function(a, b) return a:lower() < b:lower() end)
    return out
end

-- Auto-import KOReader Collections (shared by SimpleUI, Bookshelf, and native KOReader).
function M.scanCollections()
    local genres = {}
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection or type(ReadCollection.coll) ~= "table" then
        return genres
    end
    for coll_name, items in pairs(ReadCollection.coll) do
        if type(items) == "table" then
            local books = {}
            for filepath, entry in pairs(items) do
                if type(filepath) == "string" and Store.isSupportedBook(filepath)
                        and lfs.attributes(filepath, "mode") == "file" then
                    local name = filepath:match("([^/]+)$") or filepath
                    table.insert(books, {
                        name = name,
                        path = filepath,
                        order = (type(entry) == "table" and tonumber(entry.order)) or 999999,
                    })
                end
            end
            table.sort(books, function(a, b)
                if a.order ~= b.order then return a.order < b.order end
                return a.name:lower() < b.name:lower()
            end)
            books = M.filterBooks(books)
            if #books > 0 then
                table.insert(genres, {
                    label = coll_name,
                    books = books,
                    subgenres = {},
                })
            end
        end
    end
    -- Pin "favorites" first (matching SimpleUI / KOReader convention), then sort A-Z
    table.sort(genres, function(a, b)
        local af = (a.label:lower() == "favorites")
        local bf = (b.label:lower() == "favorites")
        if af ~= bf then return af end
        return a.label:lower() < b.label:lower()
    end)
    return genres
end

function M.groupByLength(all_books)
    local order = { "Quick (<200p)", "Medium (200–450p)", "Long (450–700p)", "Epic (700p+)" }
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local key = meta.length_bucket or "Medium (200–450p)"
        if not buckets[key] then buckets[key] = { label = key, books = {} } end
        table.insert(buckets[key].books, b)
    end
    local groups = {}
    for _, k in ipairs(order) do
        if buckets[k] and #buckets[k].books > 0 then table.insert(groups, buckets[k]) end
    end
    return groups
end

function M.groupByEffort(all_books)
    local labels = {
        ["1"] = "1/5 · Breezy & Quick",
        ["2"] = "2/5 · Easy & Light",
        ["3"] = "3/5 · Moderate Effort",
        ["4"] = "4/5 · Heavy & Layered",
        ["5"] = "5/5 · Academic & Dense",
    }
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local score = (type(meta.effort) == "string" and meta.effort:match("^(%d)/5")) or "0"
        local label = labels[score] or "Needs Sync"
        if not buckets[score] then buckets[score] = { label = label, books = {} } end
        table.insert(buckets[score].books, b)
    end
    local groups = {}
    for _, k in ipairs({ "1", "2", "3", "4", "5", "0" }) do
        if buckets[k] and #buckets[k].books > 0 then table.insert(groups, buckets[k]) end
    end
    return groups
end

function M.groupByPace(all_books)
    local order = { "Fast Pace", "Medium-Fast Pace", "Steady Pace", "Slow-Burn" }
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local p = M.normalizePace(meta.pacing) or "Needs Sync"
        if not buckets[p] then buckets[p] = { label = p, books = {} } end
        table.insert(buckets[p].books, b)
    end
    local groups = {}
    local used = {}
    for _, p in ipairs(order) do
        if buckets[p] and #buckets[p].books > 0 then
            table.insert(groups, buckets[p])
            used[p] = true
        end
    end
    for p, g in pairs(buckets) do
        if not used[p] and #g.books > 0 then table.insert(groups, g) end
    end
    return groups
end

local CANONICAL_MOOD_RULES = {
    { "Funny & Witty",        { "funny", "witty", "humorous", "humor", "satir", "snarky", "banter", "playful", "lighthearted", "comic", "wry", "quirky", "parody", "sarcas" } },
    { "Cozy & Uplifting",     { "cozy", "hopeful", "hopepunk", "uplifting", "heartwarming", "gentle", "comforting", "relaxing", "calm", "inspiring", "whimsical", "found family", "reassuring", "warm" } },
    { "Tense & Gripping",     { "tense", "gripping", "suspense", "high%-stakes", "thriller", "page%-turner", "ticking clock", "white%-knuckle", "urgent", "nail%-biting", "cat%-and%-mouse", "high%-wire", "fast%-paced", "relentless", "action" } },
    { "Dark & Gritty",        { "dark", "gritty", "brutal", "chilling", "unsettling", "bleak", "macabre", "cynical", "harrowing", "infuriating", "noir", "crime", "tragic", "sad" } },
    { "Atmospheric & Eerie",  { "atmospheric", "eerie", "scary", "creepy", "gothic", "claustrophobic", "dread", "haunted", "ghost", "supernatural", "horror", "occult", "mysterious", "mystery", "whodunit" } },
    { "Adventurous & Epic",   { "adventurous", "adventure", "swashbuckling", "sweeping", "epic", "journey", "survival", "maritime", "expedition", "mythic", "worldbuilding", "space opera", "steampunk" } },
    { "Thought-Provoking",    { "reflective", "philosophical", "thought%-provoking", "challenging", "idea%-heavy", "big ideas", "cerebral", "analytical", "political", "dystopian", "kafkaesque", "surveillance", "critical" } },
    { "Mind-Bending & Clever",{ "mind%-bending", "clever", "twisty", "puzzle", "scheming", "intrigue", "espionage", "spy", "cyber", "tech%-savvy", "linguistic", "bio%-magic" } },
    { "Emotional & Character",{ "emotional", "character%-driven", "bittersweet", "friendship", "redemption", "nostalgic", "melancholic", "honest", "candid", "human", "family", "heartbreaking", "firsthand" } },
    { "Investigative & True", { "informative", "investigative", "forensic", "reported", "journalism", "true crime", "insider", "practical", "structured", "authoritative", "meticulous", "technical", "history" } },
}

-- Deterministically map Tier 1/2/3 tags (Hardcover 16 moods, AI vibes, EPUB subjects) to ~10 canonical moods (no AI needed).
function M.classifyCanonicalMood(meta)
    if type(meta) ~= "table" then return nil end
    local parts = {}
    if type(meta.themes) == "table" then
        for _, t in ipairs(meta.themes) do
            if type(t) == "string" and t ~= "" then table.insert(parts, t:lower()) end
        end
    end
    if type(meta.mood) == "string" and meta.mood ~= "" then
        table.insert(parts, meta.mood:lower())
    end
    if #parts == 0 then return nil end
    local joined = table.concat(parts, " | ")
    for _, rule in ipairs(CANONICAL_MOOD_RULES) do
        local canonical, patterns = rule[1], rule[2]
        for _, pat in ipairs(patterns) do
            if joined:find(pat) then
                return canonical
            end
        end
    end
    return nil
end

function M.groupByMoodTags(all_books)
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local tag = M.classifyCanonicalMood(meta) or "Other Moods"
        if not buckets[tag] then
            buckets[tag] = { label = tag, books = {} }
        end
        table.insert(buckets[tag].books, b)
    end
    local groups = {}
    for _, g in pairs(buckets) do
        table.insert(groups, g)
    end
    table.sort(groups, function(a, b)
        local ao = (a.label == "Other Moods")
        local bo = (b.label == "Other Moods")
        if ao ~= bo then return not ao end
        if #a.books ~= #b.books then return #a.books > #b.books end
        return a.label:lower() < b.label:lower()
    end)
    return groups
end

function M.normalizeAuthorName(raw)
    if type(raw) ~= "string" then return "Unknown Author" end
    local s = raw:gsub("[\r\n].*$", "")
    s = s:gsub("[%s;,%.]+$", ""):gsub("^%s+", "")
    if s == "" then return "Unknown Author" end
    -- Flip "Last, First" -> "First Last" when there is a single comma and no co-author separator
    if not s:lower():find(" and ", 1, true) and not s:find("&", 1, true) then
        local last, first = s:match("^([^,]+),%s*([^,]+)$")
        if last and first and first ~= "" and last ~= "" then
            s = first .. " " .. last
        end
    end
    return s
end

function M.groupByAuthor(all_books)
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local author = M.normalizeAuthorName(meta.authors)
        local key = author:lower()
        if not buckets[key] then
            buckets[key] = {
                label = author,
                books = {},
                _titles = {},
                _read_count = 0,
                _max_pct = 0,
                _genre = nil,
            }
        end
        local g = buckets[key]
        table.insert(g.books, b)
        local title = meta.title or b.name:gsub("%.[^%.]+$", "")
        if #g._titles < 2 then
            table.insert(g._titles, title)
        end
        if meta.is_finished then
            g._read_count = g._read_count + 1
        elseif meta.percent_finished and meta.percent_finished > g._max_pct then
            g._max_pct = meta.percent_finished
        end
        if not g._genre then
            local g_list = meta.genres
            if type(g_list) == "table" and g_list[1] and g_list[1] ~= "" then
                g._genre = g_list[1]
            else
                local canonical = M.classifyCanonicalGenre(meta.themes)
                if canonical then g._genre = canonical end
            end
        end
    end

    local groups = {}
    for _, g in pairs(buckets) do
        local n = #g.books
        local titles_str = table.concat(g._titles, " · ")
        if n > 2 then
            titles_str = titles_str .. string.format(" +%d more", n - 2)
        end
        local status_str
        local is_active_status = false
        if g._read_count == n then
            status_str = "✓ Read"
            is_active_status = true
        elseif g._read_count > 0 then
            status_str = string.format("%d/%d read", g._read_count, n)
            is_active_status = true
        elseif g._max_pct > 0 then
            status_str = string.format("Reading · %d%%", math.floor(g._max_pct + 0.5))
            is_active_status = true
        else
            status_str = "Unread"
        end
        local ch = g.label:sub(1, 1):upper()
        if not ch:match("^[A-Z]$") then ch = "#" end

        g.titles_summary = titles_str
        g.status_summary = status_str
        g.is_active_status = is_active_status
        g.genre_summary = g._genre
        g.first_letter = ch
        g.subtitle = (n == 1) and titles_str or string.format("%d books", n)
        g._titles = nil
        g._read_count = nil
        g._max_pct = nil
        g._genre = nil
        table.insert(groups, g)
    end
    table.sort(groups, function(a, b) return a.label:lower() < b.label:lower() end)
    return groups
end

function M.searchBooks(all_books, query)
    if not query or query == "" then return {} end
    local q = query:lower():match("^%s*(.-)%s*$")
    if q == "" then return {} end
    local matches = {}
    for _, b in ipairs(all_books) do
        local m = M.parseBookMeta(b.path, false)
        local hay_parts = {
            b.name or "",
            m.title or "",
            m.authors or "",
            m.series or "",
            m.subseries or "",
            m.pacing or "",
            m.mood or "",
        }
        if type(m.genres) == "table" then
            for _, g in ipairs(m.genres) do table.insert(hay_parts, tostring(g)) end
        end
        if type(m.themes) == "table" then
            for _, t in ipairs(m.themes) do table.insert(hay_parts, tostring(t)) end
        end
        local hay = table.concat(hay_parts, " "):lower()
        if hay:find(q, 1, true) then
            table.insert(matches, b)
        end
    end
    return matches
end

local function formatSeriesRange(books, meta_map, use_sub_idx)
    local min_i, max_i, read_cnt = nil, nil, 0
    for _, b in ipairs(books) do
        local mb = meta_map[b.path]
        if mb then
            if mb.is_finished then read_cnt = read_cnt + 1 end
            local idx = use_sub_idx and mb.sub_idx or mb.idx
            if idx and idx < 9999 then
                if not min_i or idx < min_i then min_i = idx end
                if not max_i or idx > max_i then max_i = idx end
            end
        end
    end
    local parts = { string.format("%d %s", #books, #books == 1 and "book" or "books") }
    if min_i and max_i then
        local lo, hi = formatIndexNum(min_i) or tostring(min_i), formatIndexNum(max_i) or tostring(max_i)
        table.insert(parts, min_i == max_i and ("#" .. lo) or ("#" .. lo .. "–#" .. hi))
    end
    if read_cnt > 0 then
        table.insert(parts, string.format("%d read", read_cnt))
    end
    return table.concat(parts, " · ")
end

function M.groupBySeries(all_books)
    local mode = Store.getSeriesMode()
    local buckets = {}
    local standalone = {}
    for _, b in ipairs(all_books) do
        local m = M.parseBookMeta(b.path, false)
        local sname = (m.series and m.series ~= "") and m.series:match("^%s*(.-)%s*$") or nil
        local subname = (m.subseries and m.subseries ~= "") and m.subseries:match("^%s*(.-)%s*$") or nil
        if sname and sname ~= "" then
            local bucket_label = sname
            local use_sub_sort = false
            if mode == "subseries" and subname and subname:lower() ~= sname:lower() then
                bucket_label = sname .. " · " .. subname
                use_sub_sort = true
            end
            local key = bucket_label:lower()
            if not buckets[key] then
                buckets[key] = { label = bucket_label, books = {}, _meta = {}, _subs = {}, _use_sub_sort = use_sub_sort }
            end
            table.insert(buckets[key].books, b)
            buckets[key]._meta[b.path] = {
                idx = tonumber(m.series_index) or 9999,
                sub_idx = tonumber(m.subseries_index) or tonumber(m.series_index) or 9999,
                subseries = subname,
                title = (m.title or b.name or ""):lower(),
                is_finished = m.is_finished == true,
            }
            if mode == "nested" then
                local sk = (subname and subname:lower() ~= sname:lower()) and subname or "__standalone__"
                if not buckets[key]._subs[sk] then buckets[key]._subs[sk] = {} end
                table.insert(buckets[key]._subs[sk], b)
            end
        else
            table.insert(standalone, b)
        end
    end

    local groups = {}
    for _, g in pairs(buckets) do
        table.sort(g.books, function(a, b)
            local ma, mb = g._meta[a.path], g._meta[b.path]
            local ia = g._use_sub_sort and ma.sub_idx or ma.idx
            local ib = g._use_sub_sort and mb.sub_idx or mb.idx
            if ia ~= ib then return ia < ib end
            return ma.title < mb.title
        end)

        g.subtitle = formatSeriesRange(g.books, g._meta, g._use_sub_sort)

        if mode == "nested" then
            local real_sub_names = {}
            for sk in pairs(g._subs) do
                if sk ~= "__standalone__" then
                    table.insert(real_sub_names, sk)
                end
            end
            local has_standalone = g._subs["__standalone__"] and #g._subs["__standalone__"] > 0
            -- Build nested sub-series grid when there are >= 2 arcs OR >= 1 arc + standalones
            if #real_sub_names >= 2 or (#real_sub_names >= 1 and has_standalone) then
                table.sort(real_sub_names, function(a, b) return a:lower() < b:lower() end)
                local sub_entries = {
                    {
                        label = "All " .. g.label,
                        full_label = g.label .. " (Publication Order)",
                        subtitle = formatSeriesRange(g.books, g._meta, false),
                        books = g.books,
                    },
                }
                for _, sname in ipairs(real_sub_names) do
                    local sbooks = g._subs[sname]
                    table.sort(sbooks, function(a, b)
                        local ma, mb = g._meta[a.path], g._meta[b.path]
                        if ma.sub_idx ~= mb.sub_idx then return ma.sub_idx < mb.sub_idx end
                        return ma.title < mb.title
                    end)
                    table.insert(sub_entries, {
                        label = sname,
                        full_label = g.label .. " · " .. sname,
                        subtitle = formatSeriesRange(sbooks, g._meta, true),
                        books = sbooks,
                    })
                end
                if has_standalone then
                    local st_books = g._subs["__standalone__"]
                    table.sort(st_books, function(a, b)
                        local ma, mb = g._meta[a.path], g._meta[b.path]
                        if ma.idx ~= mb.idx then return ma.idx < mb.idx end
                        return ma.title < mb.title
                    end)
                    table.insert(sub_entries, {
                        label = "Standalone",
                        full_label = g.label .. " · Standalone",
                        subtitle = formatSeriesRange(st_books, g._meta, false),
                        books = st_books,
                    })
                end
                g.subgenres = sub_entries
                g.subtitle = string.format("%d %s · %d %s",
                    #g.books, #g.books == 1 and "book" or "books",
                    #real_sub_names, #real_sub_names == 1 and "sub-series" or "sub-series")
            end
        end

        g._meta = nil
        g._subs = nil
        g._use_sub_sort = nil
        table.insert(groups, g)
    end
    table.sort(groups, function(a, b)
        if #a.books ~= #b.books then return #a.books > #b.books end
        return a.label:lower() < b.label:lower()
    end)
    if #standalone > 0 then
        table.insert(groups, {
            label = "Standalone Books",
            books = standalone,
            subtitle = string.format("%d %s", #standalone, #standalone == 1 and "book" or "books"),
        })
    end
    return groups
end

function M.getBooksInSeries(root, series_name)
    if not series_name or series_name == "" then return {} end
    local target = series_name:match("^%s*(.-)%s*$"):lower()
    local all_books = M.getLibraryBooks(root)
    local out = {}
    local meta_map = {}
    for _, b in ipairs(all_books) do
        local m = M.parseBookMeta(b.path, false)
        local sname = (m.series and m.series ~= "") and m.series:match("^%s*(.-)%s*$"):lower() or nil
        if sname == target then
            table.insert(out, b)
            meta_map[b.path] = {
                idx = tonumber(m.series_index) or 9999,
                title = (m.title or b.name or ""):lower(),
            }
        end
    end
    table.sort(out, function(a, b)
        local ma, mb = meta_map[a.path], meta_map[b.path]
        if ma.idx ~= mb.idx then return ma.idx < mb.idx end
        return ma.title < mb.title
    end)
    return out
end

function M.getBookCanonicalGenre(meta)
    if type(meta) ~= "table" then return nil end
    if type(meta.genres) == "table" and meta.genres[1] and meta.genres[1] ~= "" then
        return meta.genres[1]
    end
    return M.classifyCanonicalGenre(meta.themes)
end

function M.getAvailableGenres(all_books)
    local seen = {}
    local list = {}
    for _, b in ipairs(all_books or {}) do
        local m = M.parseBookMeta(b.path, false)
        local g = M.getBookCanonicalGenre(m)
        if g and g ~= "" and not seen[g:lower()] then
            seen[g:lower()] = true
            table.insert(list, g)
        end
    end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    return list
end

function M.filterBooksByCriteria(all_books, criteria)
    criteria = criteria or {}
    local out = {}
    for _, b in ipairs(all_books or {}) do
        local m = M.parseBookMeta(b.path, false)
        local keep = true

        -- 1. Status filter
        local st = criteria.status or "unread"
        local rstat = m.reading_status or (m.is_finished and "finished" or ((m.percent_finished and m.percent_finished > 0) and "reading" or "unread"))
        if st == "unread" then
            if rstat == "finished" or rstat == "abandoned" then keep = false end
        elseif st == "reading" then
            if rstat ~= "reading" then keep = false end
        elseif st == "finished" then
            if rstat ~= "finished" then keep = false end
        elseif st == "on_hold" then
            if rstat ~= "on_hold" and rstat ~= "abandoned" then keep = false end
        end

        -- 2. Genre filter
        if keep and criteria.genre and criteria.genre ~= "any" then
            local g = M.getBookCanonicalGenre(m)
            if not g or g:lower() ~= criteria.genre:lower() then
                keep = false
            end
        end

        -- 3. Effort filter
        if keep and criteria.effort and criteria.effort ~= "any" then
            local score = type(m.effort) == "string" and tonumber(m.effort:match("(%d)/5")) or nil
            if not score then
                keep = false
            elseif criteria.effort == "easy" and score > 2 then
                keep = false
            elseif criteria.effort == "medium" and score ~= 3 then
                keep = false
            elseif criteria.effort == "dense" and score < 4 then
                keep = false
            end
        end

        -- 4. Pace filter
        if keep and criteria.pace and criteria.pace ~= "any" then
            if not m.pacing or m.pacing ~= criteria.pace then
                keep = false
            end
        end

        -- 5. Length filter
        if keep and criteria.length and criteria.length ~= "any" then
            if not m.length_bucket or m.length_bucket ~= criteria.length then
                keep = false
            end
        end

        if keep then
            table.insert(out, b)
        end
    end
    return out
end

function M.sortBooks(books, sort_mode)
    local out = {}
    for _, b in ipairs(books or {}) do
        table.insert(out, b)
    end
    if not sort_mode or sort_mode == "default" or #out <= 1 then
        return out
    end
    local meta_map = {}
    for _, b in ipairs(out) do
        local m = M.parseBookMeta(b.path, false)
        local score = type(m.effort) == "string" and tonumber(m.effort:match("(%d)/5")) or 99
        local pages = tonumber(m.pages) or estimatePagesFromFile(b.path) or 9999
        local pct = m.is_finished and 100 or (tonumber(m.percent_finished) or 0)
        meta_map[b.path] = {
            title = (m.title or b.name or ""):lower(),
            author = M.normalizeAuthorName(m.authors):lower(),
            pages = pages,
            effort = score,
            pct = pct,
        }
    end
    table.sort(out, function(a, b)
        local ma, mb = meta_map[a.path], meta_map[b.path]
        if sort_mode == "title" then
            return ma.title < mb.title
        elseif sort_mode == "author" then
            if ma.author ~= mb.author then return ma.author < mb.author end
            return ma.title < mb.title
        elseif sort_mode == "length" then
            if ma.pages ~= mb.pages then return ma.pages < mb.pages end
            return ma.title < mb.title
        elseif sort_mode == "effort" then
            if ma.effort ~= mb.effort then return ma.effort < mb.effort end
            return ma.title < mb.title
        elseif sort_mode == "progress" then
            if ma.pct ~= mb.pct then return ma.pct > mb.pct end
            return ma.title < mb.title
        end
        return ma.title < mb.title
    end)
    return out
end

return M
