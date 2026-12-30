-- bg_meta.lua — Book metadata extraction, session index cache, Tier 1/2/3 formatting, and dynamic grouping.

local lfs = require("libs/libkoreader-lfs")
local Store = require("bg_store")

local M = {}

local COVER_SPECS = { max_cover_w = 400, max_cover_h = 600 }
local _books_cache = {}
local _meta_cache = {}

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
    if not str or str == "" then return "" end
    return (str:gsub("&[#%w]+;", function(ent)
        return HTML_ENTITIES[ent] or ent
    end))
end

function M.invalidateCache()
    _books_cache = {}
    _meta_cache = {}
end

function M.getBookInfo(filepath, get_cover)
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok_bim or not BookInfoManager then return nil end

    local info = BookInfoManager:getBookInfo(filepath, get_cover and true or false)
    if not info or (get_cover and not info.cover_fetched) then
        pcall(function() BookInfoManager:extractBookInfo(filepath, COVER_SPECS) end)
        info = BookInfoManager:getBookInfo(filepath, get_cover and true or false)
    end
    return info
end

function M.getBookInfoWithCover(filepath)
    return M.getBookInfo(filepath, true)
end

function M.normalizePace(raw)
    if not raw or raw == "" then return nil end
    local l = raw:lower()
    if l:match("medium%-fast") or l:match("moderate%-fast") or l:match("med%-fast") then
        return "Medium-Fast Pace"
    elseif l:match("fast") or l:match("quick") or l:match("brisk") or l:match("relentless") then
        return "Fast Pace"
    elseif l:match("slow") or l:match("gentle") or l:match("leisure") or l:match("unhurried") then
        return "Slow-Burn"
    elseif l:match("steady") or l:match("medium") or l:match("moderate") or l:match("even") then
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
        return "Standard (200–450p)", "Standard Read"
    end
    local hrs = math.max(1, math.floor((p / 55) * 2 + 0.5) / 2)
    local hrs_str = (hrs == math.floor(hrs)) and string.format("~%d hrs", hrs) or string.format("~%.1f hrs", hrs)
    local prefix = is_est and "Est. " or ""
    if p < 200 then
        return "Quick (<200p)", "Quick Read (" .. prefix .. hrs_str .. ")"
    elseif p < 450 then
        return "Standard (200–450p)", "Standard (" .. prefix .. hrs_str .. ")"
    elseif p < 700 then
        return "Long (450–700p)", "Long Read (" .. prefix .. hrs_str .. ")"
    else
        return "Epic (700p+)", "Epic (" .. prefix .. hrs_str .. ")"
    end
end

-- Check reading status from KOReader's sidecar metadata (if opened).
function M.isBookFinished(filepath)
    local ok_ds, DocSettings = pcall(require, "docsettings")
    if not ok_ds or not DocSettings or not DocSettings:hasSidecarFile(filepath) then
        return false
    end
    local ok, ds = pcall(DocSettings.open, DocSettings, filepath)
    if not ok or not ds then return false end
    local summary = ds:readSetting("summary")
    local pct = tonumber(ds:readSetting("percent_finished")) or 0
    if (type(summary) == "table" and summary.status == "complete") or pct >= 0.99 then
        return true
    end
    return false
end

function M.parseBookMeta(filepath, with_cover)
    if not with_cover and _meta_cache[filepath] then
        return _meta_cache[filepath]
    end

    local info = M.getBookInfo(filepath, with_cover)
    local cached = Store.getCachedEnrichment(filepath)

    local pacing, effort
    local themes = {}
    if info and info.keywords and info.keywords ~= "" then
        for line in info.keywords:gmatch("[^\r\n]+") do
            local t = line:match("^%s*(.-)%s*$")
            if t ~= "" then
                if t:match("^Pace:%s*") then
                    pacing = M.normalizePace(t:gsub("^Pace:%s*", ""))
                elseif t:match("^Effort to Read:%s*") then
                    effort = t:gsub("^Effort to Read:%s*", "")
                elseif t:match("^Readability:%s*") then
                    effort = t:gsub("^Readability:%s*", "")
                elseif t:match("^Diff:%s*") then
                    effort = t:gsub("^Diff:%s*", "")
                else
                    table.insert(themes, t)
                end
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

    -- Overlay on-device Wi-Fi enrichment cache if present
    local pages = info and info.pages or nil
    local rating = nil
    if type(cached) == "table" then
        if cached.pacing then pacing = M.normalizePace(cached.pacing) end
        if cached.effort then effort = cached.effort end
        if cached.mood then mood = cached.mood end
        if cached.pages then pages = cached.pages end
        if cached.rating then rating = cached.rating end
        if type(cached.themes) == "table" and #cached.themes > 0 then
            themes = cached.themes
        end
    end

    local len_bucket, len_label = M.getLengthBucket(pages, filepath)

    local result = {
        title = info and info.title or nil,
        authors = info and info.authors or nil,
        series = info and info.series or nil,
        series_index = info and info.series_index or nil,
        cover_bb = with_cover and info and info.cover_bb or nil,
        cover_w = with_cover and info and info.cover_w or nil,
        cover_h = with_cover and info and info.cover_h or nil,
        pacing = pacing,
        effort = effort,
        themes = themes,
        mood = mood,
        raw_blurb = raw_blurb,
        pages = pages,
        rating = rating,
        length_bucket = len_bucket,
        length_label = len_label,
        is_finished = M.isBookFinished(filepath),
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

function M.formatSeriesBadge(meta)
    if not meta or not meta.series or meta.series == "" then return nil end
    if meta.series_index and tostring(meta.series_index) ~= "" then
        return meta.series .. " #" .. tostring(meta.series_index)
    end
    return meta.series
end

function M.formatCardLines(meta, tier)
    local themes = meta.themes or {}
    local t3 = {}
    for i = 1, math.min(3, #themes) do table.insert(t3, themes[i]) end
    local genre_tags = {}
    for i = 4, math.min(5, #themes) do table.insert(genre_tags, themes[i]) end

    if tier == "tier1" then
        -- Zero-Setup: Reading Time / Length + Pages/Rating + Clean deduplicated topics + cleaned blurb
        local specs = {}
        if meta.length_label then table.insert(specs, meta.length_label) end
        if meta.pages then table.insert(specs, tostring(meta.pages) .. "p") end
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
        -- Hardcover Community Mode: Community Pace + Length/Pages/Rating + Genres + Moods
        local specs = {}
        if meta.pacing then table.insert(specs, meta.pacing) end
        if meta.length_label then table.insert(specs, meta.length_label) end
        if meta.rating then table.insert(specs, string.format("%.1f★", meta.rating)) end
        local genre_line = #genre_tags > 0 and ("Genres: " .. table.concat(genre_tags, " · ")) or ""
        local moods_line = #t3 > 0 and ("Community Moods: " .. table.concat(t3, " · ")) or ""
        return table.concat(specs, "  ·  "), genre_line, moods_line

    else
        -- Tier 3 (Full BookGauge): Pace + Effort to Read (1/5-5/5) + Pages + Themes + Full Plain-English Mood
        local specs = {}
        if meta.pacing then table.insert(specs, meta.pacing) end
        if meta.effort then table.insert(specs, "Effort to Read: " .. meta.effort) end
        if not meta.pacing and not meta.effort then
            if meta.length_label then table.insert(specs, meta.length_label) end
            if meta.pages then table.insert(specs, tostring(meta.pages) .. "p") end
            if meta.rating then table.insert(specs, string.format("%.1f★", meta.rating)) end
        elseif meta.pages then
            table.insert(specs, tostring(meta.pages) .. "p")
        end
        local body = meta.mood or ""
        if body == "" and not meta.pacing and not meta.effort then
            body = "Basic metadata only — configure Hardcover or an AI key & sync over Wi-Fi for Pace, Effort & Mood."
        end
        return table.concat(specs, "  ·  "), table.concat(t3, " · "), body
    end
end

function M.collectBooks(dir)
    local books = {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return books end
    for entry in iter, obj do
        if entry ~= "." and entry ~= ".." and not entry:match("^%.") then
            local full = dir .. "/" .. entry
            local mode = lfs.attributes(full, "mode")
            if mode == "file" and Store.isSupportedBook(entry) then
                table.insert(books, { name = entry, path = full })
            elseif mode == "directory" and not entry:match("%.sdr$") then
                for _, sub_book in ipairs(M.collectBooks(full)) do
                    table.insert(books, sub_book)
                end
            end
        end
    end
    table.sort(books, function(a, b) return a.name:lower() < b.name:lower() end)
    return books
end

function M.getLibraryBooks(root, force_rescan)
    if force_rescan or not _books_cache[root] then
        _books_cache[root] = M.collectBooks(root)
    end
    local all = _books_cache[root]
    if not Store.isHideFinished() then
        return all
    end
    local unread = {}
    for _, b in ipairs(all) do
        local m = M.parseBookMeta(b.path, false)
        if not m.is_finished then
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
        if not m.is_finished then table.insert(out, b) end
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
            if lfs.attributes(g_path, "mode") == "directory" then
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
        elseif cached and type(cached.genres) == "table" and cached.genres[1] and cached.genres[1] ~= "" then
            genre = cached.genres[1]
            if cached.genres[2] and cached.genres[2] ~= "" and cached.genres[2]:lower() ~= genre:lower() then
                subgenre = cached.genres[2]
            end
        elseif cached and type(cached.themes) == "table" and cached.themes[1] and cached.themes[1] ~= "" then
            genre = cached.themes[1]
            if cached.themes[2] and cached.themes[2] ~= "" and cached.themes[2]:lower() ~= genre:lower() then
                subgenre = cached.themes[2]
            end
        end
        if not genre then
            local m = M.parseBookMeta(b.path, false)
            local themes = m.themes or {}
            genre = themes[4] or themes[1] or "Uncategorized"
            if themes[5] and themes[5] ~= "" and themes[5]:lower() ~= genre:lower() then
                subgenre = themes[5]
            end
        end
        -- Normalize BISAC paths like "FICTION / Fantasy / Epic" -> genre="Fantasy", subgenre="Epic"
        if genre:find("/") then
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
    local order = { "Quick (<200p)", "Standard (200–450p)", "Long (450–700p)", "Epic (700p+)" }
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local key = meta.length_bucket or "Standard (200–450p)"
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
        local score = meta.effort and meta.effort:match("^(%d)/5") or "0"
        local label = labels[score] or "Other"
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
        local p = M.normalizePace(meta.pacing) or "Other"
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

function M.groupByMoodTags(all_books)
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local tag = (meta.themes and meta.themes[1]) or "General"
        if not buckets[tag] then buckets[tag] = { label = tag, books = {} } end
        table.insert(buckets[tag].books, b)
    end
    local groups = {}
    for _, g in pairs(buckets) do table.insert(groups, g) end
    table.sort(groups, function(a, b)
        if #a.books ~= #b.books then return #a.books > #b.books end
        return a.label:lower() < b.label:lower()
    end)
    return groups
end

function M.groupByAuthor(all_books)
    local buckets = {}
    for _, b in ipairs(all_books) do
        local meta = M.parseBookMeta(b.path, false)
        local author = (meta.authors and meta.authors ~= "" and meta.authors) or "Unknown Author"
        author = author:gsub("[\r\n].*$", "")
        if not buckets[author] then buckets[author] = { label = author, books = {} } end
        table.insert(buckets[author].books, b)
    end
    local groups = {}
    for _, g in pairs(buckets) do table.insert(groups, g) end
    table.sort(groups, function(a, b) return a.label:lower() < b.label:lower() end)
    return groups
end

function M.groupBySeries(all_books)
    local buckets = {}
    local standalone = {}
    for _, b in ipairs(all_books) do
        local m = M.parseBookMeta(b.path, false)
        local sname = (m.series and m.series ~= "") and m.series:match("^%s*(.-)%s*$") or nil
        if sname and sname ~= "" then
            local key = sname:lower()
            if not buckets[key] then
                buckets[key] = { label = sname, books = {}, _meta = {} }
            end
            table.insert(buckets[key].books, b)
            buckets[key]._meta[b.path] = {
                idx = tonumber(m.series_index) or 9999,
                title = (m.title or b.name or ""):lower(),
                is_finished = m.is_finished == true,
            }
        else
            table.insert(standalone, b)
        end
    end

    local groups = {}
    for _, g in pairs(buckets) do
        table.sort(g.books, function(a, b)
            local ma, mb = g._meta[a.path], g._meta[b.path]
            if ma.idx ~= mb.idx then return ma.idx < mb.idx end
            return ma.title < mb.title
        end)
        local min_i, max_i, read_cnt = nil, nil, 0
        for _, b in ipairs(g.books) do
            local mb = g._meta[b.path]
            if mb.is_finished then read_cnt = read_cnt + 1 end
            if mb.idx < 9999 then
                if not min_i or mb.idx < min_i then min_i = mb.idx end
                if not max_i or mb.idx > max_i then max_i = mb.idx end
            end
        end
        local parts = { string.format("%d %s", #g.books, #g.books == 1 and "book" or "books") }
        if min_i and max_i then
            table.insert(parts, min_i == max_i and ("#" .. tostring(min_i)) or ("#" .. tostring(min_i) .. "–#" .. tostring(max_i)))
        end
        if read_cnt > 0 then
            table.insert(parts, string.format("%d read", read_cnt))
        end
        g.subtitle = table.concat(parts, " · ")
        g._meta = nil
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

return M
