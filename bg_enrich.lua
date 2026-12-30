-- bg_enrich.lua — On-device Wi-Fi metadata enrichment (Open Library, Hardcover, BYO AI).
-- Stores fetched metadata in settings/bookgauge_cache.lua without modifying EPUB files.

local json = require("json")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local Store = require("bg_store")
local Meta = require("bg_meta")

local M = {}

local function urlEncode(str)
    if not str then return "" end
    return (str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function httpRequest(url, method, headers, body)
    local is_https = url:match("^https://") ~= nil
    local ok_mod, http_mod = pcall(require, is_https and "ssl.https" or "socket.http")
    if not ok_mod or not http_mod then
        return nil, "HTTP/HTTPS module unavailable"
    end

    local sink_tbl = {}
    local req = {
        url = url,
        method = method or "GET",
        headers = headers or {},
        sink = ltn12.sink.table(sink_tbl),
    }
    if body then
        req.source = ltn12.source.string(body)
        req.headers["Content-Length"] = tostring(#body)
    end

    socketutil:set_timeout(20, 30)
    local call_ok, ok, code = pcall(http_mod.request, req)
    socketutil:reset_timeout()

    if not call_ok then
        return nil, tostring(ok)
    end
    if not ok then
        return nil, tostring(code)
    end
    local resp_body = table.concat(sink_tbl)
    if tonumber(code) and (tonumber(code) < 200 or tonumber(code) >= 300) then
        return nil, "HTTP " .. tostring(code) .. ": " .. resp_body:sub(1, 160)
    end
    return resp_body, nil
end

-- Filter out noisy library-catalog (MARC) subjects from Open Library
local function filterOpenLibrarySubjects(subjects)
    if type(subjects) ~= "table" then return {} end
    local clean = {}
    local seen = {}
    for _, s in ipairs(subjects) do
        if type(s) == "string" and #s >= 3 and #s <= 32 then
            local low = s:lower()
            local skip = low:match("^franchise:") or low:match("^series:") or low:match("^award:")
                or low:match("^form:") or low:match("^genre:") or low:match("^nyt:")
                or low:match("fiction in ") or low:match("new york times") or low:match("bestseller")
                or low:match("award winner") or low:match("american literature") or low:match("english literature")
                or low == "fiction" or low == "nonfiction" or low == "non-fiction"
                or s:match("[^\x20-\x7E]") -- skip non-ASCII duplicate translations
            if not skip and not seen[low] then
                seen[low] = true
                table.insert(clean, s)
                if #clean >= 4 then break end
            end
        end
    end
    return clean
end

function M.fetchOpenLibrary(title, author)
    local q = "title=" .. urlEncode(title) .. "&limit=1&fields=title,author_name,subject,ratings_average,number_of_pages_median"
    if author and author ~= "" then
        q = q .. "&author=" .. urlEncode(author)
    end
    local body, err = httpRequest(
        "https://openlibrary.org/search.json?" .. q,
        "GET",
        { ["User-Agent"] = "BookGauge-KOReader/0.2" }
    )
    if not body then return nil, err end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" or type(data.docs) ~= "table" or not data.docs[1] then
        return nil, "No Open Library match"
    end
    local doc = data.docs[1]
    local subjects = filterOpenLibrarySubjects(doc.subject)
    local canonical = Meta.classifyCanonicalGenre(doc.subject)
    local ol_genres = {}
    if canonical then
        table.insert(ol_genres, canonical)
    elseif subjects[1] then
        table.insert(ol_genres, subjects[1])
    end
    return {
        tier = "tier1",
        pages = tonumber(doc.number_of_pages_median),
        rating = tonumber(doc.ratings_average),
        themes = subjects,
        genres = ol_genres,
        source = "openlibrary",
    }, nil
end

function M.fetchHardcover(title, author, token)
    if not token or token == "" then return nil, "Missing Hardcover token" end
    local clean_tok = token:gsub("^Bearer%s+", "")
    local query_str = title .. ((author and author ~= "") and (" " .. author) or "")
    local gql = {
        query = [[
            query SearchBook($q: String!) {
                search(query: $q, query_type: "Book", per_page: 1, page: 1) {
                    results
                }
            }
        ]],
        variables = { q = query_str },
    }
    local payload = json.encode(gql)
    local body, err = httpRequest(
        "https://api.hardcover.app/v1/graphql",
        "POST",
        {
            ["Content-Type"] = "application/json",
            ["Authorization"] = "Bearer " .. clean_tok,
        },
        payload
    )
    if not body then return nil, err end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" then return nil, "Invalid Hardcover response" end

    local hits = data.data and data.data.search and data.data.search.results and data.data.search.results.hits
    if type(hits) ~= "table" or not hits[1] or not hits[1].document then
        return nil, "No Hardcover match"
    end
    local doc = hits[1].document
    local moods = {}
    if type(doc.moods) == "table" then
        for i = 1, math.min(3, #doc.moods) do table.insert(moods, tostring(doc.moods[i])) end
    end
    local genres = {}
    if type(doc.genres) == "table" then
        for i = 1, math.min(2, #doc.genres) do table.insert(genres, tostring(doc.genres[i])) end
    end
    local themes = {}
    for _, m in ipairs(moods) do table.insert(themes, m) end
    for _, g in ipairs(genres) do table.insert(themes, g) end

    return {
        tier = "tier2",
        pages = tonumber(doc.pages),
        rating = tonumber(doc.rating),
        pacing = doc.pacing or nil,
        themes = themes,
        genres = genres,
        source = "hardcover",
    }, nil
end

local function isModelNotFoundErr(err)
    if not err then return false end
    local s = tostring(err):lower()
    if s:find("http 404", 1, true) then return true end
    if s:find("http 400", 1, true) and (s:find("model", 1, true) and (s:find("not found", 1, true) or s:find("does not exist", 1, true) or s:find("unknown", 1, true) or s:find("deprecated", 1, true))) then
        return true
    end
    return false
end

function M.fetchAI(title, author, ai_cfg)
    if not ai_cfg or not ai_cfg.api_key or ai_cfg.api_key:match("^%s*$") then
        return nil, "Missing AI API key"
    end
    local prompt = string.format(
        'For the book "%s" by %s, return ONLY valid JSON with keys: '
        .. '"genre" (1 broad genre like "Sci-Fi", "Fantasy", "Mystery & Thriller", "Non-Fiction", "History", "Classics & Literary"), '
        .. '"subgenre" (1 concise sub-genre like "Space Opera", "Tech & Silicon Valley", "Cozy Fantasy", or null), '
        .. '"pace" (one of "Fast Pace", "Medium-Fast Pace", "Steady Pace", "Slow-Burn"), '
        .. '"effort" (format "X/5 (Short Reason)", 1=easiest 5=hardest, e.g. "2/5 (Easy Page-Turner)" or "4/5 (Long & Heavy)"), '
        .. '"themes" (array of 3 concise vibe tags), '
        .. '"mood" (1 plain-English, spoiler-free sentence describing the reading feel).',
        title or "", author or "Unknown"
    )

    local prov = ((ai_cfg.provider or "gemini"):match("^%s*(.-)%s*$") or "gemini"):lower()
    local clean_key = ((ai_cfg.api_key or ""):match("^%s*(.-)%s*$") or ""):gsub("^Bearer%s+", "")
    local raw_model = type(ai_cfg.model) == "string" and ai_cfg.model:match("^%s*(.-)%s*$") or ""
    local cfg_model = (raw_model ~= "") and raw_model or nil
    local resp_text, err

    if prov == "gemini" then
        local models_to_try = cfg_model and { cfg_model } or { "gemini-4-hydrogen", "gemini-flash-lite-latest", "gemini-3.5-flash-lite" }
        local payload = json.encode({
            contents = { { parts = { { text = prompt } } } },
            generationConfig = { responseMimeType = "application/json" },
        })
        for _, model in ipairs(models_to_try) do
            local url = "https://generativelanguage.googleapis.com/v1beta/models/"
                .. model .. ":generateContent?key=" .. urlEncode(clean_key)
            local body
            body, err = httpRequest(url, "POST", { ["Content-Type"] = "application/json" }, payload)
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and parsed and parsed.candidates and parsed.candidates[1]
                        and parsed.candidates[1].content and parsed.candidates[1].content.parts
                        and parsed.candidates[1].content.parts[1] then
                    resp_text = parsed.candidates[1].content.parts[1].text
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err
            end
        end
        if not resp_text and err then return nil, err end
    elseif prov == "anthropic" or prov == "claude" then
        -- Anthropic Claude Messages API
        local url = (type(ai_cfg.base_url) == "string" and ai_cfg.base_url ~= "") and ai_cfg.base_url or "https://api.anthropic.com/v1/messages"
        local models_to_try = cfg_model and { cfg_model } or { "claude-haiku-5-5", "claude-haiku-4-5", "claude-3-5-haiku-latest" }
        for _, model in ipairs(models_to_try) do
            local payload = json.encode({
                model = model,
                max_tokens = 300,
                messages = { { role = "user", content = prompt } },
            })
            local body
            body, err = httpRequest(
                url,
                "POST",
                {
                    ["Content-Type"] = "application/json",
                    ["x-api-key"] = clean_key,
                    ["anthropic-version"] = "2023-06-01",
                },
                payload
            )
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and parsed and parsed.content and parsed.content[1] and parsed.content[1].text then
                    resp_text = parsed.content[1].text
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err
            end
        end
        if not resp_text and err then return nil, err end
    else
        -- OpenAI-compatible endpoint (OpenAI, OpenRouter, Ollama)
        local url = (type(ai_cfg.base_url) == "string" and ai_cfg.base_url ~= "") and ai_cfg.base_url or "https://api.openai.com/v1/chat/completions"
        local models_to_try = cfg_model and { cfg_model } or { "gpt-5.4-nano", "gpt-5.4-mini", "gpt-4.1-mini", "gpt-4o-mini" }
        for _, model in ipairs(models_to_try) do
            local payload = json.encode({
                model = model,
                messages = { { role = "user", content = prompt } },
                response_format = { type = "json_object" },
            })
            local body
            body, err = httpRequest(
                url,
                "POST",
                {
                    ["Content-Type"] = "application/json",
                    ["Authorization"] = "Bearer " .. clean_key,
                },
                payload
            )
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and parsed and parsed.choices and parsed.choices[1] and parsed.choices[1].message then
                    resp_text = parsed.choices[1].message.content
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err
            end
        end
        if not resp_text and err then return nil, err end
    end

    if not resp_text then return nil, "Empty AI response" end
    local json_blob = resp_text:match("%b{}") or resp_text
    local ok, meta = pcall(json.decode, json_blob)
    if not ok or type(meta) ~= "table" then return nil, "Invalid AI JSON" end

    local genres_out = {}
    local g_val = type(meta.genre) == "table" and meta.genre[1] or meta.genre
    local sg_val = type(meta.subgenre) == "table" and meta.subgenre[1] or meta.subgenre
    if type(g_val) == "string" and g_val ~= "" then
        table.insert(genres_out, g_val)
        if type(sg_val) == "string" and sg_val ~= "" and sg_val:lower() ~= g_val:lower() then
            table.insert(genres_out, sg_val)
        end
    end

    return {
        tier = "tier3",
        genres = genres_out,
        pacing = meta.pace,
        effort = meta.effort,
        themes = type(meta.themes) == "table" and meta.themes or {},
        mood = meta.mood,
        source = "ai:" .. prov,
    }, nil
end

-- Enrich a single book using the highest available configured source and persist to bookgauge_cache.lua.
function M.enrichBook(filepath, title, author)
    local ai_cfg = Store.discoverAIKey()
    if ai_cfg then
        local res, err = M.fetchAI(title, author, ai_cfg)
        if res then
            Store.saveCachedEnrichment(filepath, res)
            return res, nil
        end
        return nil, "AI (" .. tostring(ai_cfg.provider) .. "): " .. tostring(err)
    end

    local hc_tok = Store.discoverHardcoverToken()
    if hc_tok then
        local res, err = M.fetchHardcover(title, author, hc_tok)
        if res then
            Store.saveCachedEnrichment(filepath, res)
            return res, nil
        end
        return nil, "Hardcover: " .. tostring(err)
    end

    local res, err = M.fetchOpenLibrary(title, author)
    if res then
        Store.saveCachedEnrichment(filepath, res)
        return res, nil
    end
    return nil, err
end

return M
