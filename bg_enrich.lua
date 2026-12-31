-- bg_enrich.lua — On-device Wi-Fi metadata enrichment (Open Library, Hardcover, BYO AI).
-- Stores fetched metadata in settings/bookgauge_cache.lua without modifying EPUB files.

local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local Store = require("bg_store")
local Meta = require("bg_meta")

local M = {}

local _ca_checked = false
local _cafile = nil
local _capath = nil

local function detectCaPaths()
    if _ca_checked then return _cafile, _capath end
    _ca_checked = true
    local ca_files = {}
    local env_file = os.getenv("SSL_CERT_FILE")
    if type(env_file) == "string" and env_file ~= "" then
        table.insert(ca_files, env_file)
    end
    local ok_ds, DataStorage = pcall(require, "datastorage")
    if ok_ds and DataStorage and type(DataStorage.getBaseDir) == "function" then
        local ok_bd, base = pcall(DataStorage.getBaseDir, DataStorage)
        if ok_bd and type(base) == "string" and base ~= "" then
            table.insert(ca_files, base .. "/data/ca-bundle.crt")
        end
    end
    for _, p in ipairs({
        "data/ca-bundle.crt",
        "/etc/ssl/certs/ca-certificates.crt",
        "/etc/ssl/cert.pem",
        "/etc/pki/tls/certs/ca-bundle.crt",
        "./ca-certificates.crt",
    }) do
        table.insert(ca_files, p)
    end
    for _, p in ipairs(ca_files) do
        if lfs.attributes(p, "mode") == "file" then
            _cafile = p
            break
        end
    end
    if not _cafile then
        local ca_dirs = {}
        local env_dir = os.getenv("SSL_CERT_DIR")
        if type(env_dir) == "string" and env_dir ~= "" then
            table.insert(ca_dirs, env_dir)
        end
        for _, d in ipairs({
            "/system/etc/security/cacerts",
            "/etc/ssl/certs",
        }) do
            table.insert(ca_dirs, d)
        end
        for _, d in ipairs(ca_dirs) do
            if lfs.attributes(d, "mode") == "directory" then
                _capath = d
                break
            end
        end
    end
    return _cafile, _capath
end

local function isLocalhostUrl(url)
    local host = url:match("^http://([^/:%?#]+)")
    if not host then return false end
    host = host:lower()
    return host == "localhost" or host == "127.0.0.1" or host == "[::1]"
end

local function validateBaseUrl(url)
    if type(url) ~= "string" or url == "" then
        return nil, "Empty base_url"
    end
    if url:match("^https://[^%s]+$") then
        return url, nil
    end
    if url:match("^http://[^%s]+$") and isLocalhostUrl(url) then
        return url, nil
    end
    return nil, "Refusing insecure non-HTTPS base_url"
end

local function scrubSecrets(msg, secrets)
    local out = tostring(msg or "")
    if type(secrets) == "table" then
        for _, sec in ipairs(secrets) do
            if type(sec) == "string" and #sec >= 6 then
                local esc = sec:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
                out = out:gsub(esc, "[REDACTED]")
            end
        end
    end
    return out
end

local function urlEncode(str)
    if not str then return "" end
    return (str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function isTransientHttpErr(err)
    if not err then return false end
    local s = tostring(err):lower()
    return s:find("wantread", 1, true) ~= nil
        or s:find("timeout", 1, true) ~= nil
        or s:find("closed", 1, true) ~= nil
        or s:find("http 429", 1, true) ~= nil
        or s:find("http 500", 1, true) ~= nil
        or s:find("http 502", 1, true) ~= nil
        or s:find("http 503", 1, true) ~= nil
end

local function httpRequestOnce(url, method, headers, body, secrets)
    local is_https = url:match("^https://") ~= nil
    if not is_https and not (url:match("^http://") and isLocalhostUrl(url)) then
        return nil, "Refusing non-HTTPS request"
    end
    local ok_mod, http_mod = pcall(require, is_https and "ssl.https" or "socket.http")
    if not ok_mod or not http_mod then
        return nil, "HTTP/HTTPS module unavailable"
    end

    local sink_tbl = {}
    local req_headers = {}
    for k, v in pairs(headers or {}) do req_headers[k] = v end
    local req = {
        url = url,
        method = method or "GET",
        headers = req_headers,
        sink = ltn12.sink.table(sink_tbl),
    }
    if is_https then
        req.verify = "peer"
        req.protocol = "any"
        req.options = { "all", "no_sslv2", "no_sslv3" }
        local cafile, capath = detectCaPaths()
        if cafile then req.cafile = cafile end
        if capath then req.capath = capath end
    end
    if body then
        req.source = ltn12.source.string(body)
        req.headers["Content-Length"] = tostring(#body)
    end

    socketutil:set_timeout(30, 45)
    local call_ok, ok, code = pcall(http_mod.request, req)
    socketutil:reset_timeout()

    if not call_ok then
        return nil, scrubSecrets(ok, secrets)
    end
    if not ok then
        return nil, scrubSecrets(code, secrets)
    end
    local resp_body = table.concat(sink_tbl)
    if tonumber(code) and (tonumber(code) < 200 or tonumber(code) >= 300) then
        return nil, scrubSecrets("HTTP " .. tostring(code) .. ": " .. resp_body:sub(1, 160), secrets)
    end
    return resp_body, nil
end

local function nonBlockingWait(wait_s)
    local dur = tonumber(wait_s) or 0
    if dur <= 0 then return end
    -- Inside KOReader's Trapper:wrap coroutine, calling raw coroutine.yield()
    -- breaks Trapper's resume protocol and can leave the progress dialog stuck
    -- forever on transient 429/503 retries. Use a bounded sleep when wrapped.
    local in_trapper = false
    local ok_t, Trapper = pcall(require, "ui/trapper")
    if ok_t and Trapper and type(Trapper.isWrapped) == "function" then
        local ok_w, wrapped = pcall(Trapper.isWrapped, Trapper)
        in_trapper = ok_w and wrapped == true
    end
    local co, is_main = coroutine.running()
    if co and not is_main and not in_trapper then
        local ok_ui, UIManager = pcall(require, "ui/uimanager")
        if ok_ui and UIManager and type(UIManager.scheduleIn) == "function" then
            UIManager:scheduleIn(dur, function()
                if coroutine.status(co) == "suspended" then
                    local ok, rerr = coroutine.resume(co)
                    if not ok then
                        local ok_log, logger = pcall(require, "logger")
                        if ok_log and logger and type(logger.err) == "function" then
                            logger.err("BookGauge nonBlockingWait resume error:", rerr)
                        end
                    end
                end
            end)
            coroutine.yield()
            return
        end
    end
    if socket and type(socket.sleep) == "function" then
        pcall(socket.sleep, math.min(dur, 4))
    end
end

local function httpRequest(url, method, headers, body, secrets, skip_retry_503)
    local resp, err = httpRequestOnce(url, method, headers, body, secrets)
    for attempt = 1, 2 do
        if resp or not isTransientHttpErr(err) then
            return resp, err
        end
        if skip_retry_503 and tostring(err or ""):lower():find("http 503", 1, true) ~= nil then
            return nil, err
        end
        local is_rl = tostring(err or ""):lower():find("http 429", 1, true) ~= nil
        local wait_s = is_rl and (4 * attempt) or (2 * attempt)
        nonBlockingWait(wait_s)
        resp, err = httpRequestOnce(url, method, headers, body, secrets)
    end
    return resp, err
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

-- Extract optional series name & book number from Open Library subjects (e.g. "series:Discworld #8" or "series:Discworld").
local function extractOpenLibrarySeries(subjects)
    if type(subjects) ~= "table" then return nil, nil end
    for _, s in ipairs(subjects) do
        if type(s) == "string" then
            local raw = s:match("^[Ss][Ee][Rr][Ii][Ee][Ss]:%s*(.+)$")
            if raw then
                raw = raw:match("^%s*(.-)%s*$")
                local name, num = raw:match("^(.-)%s+#(%d+%.?%d*)$")
                if not name then
                    name, num = raw:match("^(.-)[,%s]+[Bb]ook%s+(%d+%.?%d*)$")
                end
                if name and name ~= "" then
                    return name:gsub("_", " "):match("^%s*(.-)%s*$"), tonumber(num) or num
                elseif raw ~= "" then
                    return raw:gsub("_", " "), nil
                end
            end
        end
    end
    return nil, nil
end

function M.fetchOpenLibrary(title, author)
    local q = "title=" .. urlEncode(title) .. "&limit=1&fields=title,author_name,subject,ratings_average,number_of_pages_median"
    if author and author ~= "" then
        q = q .. "&author=" .. urlEncode(author)
    end
    local body, err = httpRequest(
        "https://openlibrary.org/search.json?" .. q,
        "GET",
        { ["User-Agent"] = "BookGauge-KOReader/0.2.0" }
    )
    if not body then return nil, err end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" or type(data.docs) ~= "table" or not data.docs[1] then
        return nil, "No Open Library match"
    end
    local doc = data.docs[1]
    local subjects = filterOpenLibrarySubjects(doc.subject)
    local ol_series, ol_series_index = extractOpenLibrarySeries(doc.subject)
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
        series = ol_series,
        series_index = ol_series_index,
        themes = subjects,
        genres = ol_genres,
        source = "openlibrary",
    }, nil
end

local function parseHardcoverSearchNode(search_node)
    local hits = search_node and search_node.results and search_node.results.hits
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

    local hc_series, hc_series_idx, hc_subseries = nil, nil, nil
    if type(doc.featured_series) == "table" then
        local fs = doc.featured_series
        if type(fs.series) == "table" and type(fs.series.name) == "string" and fs.series.name ~= "" then
            hc_series = fs.series.name
        elseif type(fs.series_name) == "string" and fs.series_name ~= "" then
            hc_series = fs.series_name
        end
        if fs.position ~= nil then
            hc_series_idx = tonumber(fs.position) or tostring(fs.position)
        end
    elseif type(doc.series_names) == "table" and type(doc.series_names[1]) == "string" and doc.series_names[1] ~= "" then
        hc_series = doc.series_names[1]
    end
    if hc_series and type(doc.series_names) == "table" then
        for _, sname in ipairs(doc.series_names) do
            if type(sname) == "string" and sname ~= "" and sname:lower() ~= hc_series:lower() then
                hc_subseries = sname
                break
            end
        end
    end

    return {
        tier = "tier2",
        pages = tonumber(doc.pages),
        rating = tonumber(doc.rating),
        pacing = doc.pacing or nil,
        series = hc_series,
        series_index = hc_series_idx,
        subseries = hc_subseries,
        themes = themes,
        genres = genres,
        source = "hardcover",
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
        payload,
        { clean_tok, token }
    )
    if not body then return nil, err end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" then return nil, "Invalid Hardcover response" end
    return parseHardcoverSearchNode(data.data and data.data.search)
end

local function saveNegativeCache(filepath, tier, source, defer_flush)
    local existing = Store.getCachedEnrichment(filepath)
    local entry = {}
    if type(existing) == "table" then
        for k, v in pairs(existing) do
            entry[k] = v
        end
    end
    entry.tier = tier
    entry.not_found = true
    entry.checked_at = os.time()
    if not entry.source or entry.source == "" then
        entry.source = source
    end
    if source == "hardcover" then
        entry.hc_not_found = true
    end
    Store.saveCachedEnrichment(filepath, entry, defer_flush)
end

-- Batch-enrich up to 6 books per single GraphQL POST using aliased queries (6x fewer requests at 1,000+ books).
function M.enrichBatchHardcover(batch_items, token)
    if not token or token == "" or type(batch_items) ~= "table" or #batch_items == 0 then
        return 0, #(batch_items or {}), "Missing Hardcover token"
    end
    local clean_tok = token:gsub("^Bearer%s+", "")
    local var_defs = {}
    local query_fields = {}
    local variables = {}
    for i, item in ipairs(batch_items) do
        local vname = "q" .. tostring(i)
        local alias = "b" .. tostring(i)
        local qstr = (item.title or "") .. ((item.author and item.author ~= "") and (" " .. item.author) or "")
        table.insert(var_defs, "$" .. vname .. ": String!")
        table.insert(query_fields, string.format('%s: search(query: $%s, query_type: "Book", per_page: 1, page: 1) { results }', alias, vname))
        variables[vname] = qstr
    end
    local gql = {
        query = "query SearchBatch(" .. table.concat(var_defs, ", ") .. ") { " .. table.concat(query_fields, " ") .. " }",
        variables = variables,
    }
    local body, err = httpRequest(
        "https://api.hardcover.app/v1/graphql",
        "POST",
        {
            ["Content-Type"] = "application/json",
            ["Authorization"] = "Bearer " .. clean_tok,
        },
        json.encode(gql),
        { clean_tok, token }
    )
    if not body then
        return 0, #batch_items, "Hardcover: " .. tostring(err)
    end
    local ok, data = pcall(json.decode, body)
    if not ok or type(data) ~= "table" or type(data.data) ~= "table" then
        return 0, #batch_items, "Hardcover: Invalid batch response"
    end

    local updated, failed = 0, 0
    local last_err = nil
    for i, item in ipairs(batch_items) do
        local node = data.data["b" .. tostring(i)]
        local res, perr = parseHardcoverSearchNode(node)
        if res then
            Store.saveCachedEnrichment(item.path, res, true)
            updated = updated + 1
        else
            -- Negative-cache clean misses so future syncs don't re-query unmatched books for 30 days
            -- Preserve any existing lower-tier metadata (e.g. Tier 1 Open Library fields) when merging.
            if perr == "No Hardcover match" then
                saveNegativeCache(item.path, "tier2", "hardcover", true)
            end
            failed = failed + 1
            last_err = "Hardcover: " .. tostring(perr)
        end
    end
    Store.flushCache()
    return updated, failed, last_err
end

local function isModelNotFoundErr(err)
    if not err then return false end
    local s = tostring(err):lower()
    if s:find("http 404", 1, true) then return true end
    if s:find("http 503", 1, true) or s:find("unavailable", 1, true) or s:find("overloaded", 1, true) then return true end
    if s:find("http 400", 1, true) and (s:find("model", 1, true) and (s:find("not found", 1, true) or s:find("does not exist", 1, true) or s:find("unknown", 1, true) or s:find("deprecated", 1, true))) then
        return true
    end
    return false
end

local function cleanStr(v)
    if type(v) == "string" then
        local s = v:match("^%s*(.-)%s*$")
        return (s ~= "") and s or nil
    elseif type(v) == "number" then
        return tostring(v)
    end
    return nil
end

local function normalizeAIEntry(meta, prov)
    if type(meta) ~= "table" then return nil end
    local genres_out = {}
    local g_val = cleanStr(type(meta.genre) == "table" and meta.genre[1] or meta.genre)
    local sg_val = cleanStr(type(meta.subgenre) == "table" and meta.subgenre[1] or meta.subgenre)
    if g_val then
        table.insert(genres_out, g_val)
        if sg_val and sg_val:lower() ~= g_val:lower() then
            table.insert(genres_out, sg_val)
        end
    end

    local ai_series = cleanStr(meta.series)
    local ai_series_idx = nil
    if ai_series and meta.series_index ~= nil and tostring(meta.series_index) ~= "" then
        ai_series_idx = tonumber(meta.series_index) or tostring(meta.series_index)
    end
    local ai_subseries = cleanStr(meta.subseries)
    if ai_subseries and ai_series and ai_subseries:lower() == ai_series:lower() then
        ai_subseries = nil
    end
    local ai_subseries_idx = nil
    if ai_subseries and meta.subseries_index ~= nil and tostring(meta.subseries_index) ~= "" then
        ai_subseries_idx = tonumber(meta.subseries_index) or tostring(meta.subseries_index)
    end

    local pace_str = cleanStr(type(meta.pace) == "table" and meta.pace[1] or meta.pace)
    local effort_str = nil
    if type(meta.effort) == "number" then
        local n = math.floor(meta.effort + 0.5)
        if n >= 1 and n <= 5 then
            effort_str = string.format("%d/5", n)
        end
    else
        effort_str = cleanStr(meta.effort)
    end
    local mood_str = cleanStr(meta.mood)
    local clean_themes = {}
    if type(meta.themes) == "table" then
        for _, item in ipairs(meta.themes) do
            local s = cleanStr(item)
            if s then
                table.insert(clean_themes, s)
            end
        end
    end

    return {
        tier = "tier3",
        genres = genres_out,
        series = ai_series,
        series_index = ai_series_idx,
        subseries = ai_subseries,
        subseries_index = ai_subseries_idx,
        pacing = pace_str,
        effort = effort_str,
        themes = clean_themes,
        mood = mood_str,
        source = "ai:" .. prov,
    }
end

local function callAIProvider(prompt, ai_cfg, max_tokens)
    if type(ai_cfg) ~= "table" then
        return nil, "Missing AI API key", "gemini"
    end
    local prov = ((ai_cfg.provider or "gemini"):match("^%s*(.-)%s*$") or "gemini"):lower()
    local is_local_ai = (prov == "ollama") or (type(ai_cfg.base_url) == "string" and isLocalhostUrl(ai_cfg.base_url))
    local raw_key = type(ai_cfg.api_key) == "string" and ai_cfg.api_key or ""
    if not is_local_ai and raw_key:match("^%s*$") then
        return nil, "Missing AI API key", prov
    end
    local clean_key = ((raw_key:match("^%s*(.-)%s*$")) or ""):gsub("^Bearer%s+", "")
    local raw_model = type(ai_cfg.model) == "string" and ai_cfg.model:match("^%s*(.-)%s*$") or ""
    local cfg_model = (raw_model ~= "") and raw_model or nil
    local resp_text, err

    if prov == "gemini" then
        if cfg_model and not cfg_model:match("^[%w%.%-_]+$") then
            return nil, "Invalid Gemini model name", prov
        end
        local models_to_try = cfg_model and { cfg_model } or { "gemini-flash-lite-latest", "gemini-4-hydrogen", "gemini-3.5-flash-lite" }
        local payload = json.encode({
            contents = { { parts = { { text = prompt } } } },
            generationConfig = { responseMimeType = "application/json" },
        })
        for idx, model in ipairs(models_to_try) do
            local url = "https://generativelanguage.googleapis.com/v1beta/models/"
                .. urlEncode(model) .. ":generateContent"
            local body
            body, err = httpRequest(
                url,
                "POST",
                {
                    ["Content-Type"] = "application/json",
                    ["x-goog-api-key"] = clean_key,
                },
                payload,
                { clean_key },
                idx < #models_to_try
            )
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and type(parsed) == "table" then
                    if parsed.candidates and parsed.candidates[1]
                            and parsed.candidates[1].content and parsed.candidates[1].content.parts
                            and parsed.candidates[1].content.parts[1]
                            and type(parsed.candidates[1].content.parts[1].text) == "string" then
                        resp_text = parsed.candidates[1].content.parts[1].text
                        break
                    else
                        local block_reason = (type(parsed.promptFeedback) == "table" and parsed.promptFeedback.blockReason)
                            or (parsed.candidates and parsed.candidates[1] and parsed.candidates[1].finishReason)
                        if block_reason then
                            err = "Gemini blocked response (" .. tostring(block_reason) .. ")"
                        else
                            err = "Empty Gemini candidates"
                        end
                        break
                    end
                else
                    err = "Invalid Gemini JSON response"
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err, prov
            end
        end
        if not resp_text and err then return nil, err, prov end
    elseif prov == "anthropic" or prov == "claude" then
        local url = (type(ai_cfg.base_url) == "string" and ai_cfg.base_url ~= "") and ai_cfg.base_url or "https://api.anthropic.com/v1/messages"
        local valid_url, url_err = validateBaseUrl(url)
        if not valid_url then return nil, url_err, prov end
        local models_to_try = cfg_model and { cfg_model } or { "claude-haiku-5-5", "claude-haiku-4-5", "claude-3-5-haiku-latest" }
        for _, model in ipairs(models_to_try) do
            local payload = json.encode({
                model = model,
                max_tokens = max_tokens or 350,
                messages = { { role = "user", content = prompt } },
            })
            local body
            body, err = httpRequest(
                valid_url,
                "POST",
                {
                    ["Content-Type"] = "application/json",
                    ["x-api-key"] = clean_key,
                    ["anthropic-version"] = "2023-06-01",
                },
                payload,
                { clean_key }
            )
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and parsed and parsed.content and parsed.content[1] and parsed.content[1].text then
                    resp_text = parsed.content[1].text
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err, prov
            end
        end
        if not resp_text and err then return nil, err, prov end
    else
        local default_url = (prov == "ollama") and "http://localhost:11434/v1/chat/completions"
            or "https://api.openai.com/v1/chat/completions"
        local url = (type(ai_cfg.base_url) == "string" and ai_cfg.base_url ~= "") and ai_cfg.base_url or default_url
        local valid_url, url_err = validateBaseUrl(url)
        if not valid_url then return nil, url_err, prov end
        local default_models = (prov == "ollama")
            and { "llama3.2", "llama3.1", "qwen2.5" }
            or { "gpt-5.4-nano", "gpt-5.4-mini", "gpt-4.1-mini", "gpt-4o-mini" }
        local models_to_try = cfg_model and { cfg_model } or default_models
        local req_headers = { ["Content-Type"] = "application/json" }
        local secrets = {}
        if clean_key ~= "" then
            req_headers["Authorization"] = "Bearer " .. clean_key
            table.insert(secrets, clean_key)
        end
        for _, model in ipairs(models_to_try) do
            local payload = json.encode({
                model = model,
                messages = { { role = "user", content = prompt } },
                response_format = { type = "json_object" },
            })
            local body
            body, err = httpRequest(
                valid_url,
                "POST",
                req_headers,
                payload,
                secrets
            )
            if body then
                local ok, parsed = pcall(json.decode, body)
                if ok and parsed and parsed.choices and parsed.choices[1] and parsed.choices[1].message then
                    resp_text = parsed.choices[1].message.content
                    break
                end
            elseif not isModelNotFoundErr(err) then
                return nil, err, prov
            end
        end
        if not resp_text and err then return nil, err, prov end
    end

    if not resp_text then return nil, "Empty AI response", prov end
    return resp_text, nil, prov
end

function M.fetchAI(title, author, ai_cfg)
    local prompt = string.format(
        'For the book "%s" by %s, return ONLY valid JSON with keys: '
        .. '"genre" (1 broad genre like "Sci-Fi", "Fantasy", "Mystery & Thriller", "Non-Fiction", "History", "Classics & Literary"), '
        .. '"subgenre" (1 concise sub-genre like "Space Opera", "Tech & Silicon Valley", "Cozy Fantasy", or null), '
        .. '"series" (umbrella series name if part of a series, e.g. "Discworld", or null if standalone), '
        .. '"series_index" (overall book number in the umbrella series, e.g. 8, or null if standalone), '
        .. '"subseries" (sub-series or reading arc name if the series has sub-arcs, e.g. "City Watch" or "Witches", or null), '
        .. '"subseries_index" (book number within the sub-series, e.g. 1, or null), '
        .. '"pace" (one of "Fast Pace", "Medium-Fast Pace", "Steady Pace", "Slow-Burn"), '
        .. '"effort" (format "X/5 (Short Reason)", 1=easiest 5=hardest, e.g. "2/5 (Easy Page-Turner)" or "4/5 (Long & Heavy)"), '
        .. '"themes" (array of 3 concise vibe tags), '
        .. '"mood" (1 plain-English, spoiler-free sentence describing the reading feel).',
        title or "", author or "Unknown"
    )
    local resp_text, err, prov = callAIProvider(prompt, ai_cfg, 350)
    if not resp_text then return nil, err end
    local json_blob = resp_text:match("%b{}") or resp_text
    local ok, meta = pcall(json.decode, json_blob)
    if not ok or type(meta) ~= "table" then return nil, "Invalid AI JSON" end
    return normalizeAIEntry(meta, prov), nil
end

-- Batch-enrich up to 8 books in a single AI request (8x fewer API calls & RPM hits for large libraries).
function M.enrichBatchAI(batch_items, ai_cfg)
    if type(batch_items) ~= "table" or #batch_items == 0 then return 0, 0, nil end
    local lines = {}
    for i, item in ipairs(batch_items) do
        table.insert(lines, string.format('%d. "%s" by %s', i, item.title or "", item.author or "Unknown"))
    end
    local prompt = 'For each numbered book below, return ONLY a valid JSON object {"books": [...]} where each element has: '
        .. '"id" (integer 1..' .. tostring(#batch_items) .. '), '
        .. '"genre" (broad genre), "subgenre" (concise sub-genre or null), '
        .. '"series" (umbrella series or null), "series_index" (number or null), '
        .. '"subseries" (sub-series/arc or null), "subseries_index" (number or null), '
        .. '"pace" ("Fast Pace"|"Medium-Fast Pace"|"Steady Pace"|"Slow-Burn"), '
        .. '"effort" ("X/5 (Short Reason)"), "themes" (array of 3 concise vibe tags), '
        .. '"mood" (1 plain-English, spoiler-free sentence).\n\nBooks:\n'
        .. table.concat(lines, "\n")

    local resp_text, err, prov = callAIProvider(prompt, ai_cfg, 2400)
    if not resp_text then
        return 0, #batch_items, "AI (" .. tostring(prov) .. "): " .. tostring(err)
    end

    local json_blob = resp_text:match("%b{}") or resp_text:match("%b[]") or resp_text
    local ok, parsed = pcall(json.decode, json_blob)
    if not ok or type(parsed) ~= "table" then
        return 0, #batch_items, "AI (" .. tostring(prov) .. "): Invalid batch JSON"
    end
    local arr = (type(parsed.books) == "table") and parsed.books or parsed
    if type(arr) ~= "table" then
        return 0, #batch_items, "AI (" .. tostring(prov) .. "): Missing books array"
    end

    local by_id = {}
    for idx, entry in ipairs(arr) do
        if type(entry) == "table" then
            local id = tonumber(entry.id) or idx
            by_id[id] = entry
        end
    end

    local updated, failed = 0, 0
    local last_err = nil
    for i, item in ipairs(batch_items) do
        local raw = by_id[i]
        local norm = raw and normalizeAIEntry(raw, prov) or nil
        if norm then
            Store.saveCachedEnrichment(item.path, norm, true)
            updated = updated + 1
        else
            -- Fallback to single-book call only if this item was omitted from batch response
            local single, serr = M.fetchAI(item.title, item.author, ai_cfg)
            if single then
                Store.saveCachedEnrichment(item.path, single, true)
                updated = updated + 1
            else
                failed = failed + 1
                last_err = "AI (" .. tostring(prov) .. "): " .. tostring(serr or "Missing from batch")
            end
        end
    end
    Store.flushCache()
    return updated, failed, last_err
end

-- Enrich a single book using the highest available configured source and persist to bookgauge_cache.lua.
function M.enrichBook(filepath, title, author, defer_flush)
    local ai_cfg = Store.discoverAIKey()
    if ai_cfg then
        local res, err = M.fetchAI(title, author, ai_cfg)
        if res then
            Store.saveCachedEnrichment(filepath, res, defer_flush)
            return res, nil
        end
        return nil, "AI (" .. tostring(ai_cfg.provider) .. "): " .. tostring(err)
    end

    local hc_tok = Store.discoverHardcoverToken()
    if hc_tok then
        local res, err = M.fetchHardcover(title, author, hc_tok)
        if res then
            Store.saveCachedEnrichment(filepath, res, defer_flush)
            return res, nil
        end
        if err == "No Hardcover match" then
            saveNegativeCache(filepath, "tier2", "hardcover", defer_flush)
        end
        return nil, "Hardcover: " .. tostring(err)
    end

    local res, err = M.fetchOpenLibrary(title, author)
    if res then
        Store.saveCachedEnrichment(filepath, res, defer_flush)
        return res, nil
    end
    if err == "No Open Library match" then
        saveNegativeCache(filepath, "tier1", "openlibrary", defer_flush)
    end
    return nil, err
end

return M
