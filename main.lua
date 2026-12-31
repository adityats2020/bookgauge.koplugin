local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local LineWidget = require("ui/widget/linewidget")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local ReaderUI = require("apps/reader/readerui")
local Screen = Device.screen
local SpinWidget = require("ui/widget/spinwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TopContainer = require("ui/widget/container/topcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local Store = require("bg_store")
local Meta = require("bg_meta")
local Enrich = require("bg_enrich")

local function logError(tag, err)
    local ok, lg = pcall(require, "logger")
    if ok and lg and type(lg.err) == "function" then
        lg.err(tag, err)
    end
end

local function utf8Truncate(str, max_chars)
    if type(str) ~= "string" then return "" end
    if #str <= max_chars then return str end
    local chars = 0
    local i = 1
    local len = #str
    local cut_pos = nil
    local keep = math.max(0, max_chars - 3)
    while i <= len do
        local b = str:byte(i)
        local step = 1
        if b >= 0xF0 then
            step = 4
        elseif b >= 0xE0 then
            step = 3
        elseif b >= 0xC0 then
            step = 2
        end
        chars = chars + 1
        if chars == keep then
            cut_pos = math.min(len, i + step - 1)
        end
        if chars > max_chars then
            return (cut_pos and str:sub(1, cut_pos) or "") .. "..."
        end
        i = i + step
    end
    return str
end

local LATIN_ACCENT_INITIALS = {
    -- Uppercase / lowercase Latin-1 Supplement (UTF-8 0xC3 xx)
    ["\195\128"] = "A", ["\195\129"] = "A", ["\195\130"] = "A", ["\195\131"] = "A", ["\195\132"] = "A", ["\195\133"] = "A", ["\195\134"] = "A",
    ["\195\160"] = "A", ["\195\161"] = "A", ["\195\162"] = "A", ["\195\163"] = "A", ["\195\164"] = "A", ["\195\165"] = "A", ["\195\166"] = "A",
    ["\195\135"] = "C", ["\195\167"] = "C",
    ["\195\136"] = "E", ["\195\137"] = "E", ["\195\138"] = "E", ["\195\139"] = "E",
    ["\195\168"] = "E", ["\195\169"] = "E", ["\195\170"] = "E", ["\195\171"] = "E",
    ["\195\140"] = "I", ["\195\141"] = "I", ["\195\142"] = "I", ["\195\143"] = "I",
    ["\195\172"] = "I", ["\195\173"] = "I", ["\195\174"] = "I", ["\195\175"] = "I",
    ["\195\144"] = "D", ["\195\176"] = "D",
    ["\195\145"] = "N", ["\195\177"] = "N",
    ["\195\146"] = "O", ["\195\147"] = "O", ["\195\148"] = "O", ["\195\149"] = "O", ["\195\150"] = "O", ["\195\152"] = "O",
    ["\195\178"] = "O", ["\195\179"] = "O", ["\195\180"] = "O", ["\195\181"] = "O", ["\195\182"] = "O", ["\195\184"] = "O",
    ["\195\153"] = "U", ["\195\154"] = "U", ["\195\155"] = "U", ["\195\156"] = "U",
    ["\195\185"] = "U", ["\195\186"] = "U", ["\195\187"] = "U", ["\195\188"] = "U",
    ["\195\157"] = "Y", ["\195\189"] = "Y", ["\195\191"] = "Y",
    -- Common Latin Extended-A (UTF-8 0xC4/0xC5 xx)
    ["\196\134"] = "C", ["\196\135"] = "C", ["\196\140"] = "C", ["\196\141"] = "C",
    ["\196\144"] = "D", ["\196\145"] = "D",
    ["\197\129"] = "L", ["\197\130"] = "L",
    ["\197\146"] = "O", ["\197\147"] = "O",
    ["\197\154"] = "S", ["\197\155"] = "S", ["\197\160"] = "S", ["\197\161"] = "S",
    ["\197\184"] = "Y",
    ["\197\185"] = "Z", ["\197\186"] = "Z", ["\197\187"] = "Z", ["\197\188"] = "Z", ["\197\189"] = "Z", ["\197\190"] = "Z",
}

local function normalizeInitialLetter(str)
    if type(str) ~= "string" then return "#" end
    local s = str:match("^%s*(.-)%s*$")
    if not s or s == "" then return "#" end
    local b1 = s:byte(1)
    if b1 < 128 then
        local c = s:sub(1, 1):upper()
        if c:match("^[A-Z]$") then return c end
        return "#"
    end
    local step = 2
    if b1 >= 0xF0 then step = 4
    elseif b1 >= 0xE0 then step = 3
    end
    local first_char = s:sub(1, step)
    return LATIN_ACCENT_INITIALS[first_char] or "#"
end

local _color_cache = {}
local function hexColor(hex, fallback)
    local cached = _color_cache[hex]
    if cached then return cached end
    local ok, c = pcall(Blitbuffer.colorFromString, hex)
    local res = (ok and c) or fallback or Blitbuffer.COLOR_BLACK
    _color_cache[hex] = res
    return res
end

local function useColorUI()
    local ok, is_col = pcall(function() return Screen:isColorScreen() end)
    return ok and is_col == true and Store.isColorAccentsEnabled()
end

local function themeAccent()
    return useColorUI() and hexColor("#1D4E89", Blitbuffer.COLOR_BLACK) or Blitbuffer.COLOR_BLACK
end

local function themeEffortColor(effort_str)
    if not useColorUI() or type(effort_str) ~= "string" then return Blitbuffer.COLOR_BLACK end
    local score = tonumber(effort_str:match("(%d)/5"))
    if not score then return Blitbuffer.COLOR_BLACK end
    if score <= 2 then return hexColor("#1B6E3A", Blitbuffer.COLOR_BLACK) end
    if score == 3 then return hexColor("#9A5B00", Blitbuffer.COLOR_BLACK) end
    return hexColor("#9B2226", Blitbuffer.COLOR_BLACK)
end

local FALLBACK_STRIPES = { "#1D4E89", "#3B4C9B", "#1B6E3A", "#9A5B00", "#9B2226" }
local function themeFallbackStripe(seed)
    if not useColorUI() then return nil end
    local h = 0
    local s = tostring(seed or "")
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 100000 end
    return hexColor(FALLBACK_STRIPES[(h % #FALLBACK_STRIPES) + 1], Blitbuffer.COLOR_GRAY)
end

local MODE_LABELS = {
    tier1 = "Standard (Open Library)",
    tier2 = "Hardcover",
    tier3 = "AI-Enriched",
}

-- Shared responsive layout helper for both GenreGridScreen and BookCardsScreen.
-- Ensures consistent margins, column counts, row heights, and cover proportions
-- across 6" e-ink, 7.8"–10.3" tablets, narrow/tall phones, and landscape screens.
local function computeResponsiveLayout(sw, sh, opts)
    opts = opts or {}
    local margin_h = math.max(Screen:scaleBySize(12), math.min(Screen:scaleBySize(22), math.floor(sw * 0.032)))
    local margin_v = Screen:scaleBySize(12)
    local content_w = sw - 2 * margin_h
    local header_h = opts.has_header and Screen:scaleBySize(44) or 0
    local switcher_h = opts.has_switcher and Screen:scaleBySize(44) or 0
    local banner_h = opts.has_banner and Screen:scaleBySize(26) or 0
    local footer_h = Screen:scaleBySize(48)
    local extra_v = Screen:scaleBySize(opts.extra_v_dp or 10)
    local avail_h = math.max(Screen:scaleBySize(200), sh - header_h - switcher_h - banner_h - footer_h - 2 * margin_v - extra_v)

    local layout = {
        sw = sw,
        sh = sh,
        margin_h = margin_h,
        margin_v = margin_v,
        content_w = content_w,
        header_h = header_h,
        switcher_h = switcher_h,
        banner_h = banner_h,
        footer_h = footer_h,
        avail_h = avail_h,
    }

    if opts.kind == "cards" then
        local target_row_h = Screen:scaleBySize(168)
        local per_page = math.max(2, math.min(6, math.floor(avail_h / target_row_h)))
        layout.per_page = per_page
        layout.row_h = math.floor(avail_h / per_page)
    elseif opts.kind == "list" then
        local target_list_h = Screen:scaleBySize(56)
        local per_page = math.max(6, math.min(14, math.floor(avail_h / target_list_h)))
        layout.per_page = per_page
        layout.list_row_h = math.floor((avail_h - (per_page - 1) * Screen:scaleBySize(1)) / per_page)
    elseif opts.kind == "authors" then
        local target_row_h = Screen:scaleBySize(74)
        local per_page = math.max(5, math.min(11, math.floor(avail_h / target_row_h)))
        layout.per_page = per_page
        layout.row_h = math.floor((avail_h - (per_page - 1) * Screen:scaleBySize(1)) / per_page)
    elseif opts.kind == "grid" then
        local cols = (content_w >= Screen:scaleBySize(640)) and 3 or 2
        local col_gap = Screen:scaleBySize(14)
        local row_gap = Screen:scaleBySize(8)
        local target_tile_h = Screen:scaleBySize(200)
        local rows = math.max(2, math.min(4, math.floor((avail_h + row_gap) / (target_tile_h + row_gap))))
        layout.cols = cols
        layout.rows = rows
        layout.col_gap = col_gap
        layout.row_gap = row_gap
        layout.per_page = cols * rows
        layout.tile_w = math.floor((content_w - (cols - 1) * col_gap) / cols)
        layout.tile_h = math.floor((avail_h - (rows - 1) * row_gap) / rows)
    end

    return layout
end

local function getFirstTabLabel()
    local src = Meta.getEffectiveGenreSource()
    if src == "collections" then return _("Collections") end
    return _("Genres")
end

local DEFAULT_TABS_BY_TIER = {
    tier1 = { genres = true, length = true, authors = true, reading = true },
    tier2 = { genres = true, pace = true, moods = true, authors = true, reading = true },
    tier3 = { genres = true, effort = true, pace = true, authors = true, reading = true },
}

local function isTabEnabled(tab_id, tier)
    if tab_id == "genres" then return true end
    local custom = Store.getVisibleTabs()
    if custom[tab_id] ~= nil then
        return custom[tab_id] == true
    end
    local defs = DEFAULT_TABS_BY_TIER[tier] or DEFAULT_TABS_BY_TIER.tier3
    return defs[tab_id] == true
end

local function getModesForTier(tier)
    local first_label = getFirstTabLabel()
    local all_tabs = {
        { id = "genres",  label = first_label },
        { id = "series",  label = _("Series") },
        { id = "effort",  label = _("Effort") },
        { id = "pace",    label = _("Pace") },
        { id = "moods",   label = _("Moods") },
        { id = "length",  label = _("Length") },
        { id = "authors", label = _("Authors") },
        { id = "reading", label = _("Reading") },
    }
    local modes = {}
    for idx, t in ipairs(all_tabs) do
        if isTabEnabled(t.id, tier) then
            table.insert(modes, t)
        end
    end
    return modes
end

local function resolveActiveTier(root)
    local all = Meta.getLibraryBooks(root)
    local has_t3, has_t2 = Meta.detectLibraryTierCapabilities(all)
    return Store.getEffectiveTier(has_t3, has_t2)
end

local function makeCoverThumbFromInfo(info, fallback_title, max_w, max_h, align_top_left)
    if info and info.cover_bb then
        if info.cover_w and info.cover_h and info.cover_w > 0 and info.cover_h > 0 then
            local scale = math.min(max_w / info.cover_w, max_h / info.cover_h)
            local img = ImageWidget:new{
                image = info.cover_bb,
                scale_factor = scale,
                image_disposable = true,
            }
            local framed = FrameContainer:new{
                padding = 0,
                margin = 0,
                bordersize = Screen:scaleBySize(1),
                color = Blitbuffer.COLOR_LIGHT_GRAY,
                img,
            }
            if align_top_left then
                local fsz = framed:getSize()
                return TopContainer:new{
                    dimen = Geom:new{ w = max_w, h = max_h },
                    LeftContainer:new{
                        dimen = Geom:new{ w = max_w, h = math.min(max_h, fsz.h) },
                        framed,
                    },
                }
            end
            return CenterContainer:new{
                dimen = Geom:new{ w = max_w, h = max_h },
                framed,
            }
        else
            if type(info.cover_bb.free) == "function" then
                pcall(info.cover_bb.free, info.cover_bb)
            end
            info.cover_bb = nil
        end
    end
    local fallback_title_str = tostring((info and info.title) or fallback_title or "")
    local stripe_color = themeFallbackStripe(fallback_title_str)
    local inner_h = max_h - 4
    local inner_body
    if stripe_color then
        local stripe_h = Screen:scaleBySize(4)
        inner_body = VerticalGroup:new{
            align = "center",
            LineWidget:new{
                dimen = Geom:new{ w = max_w - 2, h = stripe_h },
                background = stripe_color,
            },
            CenterContainer:new{
                dimen = Geom:new{ w = max_w - 4, h = math.max(10, inner_h - stripe_h) },
                TextBoxWidget:new{
                    text = fallback_title_str,
                    face = Font:getFace("smallinfofont", 11),
                    width = max_w - Screen:scaleBySize(8),
                    alignment = "center",
                },
            },
        }
    else
        inner_body = CenterContainer:new{
            dimen = Geom:new{ w = max_w - 4, h = inner_h },
            TextBoxWidget:new{
                text = fallback_title_str,
                face = Font:getFace("smallinfofont", 11),
                width = max_w - Screen:scaleBySize(8),
                alignment = "center",
            },
        }
    end
    return FrameContainer:new{
        width = max_w,
        height = max_h,
        padding = 0,
        bordersize = Screen:scaleBySize(1),
        color = Blitbuffer.COLOR_GRAY,
        background = Blitbuffer.COLOR_WHITE,
        inner_body,
    }
end

local function makeCoverThumb(filepath, fallback_title, max_w, max_h)
    return makeCoverThumbFromInfo(Meta.getBookInfoWithCover(filepath), fallback_title, max_w, max_h)
end

local function buildModeSwitcher(active_mode, tier, content_w, on_switch)
    local modes = getModesForTier(tier)
    local max_inline = (content_w >= Screen:scaleBySize(580)) and 6 or 5
    local inline_modes = {}
    local overflow_modes = {}
    if #modes > max_inline then
        for i = 1, max_inline - 1 do
            table.insert(inline_modes, modes[i])
        end
        for i = max_inline, #modes do
            table.insert(overflow_modes, modes[i])
        end
    else
        inline_modes = modes
    end

    local bar_items = { align = "center" }
    local gap = Screen:scaleBySize(10)
    for i, m in ipairs(inline_modes) do
        if i > 1 then
            table.insert(bar_items, HorizontalSpan:new{ width = gap })
        end
        local is_active = (m.id == active_mode)
        local mode_id = m.id
        local btn = Button:new{
            text = m.label,
            bordersize = 0,
            padding_left = Screen:scaleBySize(6),
            padding_right = Screen:scaleBySize(6),
            padding_top = Screen:scaleBySize(6),
            padding_bottom = Screen:scaleBySize(6),
            text_font_size = 16,
            text_font_bold = is_active,
            callback = function()
                if not is_active and on_switch then
                    on_switch(mode_id)
                end
            end,
        }
        if is_active then
            btn = VerticalGroup:new{
                align = "center",
                btn,
                LineWidget:new{
                    dimen = Geom:new{ w = btn:getSize().w, h = Screen:scaleBySize(2) },
                    background = themeAccent(),
                },
            }
        end
        table.insert(bar_items, btn)
    end

    if #overflow_modes > 0 then
        local active_in_overflow = false
        local active_overflow_label = nil
        for idx, om in ipairs(overflow_modes) do
            if om.id == active_mode then
                active_in_overflow = true
                active_overflow_label = om.label
            end
        end
        table.insert(bar_items, HorizontalSpan:new{ width = gap })
        local more_btn = Button:new{
            text = (active_overflow_label and (active_overflow_label .. " ▾")) or _("More ▾"),
            bordersize = 0,
            padding_left = Screen:scaleBySize(6),
            padding_right = Screen:scaleBySize(6),
            padding_top = Screen:scaleBySize(6),
            padding_bottom = Screen:scaleBySize(6),
            text_font_size = 16,
            text_font_bold = active_in_overflow,
            callback = function()
                local dlg
                local btns = {}
                for idx, om in ipairs(overflow_modes) do
                    local oid = om.id
                    local olabel = om.label
                    table.insert(btns, {
                        {
                            text = (oid == active_mode and "✓ " or "") .. olabel,
                            callback = function()
                                UIManager:close(dlg)
                                if oid ~= active_mode and on_switch then
                                    on_switch(oid)
                                end
                            end,
                        },
                    })
                end
                table.insert(btns, {
                    { text = _("Close"), callback = function() UIManager:close(dlg) end },
                })
                dlg = ButtonDialog:new{
                    title = _("More Views"),
                    buttons = btns,
                }
                UIManager:show(dlg)
            end,
        }
        if active_in_overflow then
            more_btn = VerticalGroup:new{
                align = "center",
                more_btn,
                LineWidget:new{
                    dimen = Geom:new{ w = more_btn:getSize().w, h = Screen:scaleBySize(2) },
                    background = Blitbuffer.COLOR_BLACK,
                },
            }
        end
        table.insert(bar_items, more_btn)
    end
    return CenterContainer:new{
        dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(42) },
        HorizontalGroup:new(bar_items),
    }
end

local function makeFooterPill(label, bold, cb)
    return Button:new{
        text = label,
        bordersize = Screen:scaleBySize(1),
        radius = Screen:scaleBySize(4),
        padding_left = Screen:scaleBySize(8),
        padding_right = Screen:scaleBySize(8),
        padding_top = Screen:scaleBySize(3),
        padding_bottom = Screen:scaleBySize(3),
        text_font_size = 13,
        text_font_bold = bold == true,
        callback = cb,
    }
end

local function buildUnreadToggle(on_toggle)
    local active = Store.isHideFinished()
    return makeFooterPill(
        active and _("Filter ✓") or _("Filter"),
        active,
        function()
            Store.setHideFinished(not active)
            if on_toggle then on_toggle() end
        end
    )
end

local function buildDebugBadge(tier, on_cycle)
    if not Store.isDebugMode() then return nil end
    local label = "[" .. (MODE_LABELS[tier] or tier) .. "]"
    return Button:new{
        text = label,
        bordersize = Screen:scaleBySize(1),
        radius = Screen:scaleBySize(4),
        padding_left = Screen:scaleBySize(6),
        padding_right = Screen:scaleBySize(6),
        padding_top = Screen:scaleBySize(2),
        padding_bottom = Screen:scaleBySize(2),
        text_font_size = 13,
        callback = function()
            Store.cycleDebugTier()
            if on_cycle then on_cycle() end
        end,
    }
end

local function makeFilterAction(on_toggle)
    local active = Store.isHideFinished()
    return {
        id = "filter",
        label = active and _("Filter ✓") or _("Filter"),
        menu_text = active and _("Filter: Unread Only (On)") or _("Filter: Unread Only (Off)"),
        widget = buildUnreadToggle(on_toggle),
        callback = function()
            Store.setHideFinished(not active)
            if on_toggle then on_toggle() end
        end,
    }
end

-- Live background-sync state shared between BookGauge and open UI screens so users
-- can see non-intrusive progress (e.g. "Sync 48/1000") and tap to view status / pause.
local _bg_sync_state = {
    active = false,
    cancel_requested = false,
    done = 0,
    total = 0,
    updated = 0,
    failed = 0,
    paused_for_reader = false,
    last_err = nil,
    provider_label = nil,
}
local _active_sync_pill_host = nil

local function getSyncPillLabel(unsynced_count)
    if _bg_sync_state.active then
        if _bg_sync_state.paused_for_reader then
            return _("Sync Paused")
        end
        return string.format(_("Sync %d/%d"), _bg_sync_state.done or 0, _bg_sync_state.total or 0)
    end
    if unsynced_count and unsynced_count > 0 then
        return string.format(_("Sync (%d)"), unsynced_count)
    end
    return nil
end

local function notifySyncProgressUI(completed)
    local host = _active_sync_pill_host
    if not host or not host.screen then return end
    if completed and host.on_refresh and not host.screen._closed then
        local refresh_fn = host.on_refresh
        local scr = host.screen
        pcall(UIManager.scheduleIn, UIManager, 0.25, function()
            if scr and not scr._closed then
                pcall(UIManager.close, UIManager, scr)
                pcall(refresh_fn)
            end
        end)
        return
    end
    if host.btn and type(host.btn.setText) == "function" then
        local lbl = _bg_sync_state.active and getSyncPillLabel(0) or _("Synced ✓")
        local cur_sz = type(host.btn.getSize) == "function" and host.btn:getSize() or nil
        local w = host.btn.width or (cur_sz and cur_sz.w) or nil
        pcall(host.btn.setText, host.btn, lbl, w)
        pcall(UIManager.setDirty, UIManager, host.screen, "ui")
    end
end

-- Universal responsive auto-fitting footer shared across GenreGridScreen, BookCardsScreen,
-- and AuthorsDirectoryScreen. Guarantees footer:getSize().w <= content_w by measuring
-- actual button widths and moving lower-priority actions into a compact "⋯" popup menu.
local function buildResponsiveFooter(opts)
    local content_w = opts.content_w or Screen:getWidth()
    local page = opts.page or 1
    local total_pages = opts.total_pages or 1
    local show_paging = (total_pages > 1)
    local actions = opts.actions or {}

    local function wOf(w)
        if not w or type(w.getSize) ~= "function" then return 0 end
        local sz = w:getSize()
        return (sz and sz.w) or 0
    end

    local prev_btn, page_btn, next_btn
    if show_paging then
        prev_btn = Button:new{
            text = _("← Prev"),
            bordersize = 0,
            enabled = page > 1,
            callback = opts.on_prev,
        }
        page_btn = Button:new{
            text = string.format(_("%d / %d"), page, total_pages),
            bordersize = 0,
            text_font_size = 15,
            enabled = total_pages > 1,
            callback = function()
                UIManager:show(SpinWidget:new{
                    title_text = _("Go to page"),
                    value = page,
                    value_min = 1,
                    value_max = total_pages,
                    ok_text = _("Go"),
                    callback = function(sp)
                        if opts.on_goto_page then
                            opts.on_goto_page(sp.value)
                        end
                    end,
                })
            end,
        }
        next_btn = Button:new{
            text = _("Next →"),
            bordersize = 0,
            enabled = page < total_pages,
            callback = opts.on_next,
        }
    end

    local close_btn = Button:new{
        text = _("Close"),
        bordersize = 0,
        callback = opts.on_close,
    }

    local nav_gap = Screen:scaleBySize(10)
    local gap = Screen:scaleBySize(8)

    local function computeMandatoryW(ng, g)
        if show_paging then
            return wOf(prev_btn) + ng + wOf(page_btn) + ng + wOf(next_btn) + g + wOf(close_btn)
        end
        return wOf(close_btn)
    end

    local candidates = {}
    for _, act in ipairs(actions) do
        local w = act.widget or makeFooterPill(act.label, act.bold, act.callback)
        table.insert(candidates, { act = act, widget = w, w = wOf(w) })
    end

    local overflow_actions = {}
    local more_btn = makeFooterPill("⋯", false, function()
        local dlg
        local btns = {}
        for _, act in ipairs(overflow_actions) do
            local cb = act.callback
            table.insert(btns, {
                {
                    text = act.menu_text or act.label,
                    callback = function()
                        UIManager:close(dlg)
                        if cb then cb() end
                    end,
                },
            })
        end
        table.insert(btns, {
            { text = _("Close"), callback = function() UIManager:close(dlg) end },
        })
        dlg = ButtonDialog:new{
            title = _("More Actions"),
            buttons = btns,
        }
        UIManager:show(dlg)
    end)
    local more_w = wOf(more_btn)

    local mandatory_w = computeMandatoryW(nav_gap, gap)
    if #candidates > 0 and (mandatory_w + more_w + gap) > content_w then
        nav_gap = Screen:scaleBySize(4)
        gap = Screen:scaleBySize(4)
        mandatory_w = computeMandatoryW(nav_gap, gap)
    end
    if #candidates > 0 and (mandatory_w + more_w + gap) > content_w then
        nav_gap = 2
        gap = 2
        mandatory_w = computeMandatoryW(nav_gap, gap)
    end

    local all_actions_w = 0
    for _, cand in ipairs(candidates) do
        all_actions_w = all_actions_w + cand.w + gap
    end

    local inline_widgets = {}
    if #candidates == 0 or (mandatory_w + all_actions_w) <= content_w then
        for _, cand in ipairs(candidates) do
            table.insert(inline_widgets, cand.widget)
        end
        if type(more_btn.free) == "function" then
            pcall(more_btn.free, more_btn)
        end
        more_btn = nil
    else
        local budget = content_w - mandatory_w - (more_w + gap)
        local used = 0
        for _, cand in ipairs(candidates) do
            local slot = cand.w + gap
            if used + slot <= budget then
                table.insert(inline_widgets, cand.widget)
                used = used + slot
            else
                table.insert(overflow_actions, cand.act)
                if type(cand.widget.free) == "function" then
                    pcall(cand.widget.free, cand.widget)
                end
            end
        end
        if #overflow_actions == 0 then
            if type(more_btn.free) == "function" then
                pcall(more_btn.free, more_btn)
            end
            more_btn = nil
        end
    end

    local footer_items = { align = "center" }
    local function pushWithGap(item, sp)
        if #footer_items > 0 and sp > 0 then
            table.insert(footer_items, HorizontalSpan:new{ width = sp })
        end
        table.insert(footer_items, item)
    end

    if show_paging then
        pushWithGap(prev_btn, 0)
        pushWithGap(page_btn, nav_gap)
        pushWithGap(next_btn, nav_gap)
    end
    for _, w in ipairs(inline_widgets) do
        pushWithGap(w, gap)
    end
    if more_btn then
        pushWithGap(more_btn, gap)
    end
    pushWithGap(close_btn, gap)

    local footer = HorizontalGroup:new(footer_items)
    footer._overflow_actions = overflow_actions
    footer._has_overflow = (more_btn ~= nil)
    return footer
end

-- Attach unified KOReader hardware keys + horizontal swipe paging to any screen widget.
local function attachPagingControls(widget)
    if Device:hasKeys() and Device.input and Device.input.group then
        local g = Device.input.group
        local key_events = {}
        if g.PgFwd then key_events.NextPage = { { g.PgFwd } } end
        if g.PgBack then key_events.PrevPage = { { g.PgBack } } end
        if g.Back then key_events.CloseScreen = { { g.Back } } end
        widget.key_events = key_events
    end
    widget.ges_events = {
        SwipePage = {
            GestureRange:new{
                ges = "swipe",
                range = widget.dimen,
            },
        },
    }
    function widget:onSwipePage(_, ges)
        if ges.direction == "west" then
            return self:onNextPage()
        elseif ges.direction == "east" then
            return self:onPrevPage()
        end
        return false
    end
    function widget:onCloseScreen()
        UIManager:close(self)
        if self.on_back then self.on_back() end
        return true
    end
end

-- =========================================================================
-- Screen 2: Borderless Modern Book Mood Rows
-- =========================================================================
local BookCardsScreen = InputContainer:extend{
    genre_label = "",
    books = nil,
    page = 1,
    per_page = 3,
    tier = "tier3",
    on_back = nil,
    active_mode = nil,
    on_switch_mode = nil,
    on_refresh = nil,
}

function BookCardsScreen:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.books = self.books or {}
    self.genre_label = self.genre_label or ""
    self._closed = false
    self.per_page = (Screen:getHeight() < Screen:getWidth()) and 2 or 3
    attachPagingControls(self)
    self:buildUI()
end

function BookCardsScreen:onCloseWidget()
    self._closed = true
    if _active_sync_pill_host and _active_sync_pill_host.screen == self then
        _active_sync_pill_host = nil
    end
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
end

function BookCardsScreen:onNextPage()
    local total = math.max(1, math.ceil(#self.books / self.per_page))
    if self.page < total then
        self.page = self.page + 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function BookCardsScreen:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function BookCardsScreen:buildRow(book, row_w, row_h, tier)
    local meta = Meta.parseBookMeta(book.path, true)
    local pad_v = Screen:scaleBySize(10)
    local gap_h = Screen:scaleBySize(12)
    local max_cover_h = math.max(Screen:scaleBySize(80), row_h - 2 * pad_v)
    -- Responsive 2:3 cover sizing: never exceeds 24% of row width on narrow phones
    local cover_w = math.min(Screen:scaleBySize(92), math.floor(row_w * 0.24), math.floor(max_cover_h * 0.68))
    local cover_h = math.min(max_cover_h, math.floor(cover_w * 1.52))
    local text_w = row_w - cover_w - gap_h

    local title_str = meta.title or book.name:gsub("%.[^%.]+$", "")
    local cover_widget = makeCoverThumbFromInfo(meta, title_str, cover_w, cover_h, true)
    local author_str = (meta.authors or ""):gsub("[\r\n]+", ", ")
    local series_badge = Meta.formatSeriesBadge(meta)
    local author_parts = {}
    if author_str ~= "" then table.insert(author_parts, author_str) end
    if series_badge then table.insert(author_parts, "[" .. series_badge .. "]") end
    local author_line = table.concat(author_parts, "  ·  ")
    local specs_str, sub_str, body_str = Meta.formatCardLines(meta, tier)

    -- Dedicated Read Status & Progress line (always visible, never ellipsized behind long author names)
    local pct = math.max(0, math.min(100, math.floor((tonumber(meta.percent_finished) or 0) + 0.5)))
    local rstat = meta.reading_status or (meta.is_finished and "finished" or (pct > 0 and "reading" or "unread"))
    local read_col = useColorUI() and hexColor("#1B6E3A", Blitbuffer.COLOR_BLACK) or Blitbuffer.COLOR_BLACK
    local prog_col = useColorUI() and hexColor("#1D5B8C", Blitbuffer.COLOR_BLACK) or Blitbuffer.COLOR_BLACK
    local status_widget
    if rstat == "finished" or meta.is_finished then
        status_widget = TextWidget:new{
            text = _("✓ Read"),
            face = Font:getFace("smallinfofont", 13),
            bold = true,
            fgcolor = read_col,
        }
    elseif rstat == "abandoned" then
        status_widget = TextWidget:new{
            text = pct > 0 and string.format(_("DNF (%d%%)"), pct) or _("DNF"),
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
        }
    elseif rstat == "on_hold" then
        status_widget = TextWidget:new{
            text = pct > 0 and string.format(_("On Hold (%d%%)"), pct) or _("On Hold"),
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
        }
    elseif pct > 0 then
        local bar_w = math.min(Screen:scaleBySize(64), math.floor(text_w * 0.28))
        local bar_h = Screen:scaleBySize(5)
        local fill_w = math.max(Screen:scaleBySize(3), math.floor(bar_w * (pct / 100)))
        local track = FrameContainer:new{
            width = bar_w,
            height = bar_h,
            bordersize = 0,
            padding = 0,
            margin = 0,
            background = Blitbuffer.COLOR_LIGHT_GRAY,
            LeftContainer:new{
                dimen = Geom:new{ w = bar_w, h = bar_h },
                LineWidget:new{
                    dimen = Geom:new{ w = fill_w, h = bar_h },
                    background = prog_col,
                },
            },
        }
        status_widget = HorizontalGroup:new{
            align = "center",
            TextWidget:new{
                text = string.format(_("Reading · %d%%"), pct),
                face = Font:getFace("smallinfofont", 13),
                bold = true,
                fgcolor = prog_col,
            },
            HorizontalSpan:new{ width = Screen:scaleBySize(8) },
            track,
        }
    else
        status_widget = TextWidget:new{
            text = _("Unread"),
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
        }
    end

    local col_items = { align = "left" }
    table.insert(col_items, TextBoxWidget:new{
        text = title_str,
        face = Font:getFace("cfont", 18),
        bold = true,
        width = text_w,
        height = Screen:scaleBySize(26),
        height_overflow_show_ellipsis = true,
    })
    if author_line ~= "" then
        table.insert(col_items, TextBoxWidget:new{
            text = author_line,
            face = Font:getFace("smallinfofont", 14),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
            width = text_w,
            height = Screen:scaleBySize(20),
            height_overflow_show_ellipsis = true,
        })
    end
    table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(3) })
    table.insert(col_items, status_widget)
    if specs_str ~= "" then
        table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(4) })
        local specs_fg = (tier == "tier3" and meta.effort) and themeEffortColor(meta.effort) or Blitbuffer.COLOR_BLACK
        table.insert(col_items, TextBoxWidget:new{
            text = specs_str,
            face = Font:getFace("smallinfofont", 13),
            bold = true,
            fgcolor = specs_fg,
            width = text_w,
        })
    end
    if sub_str ~= "" then
        table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(2) })
        table.insert(col_items, TextBoxWidget:new{
            text = sub_str,
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
            width = text_w,
        })
    end
    if body_str ~= "" then
        table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(5) })
        table.insert(col_items, TextBoxWidget:new{
            text = body_str,
            face = Font:getFace("smallinfofont", 14),
            width = text_w,
            height = math.max(Screen:scaleBySize(38), cover_h - Screen:scaleBySize(112)),
            height_adjust = true,
            height_overflow_show_ellipsis = true,
        })
    end
    local col = VerticalGroup:new(col_items)

    local row_content = FrameContainer:new{
        width = row_w,
        height = row_h,
        bordersize = 0,
        padding_top = pad_v,
        padding_bottom = pad_v,
        padding_left = 0,
        padding_right = 0,
        background = Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            align = "top",
            cover_widget,
            HorizontalSpan:new{ width = gap_h },
            TopContainer:new{
                dimen = Geom:new{ w = text_w, h = cover_h },
                LeftContainer:new{
                    dimen = Geom:new{ w = text_w, h = math.min(cover_h, col:getSize().h) },
                    col,
                },
            },
        },
    }

    local btn = InputContainer:new{
        dimen = Geom:new{ w = row_w, h = row_h },
        row_content,
    }
    btn.ges_events = {
        TapOpen = {
            GestureRange:new{
                ges = "tap",
                range = function() return btn.dimen end,
            },
        },
        HoldPreview = {
            GestureRange:new{
                ges = "hold",
                range = function() return btn.dimen end,
            },
        },
    }
    btn.onTapOpen = function()
        UIManager:close(self)
        ReaderUI:showReader(book.path)
    end
    btn.onHoldPreview = function()
        local colls = Meta.getCollectionsForBook(book.path)
        local series_books = (meta.series and meta.series ~= "")
            and Meta.getBooksInSeries(Store.getBooksRoot(), meta.series) or {}
        local lines = { title_str }
        if author_str ~= "" then table.insert(lines, "by " .. author_str) end
        if series_badge then
            local s_info = "Series: " .. series_badge
            if #series_books > 1 then
                s_info = s_info .. string.format(" (%d in library)", #series_books)
            end
            table.insert(lines, s_info)
        end
        if specs_str ~= "" then table.insert(lines, "\n" .. specs_str) end
        if sub_str ~= "" then table.insert(lines, sub_str) end
        if body_str ~= "" then table.insert(lines, "\n" .. body_str) end
        table.insert(lines, "\nCollections: " .. (#colls > 0 and table.concat(colls, " · ") or "None"))
        local status_str = "Unread"
        if meta.is_finished then
            status_str = "Finished"
        elseif meta.percent_finished and meta.percent_finished > 0 then
            status_str = string.format("In Progress (%d%%)", meta.percent_finished)
        end
        table.insert(lines, "Status: " .. status_str)

        local dlg
        local row1 = {
            {
                text = _("Open Book"),
                callback = function()
                    UIManager:close(dlg)
                    UIManager:close(self)
                    ReaderUI:showReader(book.path)
                end,
            },
            {
                text = _("Collections"),
                callback = function()
                    UIManager:close(dlg)
                    self:showCollectionPicker(book.path, title_str)
                end,
            },
        }
        local row2 = {}
        if #series_books > 0 then
            table.insert(row2, {
                text = string.format(_("View Series (%d)"), #series_books),
                callback = function()
                    UIManager:close(dlg)
                    UIManager:close(self)
                    UIManager:show(BookCardsScreen:new{
                        genre_label = meta.series,
                        books = series_books,
                        tier = tier,
                        on_back = self.on_refresh,
                        on_refresh = self.on_refresh,
                    })
                end,
            })
        end
        table.insert(row2, {
            text = _("Re-Sync Book"),
            callback = function()
                UIManager:close(dlg)
                Store.clearBookEnrichment(book.path)
                Meta.invalidateCache()
                local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
                local function finishSingle(res, err)
                    Meta.invalidateCache()
                    if res then
                        UIManager:show(InfoMessage:new{
                            text = string.format(_("Re-synced '%s'."), title_str),
                            timeout = 2,
                        })
                        if not self._closed and self.on_refresh then
                            UIManager:close(self)
                            self.on_refresh()
                        end
                    else
                        UIManager:show(InfoMessage:new{
                            text = string.format(_("Re-sync failed for '%s':\n%s"), title_str, tostring(err)),
                        })
                    end
                end
                local function doSingle()
                    local ok_trap, Trapper = pcall(require, "ui/trapper")
                    if ok_trap and Trapper and type(Trapper.wrap) == "function" then
                        Trapper:wrap(function()
                            pcall(Trapper.info, Trapper, string.format(_("Re-syncing '%s'..."), title_str))
                            local ok_e, res, err = pcall(Enrich.enrichBook, book.path, title_str, meta.authors)
                            pcall(Trapper.reset, Trapper)
                            if not ok_e then
                                logError("BookGauge single re-sync error:", res)
                                finishSingle(nil, _("Unexpected error during sync"))
                            else
                                finishSingle(res, err)
                            end
                        end)
                    else
                        local ok_e, res, err = pcall(Enrich.enrichBook, book.path, title_str, meta.authors)
                        if not ok_e then
                            logError("BookGauge single re-sync error:", res)
                            finishSingle(nil, _("Unexpected error during sync"))
                        else
                            finishSingle(res, err)
                        end
                    end
                end
                if ok_nm and NetworkMgr and type(NetworkMgr.runWhenOnline) == "function" then
                    NetworkMgr:runWhenOnline(doSingle)
                else
                    doSingle()
                end
            end,
        })
        table.insert(row2, {
            text = _("Close"),
            callback = function() UIManager:close(dlg) end,
        })
        dlg = ButtonDialog:new{
            title = table.concat(lines, "\n"),
            buttons = { row1, row2 },
        }
        UIManager:show(dlg)
        return true
    end
    return btn
end

local function showSearchDialog(on_back_cb, tier, switch_cb, parent_screen)
    local dlg
    dlg = InputDialog:new{
        title = _("Search Library"),
        input_hint = _("Title, author, series, genre, or mood"),
        buttons = {
            {
                { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local q = (dlg:getInputText() or ""):match("^%s*(.-)%s*$")
                        UIManager:close(dlg)
                        if q == "" then return end
                        local all = Meta.getLibraryBooks(Store.getBooksRoot())
                        local hits = Meta.searchBooks(all, q)
                        if parent_screen then
                            UIManager:close(parent_screen)
                        end
                        UIManager:show(BookCardsScreen:new{
                            genre_label = string.format(_("Search: %s"), q),
                            books = hits,
                            tier = tier,
                            on_back = on_back_cb,
                            on_switch_mode = switch_cb,
                            on_refresh = on_back_cb,
                        })
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

local function showSurpriseDialog(matches, on_back_cb, tier, switch_cb, prev_idx, parent_screen)
    if type(matches) ~= "table" or #matches == 0 then
        UIManager:show(InfoMessage:new{ text = _("No books match those filters.") })
        return
    end
    math.randomseed(os.time() + (prev_idx or 0) * 17)
    local idx = math.random(1, #matches)
    if #matches > 1 and idx == prev_idx then
        idx = (idx % #matches) + 1
    end
    local b = matches[idx]
    local m = Meta.parseBookMeta(b.path, false)
    local title_str = m.title or b.name:gsub("%.[^%.]+$", "")
    local author_str = Meta.normalizeAuthorName(m.authors)
    local lines = { title_str }
    if author_str ~= "" and author_str ~= "Unknown Author" then
        table.insert(lines, "by " .. author_str)
    end
    local details = {}
    if m.pacing then table.insert(details, m.pacing) end
    if m.effort then table.insert(details, "Effort: " .. m.effort) end
    if m.length_label then table.insert(details, m.length_label) end
    if #details > 0 then
        table.insert(lines, "")
        table.insert(lines, table.concat(details, " · "))
    end
    if m.mood and m.mood ~= "" then
        table.insert(lines, "")
        table.insert(lines, m.mood)
    end
    local dlg
    dlg = ButtonDialog:new{
        title = table.concat(lines, "\n"),
        buttons = {
            {
                {
                    text = _("Open Book"),
                    callback = function()
                        UIManager:close(dlg)
                        if parent_screen then
                            UIManager:close(parent_screen)
                        end
                        ReaderUI:showReader(b.path)
                    end,
                },
                {
                    text = _("Try Another"),
                    enabled = #matches > 1,
                    callback = function()
                        UIManager:close(dlg)
                        showSurpriseDialog(matches, on_back_cb, tier, switch_cb, idx, parent_screen)
                    end,
                },
            },
            {
                {
                    text = string.format(_("View All (%d)"), #matches),
                    callback = function()
                        UIManager:close(dlg)
                        if parent_screen then
                            UIManager:close(parent_screen)
                        end
                        UIManager:show(BookCardsScreen:new{
                            genre_label = _("Mood Picker Results"),
                            books = matches,
                            tier = tier,
                            on_back = on_back_cb,
                            on_switch_mode = switch_cb,
                            on_refresh = on_back_cb,
                        })
                    end,
                },
                {
                    text = _("Close"),
                    callback = function() UIManager:close(dlg) end,
                },
            },
        },
    }
    UIManager:show(dlg)
end

local function showMoodPickerDialog(on_back_cb, tier, switch_cb, state, parent_screen)
    local root = Store.getBooksRoot()
    local all_books = Meta.collectBooks(root)
    local avail_genres = Meta.getAvailableGenres(all_books)
    state = state or {
        status = "all",
        genre = "any",
        effort = "any",
        pace = "any",
        length = "any",
    }

    local STATUS_OPTS = {
        { id = "all",      label = "Any" },
        { id = "unread",   label = "Unread" },
        { id = "reading",  label = "Currently Reading" },
        { id = "on_hold",  label = "On Hold / DNF" },
        { id = "finished", label = "Finished" },
    }
    local EFFORT_OPTS = {
        { id = "any",    label = "Any" },
        { id = "easy",   label = "Light & Easy (1–2/5)" },
        { id = "medium", label = "Moderate (3/5)" },
        { id = "dense",  label = "Deep & Dense (4–5/5)" },
    }
    local PACE_OPTS = {
        { id = "any",              label = "Any" },
        { id = "Fast Pace",        label = "Fast" },
        { id = "Medium-Fast Pace", label = "Medium-Fast" },
        { id = "Steady Pace",      label = "Steady" },
        { id = "Slow-Burn",        label = "Slow-Burn" },
    }
    local LENGTH_OPTS = {
        { id = "any",               label = "Any" },
        { id = "Quick (<200p)",     label = "Short (<200 pages)" },
        { id = "Medium (200–450p)", label = "Medium (200–450p)" },
        { id = "Long (450–700p)",   label = "Long (450–700p)" },
        { id = "Epic (700p+)",      label = "Epic (700+ pages)" },
    }
    local GENRE_OPTS = { { id = "any", label = "Any" } }
    for _, g in ipairs(avail_genres) do
        table.insert(GENRE_OPTS, { id = g, label = g })
    end

    local function findLabel(opts, cur_id)
        for _, o in ipairs(opts) do
            if o.id == cur_id then return o.label end
        end
        return opts[1].label
    end

    local function countForOption(field_key, opt_id)
        local probe = {
            status = state.status,
            genre  = state.genre,
            effort = state.effort,
            pace   = state.pace,
            length = state.length,
        }
        probe[field_key] = opt_id
        return #Meta.filterBooksByCriteria(all_books, probe)
    end

    local function renderDialog()
        local matches = Meta.filterBooksByCriteria(all_books, state)
        local dlg
        local function reopen()
            UIManager:close(dlg)
            renderDialog()
        end

        local function openOptionPicker(picker_title, opts, field_key)
            UIManager:close(dlg)
            local picker_dlg
            local use_two_cols = #opts > 6
            local btn_rows = {}
            local cur_row = {}
            for _, o in ipairs(opts) do
                local cnt = countForOption(field_key, o.id)
                local prefix = (state[field_key] == o.id) and "✓ " or ""
                local btn = {
                    text = string.format("%s%s (%d)", prefix, o.label, cnt),
                    enabled = (o.id == "any" or o.id == "all" or state[field_key] == o.id or cnt > 0),
                    callback = function()
                        state[field_key] = o.id
                        UIManager:close(picker_dlg)
                        renderDialog()
                    end,
                }
                if use_two_cols then
                    table.insert(cur_row, btn)
                    if #cur_row == 2 then
                        table.insert(btn_rows, cur_row)
                        cur_row = {}
                    end
                else
                    table.insert(btn_rows, { btn })
                end
            end
            if #cur_row > 0 then
                table.insert(btn_rows, cur_row)
            end
            table.insert(btn_rows, {
                {
                    text = _("← Back"),
                    callback = function()
                        UIManager:close(picker_dlg)
                        renderDialog()
                    end,
                },
            })
            picker_dlg = ButtonDialog:new{
                title = picker_title,
                buttons = btn_rows,
            }
            UIManager:show(picker_dlg)
        end

        dlg = ButtonDialog:new{
            title = string.format(_("Filter & Discover — %d matching %s"),
                #matches, #matches == 1 and "book" or "books"),
            buttons = {
                {
                    {
                        text = _("Read Status: ") .. findLabel(STATUS_OPTS, state.status) .. " ▾",
                        callback = function() openOptionPicker(_("Choose Read Status"), STATUS_OPTS, "status") end,
                    },
                    {
                        text = _("Genre: ") .. findLabel(GENRE_OPTS, state.genre) .. " ▾",
                        callback = function() openOptionPicker(_("Choose Genre"), GENRE_OPTS, "genre") end,
                    },
                },
                {
                    {
                        text = _("Difficulty: ") .. findLabel(EFFORT_OPTS, state.effort) .. " ▾",
                        callback = function() openOptionPicker(_("Choose Difficulty"), EFFORT_OPTS, "effort") end,
                    },
                    {
                        text = _("Pace: ") .. findLabel(PACE_OPTS, state.pace) .. " ▾",
                        callback = function() openOptionPicker(_("Choose Pace"), PACE_OPTS, "pace") end,
                    },
                },
                {
                    {
                        text = _("Book Length: ") .. findLabel(LENGTH_OPTS, state.length) .. " ▾",
                        callback = function() openOptionPicker(_("Choose Book Length"), LENGTH_OPTS, "length") end,
                    },
                    {
                        text = _("Reset Filters"),
                        callback = function()
                            state = { status = "all", genre = "any", effort = "any", pace = "any", length = "any" }
                            reopen()
                        end,
                    },
                },
                {
                    {
                        text = string.format(_("Show Matching (%d)"), #matches),
                        enabled = #matches > 0,
                        callback = function()
                            UIManager:close(dlg)
                            if parent_screen then
                                UIManager:close(parent_screen)
                            end
                            UIManager:show(BookCardsScreen:new{
                                genre_label = _("Filtered Books"),
                                books = matches,
                                tier = tier,
                                on_back = on_back_cb,
                                on_switch_mode = switch_cb,
                                on_refresh = on_back_cb,
                            })
                        end,
                    },
                    {
                        text = _("Surprise Me!"),
                        enabled = #matches > 0,
                        callback = function()
                            UIManager:close(dlg)
                            showSurpriseDialog(matches, on_back_cb, tier, switch_cb, nil, parent_screen)
                        end,
                    },
                },
                {
                    { text = _("Close"), callback = function() UIManager:close(dlg) end },
                },
            },
        }
        UIManager:show(dlg)
    end
    renderDialog()
end

function BookCardsScreen:saveAsCollection()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local default_name = tostring(self.genre_label or "BookGauge Selection"):gsub("%s*%(%d+%)$", "")
    local dlg
    dlg = InputDialog:new{
        title = _("Save as KOReader Collection"),
        input = default_name,
        input_hint = _("Collection name"),
        buttons = {
            {
                { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local name = (dlg:getInputText() or ""):match("^%s*(.-)%s*$")
                        UIManager:close(dlg)
                        if name == "" then return end
                        local count = 0
                        local ok_op, err_op = xpcall(function()
                            if not (ReadCollection.coll and ReadCollection.coll[name]) then
                                ReadCollection:addCollection(name)
                            end
                            for _, b in ipairs(self.books or {}) do
                                if b and b.path and b.path ~= "" then
                                    ReadCollection:addItem(b.path, name)
                                    count = count + 1
                                end
                            end
                            ReadCollection:write()
                        end, debug.traceback)
                        if not ok_op then
                            logError("BookGauge save collection error:", err_op)
                            UIManager:show(InfoMessage:new{ text = _("Could not save collection. Please try again.") })
                        else
                            UIManager:show(InfoMessage:new{
                                text = string.format(_("Saved %d books to collection '%s'\n(visible in KOReader, SimpleUI & ZenOS)."), count, name),
                                timeout = 3,
                            })
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function BookCardsScreen:showSortPicker()
    local dlg
    local function applySort(mode)
        UIManager:close(dlg)
        if not self._orig_books then
            self._orig_books = {}
            for i, b in ipairs(self.books) do self._orig_books[i] = b end
        end
        self._sort_mode = mode
        self.books = Meta.sortBooks(self._orig_books, mode)
        self.page = 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    local cur = self._sort_mode or "default"
    local function opt(id, label)
        return { { text = (cur == id and "✓ " or "") .. label, callback = function() applySort(id) end } }
    end
    dlg = ButtonDialog:new{
        title = _("Sort Books"),
        buttons = {
            opt("default",  _("Default Order")),
            opt("title",    _("Title (A–Z)")),
            opt("author",   _("Author (A–Z)")),
            opt("length",   _("Reading Time (Shortest first)")),
            opt("effort",   _("Effort to Read (Easiest first)")),
            opt("progress", _("Reading Progress (Highest first)")),
            { { text = _("Cancel"), callback = function() UIManager:close(dlg) end } },
        },
    }
    UIManager:show(dlg)
end

function BookCardsScreen:showCollectionPicker(filepath, title_str, page)
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local coll_names = {}
    for name in pairs(ReadCollection.coll or {}) do
        table.insert(coll_names, name)
    end
    table.sort(coll_names, function(a, b)
        local af, bf = (a:lower() == "favorites"), (b:lower() == "favorites")
        if af ~= bf then return af end
        return a:lower() < b:lower()
    end)

    local per_page = 8
    local total_pages = math.max(1, math.ceil(#coll_names / per_page))
    local cur_page = math.max(1, math.min(page or 1, total_pages))
    local start_i = (cur_page - 1) * per_page + 1
    local end_i = math.min(#coll_names, start_i + per_page - 1)

    local norm_path = Store.normalizePath(filepath) or filepath
    local picker
    local btns = {}
    for idx = start_i, end_i do
        local name = coll_names[idx]
        local coll_tbl = ReadCollection.coll and ReadCollection.coll[name]
        local in_coll = coll_tbl and (coll_tbl[filepath] ~= nil or coll_tbl[norm_path] ~= nil)
        local display_name = (name:lower() == "favorites") and _("Favorites") or name
        table.insert(btns, {
            {
                text = (in_coll and "✓ " or "+ ") .. display_name,
                callback = function()
                    UIManager:close(picker)
                    local ok_op, err_op = xpcall(function()
                        if in_coll then
                            ReadCollection:removeItem(norm_path, name)
                            if norm_path ~= filepath then
                                ReadCollection:removeItem(filepath, name)
                            end
                        else
                            ReadCollection:addItem(norm_path, name)
                        end
                        ReadCollection:write({ [name] = true })
                    end, debug.traceback)
                    if not ok_op then
                        logError("BookGauge collection error:", err_op)
                        UIManager:show(InfoMessage:new{ text = _("Could not update collection. Please try again.") })
                        return
                    end
                    UIManager:show(InfoMessage:new{
                        text = in_coll
                            and string.format(_("Removed from '%s'."), name)
                            or string.format(_("Added to '%s'."), name),
                    })
                end,
            },
        })
    end
    if total_pages > 1 then
        table.insert(btns, {
            {
                text = _("← Prev"),
                enabled = cur_page > 1,
                callback = function()
                    UIManager:close(picker)
                    self:showCollectionPicker(filepath, title_str, cur_page - 1)
                end,
            },
            {
                text = string.format(_("Page %d / %d"), cur_page, total_pages),
                enabled = false,
            },
            {
                text = _("Next →"),
                enabled = cur_page < total_pages,
                callback = function()
                    UIManager:close(picker)
                    self:showCollectionPicker(filepath, title_str, cur_page + 1)
                end,
            },
        })
    end
    table.insert(btns, {
        {
            text = _("+ New Collection..."),
            callback = function()
                UIManager:close(picker)
                local ndlg
                ndlg = InputDialog:new{
                    title = _("New Collection (shared with SimpleUI & Bookshelf)"),
                    input_hint = _("e.g., Cozy Night Reads"),
                    buttons = {
                        {
                            { text = _("Cancel"), callback = function() UIManager:close(ndlg) end },
                            {
                                text = _("Create & Add"),
                                is_enter_default = true,
                                callback = function()
                                    local new_name = (ndlg:getInputText() or ""):match("^%s*(.-)%s*$")
                                    UIManager:close(ndlg)
                                    if new_name ~= "" then
                                        local ok_op, err_op = xpcall(function()
                                            if not (ReadCollection.coll and ReadCollection.coll[new_name]) then
                                                ReadCollection:addCollection(new_name)
                                            end
                                            ReadCollection:addItem(norm_path, new_name)
                                            ReadCollection:write({ [new_name] = true })
                                        end, debug.traceback)
                                        if not ok_op then
                                            logError("BookGauge collection error:", err_op)
                                            UIManager:show(InfoMessage:new{ text = _("Could not create collection. Please try again.") })
                                        else
                                            UIManager:show(InfoMessage:new{
                                                text = string.format(_("Added '%s' to '%s'."), title_str, new_name),
                                            })
                                        end
                                    end
                                end,
                            },
                        },
                    },
                }
                UIManager:show(ndlg)
                ndlg:onShowKeyboard()
            end,
        },
        {
            text = _("Cancel"),
            callback = function() UIManager:close(picker) end,
        },
    })
    picker = ButtonDialog:new{
        title = _("Collections for: ") .. title_str,
        buttons = btns,
    }
    UIManager:show(picker)
end

function BookCardsScreen:buildUI()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
    local tier = self.tier or resolveActiveTier(Store.getBooksRoot())
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local show_basic_banner = (not Store.isHideBanner()) and (tier == "tier1")
    local lay = computeResponsiveLayout(sw, sh, {
        kind = "cards",
        has_header = true,
        has_switcher = self.on_switch_mode ~= nil,
        has_banner = show_basic_banner,
        extra_v_dp = 10,
    })
    local margin_h = lay.margin_h
    local margin_v = lay.margin_v
    local content_w = lay.content_w
    local header_h = lay.header_h
    local switcher_h = lay.switcher_h
    local banner_h = lay.banner_h
    local footer_h = lay.footer_h
    local avail_h = lay.avail_h
    self.per_page = lay.per_page
    local row_h = lay.row_h
    local total_pages = math.max(1, math.ceil(#self.books / self.per_page))
    if self.page > total_pages then self.page = total_pages end
    if self.page < 1 then self.page = 1 end

    local start_idx = (self.page - 1) * self.per_page + 1
    local end_idx = math.min(#self.books, start_idx + self.per_page - 1)

    local header_items = { align = "center" }
    if self.on_back then
        table.insert(header_items, Button:new{
            text = _("← Back"),
            bordersize = 0,
            padding_left = 0,
            padding_right = Screen:scaleBySize(6),
            callback = function()
                UIManager:close(self)
                self.on_back()
            end,
        })
        table.insert(header_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    end
    table.insert(header_items, TextWidget:new{
        text = self.genre_label .. " (" .. tostring(#self.books) .. ")",
        face = Font:getFace("cfont", 19),
        bold = true,
        max_width = math.max(Screen:scaleBySize(120), content_w - Screen:scaleBySize(190)),
    })
    local header = HorizontalGroup:new(header_items)

    local rows = { align = "left" }
    if #self.books == 0 then
        table.insert(rows, CenterContainer:new{
            dimen = Geom:new{ w = content_w, h = avail_h },
            TextWidget:new{
                text = Store.isHideFinished() and _("No unread books here.") or _("No books here yet."),
                face = Font:getFace("smallinfofont", 16),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
            },
        })
    else
        for i = start_idx, end_idx do
            table.insert(rows, self:buildRow(self.books[i], content_w, row_h, tier))
            if i < end_idx then
                table.insert(rows, LineWidget:new{
                    dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                })
            end
        end
    end
    local rows_group = VerticalGroup:new(rows)

    local footer_actions = {
        {
            id = "filter",
            label = Store.isHideFinished() and _("Filter ✓") or _("Filter"),
            menu_text = Store.isHideFinished() and _("Filter & Discover (Unread On)") or _("Filter & Discover"),
            callback = function()
                local refresh_cb = self.on_refresh
                local sw_cb = self.on_switch_mode
                showMoodPickerDialog(function()
                    if refresh_cb then refresh_cb() end
                end, tier, sw_cb, nil, self)
            end,
        },
        {
            id = "search",
            label = _("Search"),
            menu_text = _("Search Library"),
            callback = function()
                local refresh_cb = self.on_refresh
                local sw_cb = self.on_switch_mode
                showSearchDialog(function()
                    if refresh_cb then refresh_cb() end
                end, tier, sw_cb, self)
            end,
        },
    }
    if #self.books > 1 then
        table.insert(footer_actions, {
            id = "sort",
            label = _("Sort"),
            menu_text = _("Sort Books"),
            callback = function() self:showSortPicker() end,
        })
    end
    if #self.books > 0 then
        table.insert(footer_actions, {
            id = "save_coll",
            label = _("Save"),
            menu_text = _("Save List as Collection"),
            callback = function() self:saveAsCollection() end,
        })
    end
    if (_bg_sync_state.active or (self.unsynced_count and self.unsynced_count > 0)) and self.on_sync then
        local sync_lbl = getSyncPillLabel(self.unsynced_count)
        local sync_cb = function() self.on_sync() end
        local sync_btn = makeFooterPill(sync_lbl, _bg_sync_state.active, sync_cb)
        _active_sync_pill_host = { btn = sync_btn, screen = self, on_refresh = self.on_refresh }
        table.insert(footer_actions, {
            id = "sync",
            label = sync_lbl,
            menu_text = sync_lbl,
            widget = sync_btn,
            callback = sync_cb,
        })
    end
    local dbg_btn = buildDebugBadge(tier, function()
        self.tier = resolveActiveTier(Store.getBooksRoot())
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end)
    if dbg_btn then
        table.insert(footer_actions, {
            id = "debug",
            label = dbg_btn.text,
            menu_text = _("Switch Preview Mode: ") .. tostring(dbg_btn.text or ""),
            widget = dbg_btn,
            callback = dbg_btn.callback,
        })
    end
    local footer = buildResponsiveFooter({
        content_w = content_w,
        page = self.page,
        total_pages = total_pages,
        on_prev = function() self:onPrevPage() end,
        on_next = function() self:onNextPage() end,
        on_goto_page = function(target_page)
            self.page = target_page
            self:buildUI()
            UIManager:setDirty(self, "ui")
        end,
        on_close = function() UIManager:close(self) end,
        actions = footer_actions,
    })

    local root_items = { align = "left" }
    if self.on_switch_mode then
        table.insert(root_items, buildModeSwitcher(self.active_mode, tier, content_w, function(mode_id)
            UIManager:close(self)
            self.on_switch_mode(mode_id)
        end))
        table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    end
    table.insert(root_items, LeftContainer:new{ dimen = Geom:new{ w = content_w, h = header_h }, header })
    table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    if show_basic_banner then
        table.insert(root_items, CenterContainer:new{
            dimen = Geom:new{ w = content_w, h = banner_h },
            TextWidget:new{
                text = _("Tip: Add Hardcover or AI key in Tools for Mood, Pace & Series"),
                face = Font:getFace("smallinfofont", 12),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = content_w,
            },
        })
        table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    end
    table.insert(root_items, TopContainer:new{ dimen = Geom:new{ w = content_w, h = avail_h }, rows_group })
    table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    table.insert(root_items, CenterContainer:new{ dimen = Geom:new{ w = content_w, h = footer_h }, footer })

    self[1] = FrameContainer:new{
        width = sw,
        height = sh,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding_left = margin_h,
        padding_right = margin_h,
        padding_top = margin_v,
        padding_bottom = margin_v,
        VerticalGroup:new(root_items),
    }
end


-- =========================================================================
-- Screen 1: Modern Borderless 2-Column Category Grid with Cover Strips
-- =========================================================================
local GenreGridScreen = InputContainer:extend{
    title = "",
    entries = nil,
    page = 1,
    per_page = 6,
    tier = "tier3",
    on_back = nil,
    active_mode = "genres",
    on_switch_mode = nil,
    on_tier_changed = nil,
    on_refresh = nil,
}

function GenreGridScreen:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.entries = self.entries or {}
    self.title = self.title or ""
    self.view_style = self.view_style or Store.getViewStyle(self.active_mode)
    attachPagingControls(self)
    self:buildUI()
end

function GenreGridScreen:onCloseWidget()
    if _active_sync_pill_host and _active_sync_pill_host.screen == self then
        _active_sync_pill_host = nil
    end
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
end

function GenreGridScreen:onNextPage()
    local total = math.max(1, math.ceil(#self.entries / self.per_page))
    if self.page < total then
        self.page = self.page + 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function GenreGridScreen:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function GenreGridScreen:buildGenreTile(entry, tile_w, tile_h)
    local thumb_gap = Screen:scaleBySize(5)
    local max_thumbs = math.min(3, #entry.books)
    local thumb_w = math.floor((tile_w - Screen:scaleBySize(16) - (max_thumbs - 1) * thumb_gap) / 3)
    local thumb_h = math.floor(tile_h * 0.62)

    local strip_items = { align = "center" }
    for i = 1, max_thumbs do
        if i > 1 then
            table.insert(strip_items, HorizontalSpan:new{ width = thumb_gap })
        end
        local b = entry.books[i]
        table.insert(strip_items, makeCoverThumb(b.path, b.name:gsub("%.[^%.]+$", ""), thumb_w, thumb_h))
    end
    local strip = HorizontalGroup:new(strip_items)

    local tile_body = VerticalGroup:new{
        align = "center",
        CenterContainer:new{ dimen = Geom:new{ w = tile_w, h = thumb_h }, strip },
        VerticalSpan:new{ width = Screen:scaleBySize(8) },
        TextBoxWidget:new{
            text = entry.label,
            face = Font:getFace("cfont", 17),
            bold = true,
            width = tile_w - Screen:scaleBySize(8),
            alignment = "center",
            height = Screen:scaleBySize(24),
            height_overflow_show_ellipsis = true,
        },
        TextBoxWidget:new{
            text = entry.subtitle,
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
            width = tile_w - Screen:scaleBySize(8),
            alignment = "center",
        },
    }

    local tile_frame = FrameContainer:new{
        width = tile_w,
        height = tile_h,
        bordersize = 0,
        padding = Screen:scaleBySize(6),
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{ dimen = Geom:new{ w = tile_w - Screen:scaleBySize(12), h = tile_h - Screen:scaleBySize(12) }, tile_body },
    }

    local btn = InputContainer:new{
        dimen = Geom:new{ w = tile_w, h = tile_h },
        tile_frame,
    }
    btn.ges_events = {
        TapGenre = {
            GestureRange:new{
                ges = "tap",
                range = function() return btn.dimen end,
            },
        },
    }
    btn.onTapGenre = function()
        local ok, err = xpcall(function()
            UIManager:close(self)
            entry.on_select()
        end, debug.traceback)
        if not ok then
            logError("BookGauge category select error:", err)
            UIManager:show(InfoMessage:new{ text = _("Could not open this category. Check crash.log for details.") })
        end
    end
    return btn
end

function GenreGridScreen:buildListRow(entry, row_w, row_h)
    local label_w = math.floor(row_w * 0.56)
    local sub_w = row_w - label_w - Screen:scaleBySize(12)
    local row_body = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ w = label_w, h = row_h },
            TextWidget:new{
                text = entry.label,
                face = Font:getFace("cfont", 17),
                bold = true,
                max_width = label_w,
            },
        },
        HorizontalSpan:new{ width = Screen:scaleBySize(12) },
        LeftContainer:new{
            dimen = Geom:new{ w = sub_w, h = row_h },
            TextWidget:new{
                text = entry.subtitle or "",
                face = Font:getFace("smallinfofont", 14),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = sub_w,
            },
        },
    }
    local row_frame = FrameContainer:new{
        width = row_w,
        height = row_h,
        bordersize = 0,
        padding_left = Screen:scaleBySize(4),
        padding_right = Screen:scaleBySize(4),
        padding_top = 0,
        padding_bottom = 0,
        background = Blitbuffer.COLOR_WHITE,
        row_body,
    }
    local btn = InputContainer:new{
        dimen = Geom:new{ w = row_w, h = row_h },
        row_frame,
    }
    btn.ges_events = {
        TapGenre = {
            GestureRange:new{
                ges = "tap",
                range = function() return btn.dimen end,
            },
        },
    }
    btn.onTapGenre = function()
        local ok, err = xpcall(function()
            UIManager:close(self)
            entry.on_select()
        end, debug.traceback)
        if not ok then
            logError("BookGauge category select error:", err)
            UIManager:show(InfoMessage:new{ text = _("Could not open this category. Check crash.log for details.") })
        end
    end
    return btn
end

function GenreGridScreen:buildUI()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
    local tier = self.tier or resolveActiveTier(Store.getBooksRoot())
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local is_list = (self.view_style == "list")
    local lay = computeResponsiveLayout(sw, sh, {
        kind = is_list and "list" or "grid",
        has_header = self.on_back ~= nil,
        has_switcher = self.on_switch_mode ~= nil,
        has_banner = false,
        extra_v_dp = 12,
    })
    self.per_page = lay.per_page
    local margin_h = lay.margin_h
    local margin_v = lay.margin_v
    local content_w = lay.content_w
    local switcher_h = lay.switcher_h
    local header_h = lay.header_h
    local footer_h = lay.footer_h
    local avail_h = lay.avail_h
    local total_pages = math.max(1, math.ceil(#self.entries / self.per_page))
    if self.page > total_pages then self.page = total_pages end
    if self.page < 1 then self.page = 1 end

    local cols = lay.cols or 2
    local col_gap = lay.col_gap or Screen:scaleBySize(14)
    local row_gap = lay.row_gap or Screen:scaleBySize(8)
    local tile_w = lay.tile_w or math.floor((content_w - col_gap) / 2)
    local tile_h = lay.tile_h or math.floor(avail_h / 3)
    local list_row_h = lay.list_row_h or math.floor(avail_h / 8)

    local start_idx = (self.page - 1) * self.per_page + 1
    local end_idx = math.min(#self.entries, start_idx + self.per_page - 1)

    local grid_rows = { align = "left" }
    if #self.entries == 0 then
        table.insert(grid_rows, CenterContainer:new{
            dimen = Geom:new{ w = content_w, h = avail_h },
            TextWidget:new{
                text = Store.isHideFinished()
                    and _("No unread books found.")
                    or _("No books found in your KOReader Home folder."),
                face = Font:getFace("smallinfofont", 16),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
            },
        })
    elseif is_list then
        for idx = start_idx, end_idx do
            table.insert(grid_rows, self:buildListRow(self.entries[idx], content_w, list_row_h))
            if idx < end_idx then
                table.insert(grid_rows, LineWidget:new{
                    dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                })
            end
        end
    else
        local idx = start_idx
        while idx <= end_idx do
            local row_items = { align = "top" }
            for c = 0, cols - 1 do
                if idx + c <= end_idx then
                    if c > 0 then
                        table.insert(row_items, HorizontalSpan:new{ width = col_gap })
                    end
                    table.insert(row_items, self:buildGenreTile(self.entries[idx + c], tile_w, tile_h))
                end
            end
            table.insert(grid_rows, HorizontalGroup:new(row_items))
            if idx + cols <= end_idx then
                table.insert(grid_rows, VerticalSpan:new{ width = row_gap })
            end
            idx = idx + cols
        end
    end
    local grid = VerticalGroup:new(grid_rows)

    local footer_actions = {
        {
            id = "filter",
            label = Store.isHideFinished() and _("Filter ✓") or _("Filter"),
            menu_text = Store.isHideFinished() and _("Filter & Discover (Unread On)") or _("Filter & Discover"),
            callback = function()
                local refresh_cb = self.on_refresh
                local sw_cb = self.on_switch_mode
                showMoodPickerDialog(function()
                    if refresh_cb then refresh_cb() end
                end, tier, sw_cb, nil, self)
            end,
        },
        {
            id = "search",
            label = _("Search"),
            menu_text = _("Search Library"),
            callback = function()
                local refresh_cb = self.on_refresh
                local sw_cb = self.on_switch_mode
                showSearchDialog(function()
                    if refresh_cb then refresh_cb() end
                end, tier, sw_cb, self)
            end,
        },
    }
    if (_bg_sync_state.active or (self.unsynced_count and self.unsynced_count > 0)) and self.on_sync then
        local sync_lbl = getSyncPillLabel(self.unsynced_count)
        local sync_cb = function() self.on_sync() end
        local sync_btn = makeFooterPill(sync_lbl, _bg_sync_state.active, sync_cb)
        _active_sync_pill_host = { btn = sync_btn, screen = self, on_refresh = self.on_refresh }
        table.insert(footer_actions, {
            id = "sync",
            label = sync_lbl,
            menu_text = sync_lbl,
            widget = sync_btn,
            callback = sync_cb,
        })
    end
    table.insert(footer_actions, {
        id = "layout",
        label = _("Layout"),
        menu_text = is_list and _("Layout: Switch to Grid View") or _("Layout: Switch to List View"),
        callback = function()
            self.view_style = is_list and "grid" or "list"
            Store.setViewStyle(self.active_mode, self.view_style)
            self.page = 1
            self:buildUI()
            UIManager:setDirty(self, "ui")
        end,
    })
    local dbg_btn = buildDebugBadge(tier, function()
        UIManager:close(self)
        if self.on_tier_changed then self.on_tier_changed() end
    end)
    if dbg_btn then
        table.insert(footer_actions, {
            id = "debug",
            label = dbg_btn.text,
            menu_text = _("Switch Preview Mode: ") .. tostring(dbg_btn.text or ""),
            widget = dbg_btn,
            callback = dbg_btn.callback,
        })
    end
    local footer = buildResponsiveFooter({
        content_w = content_w,
        page = self.page,
        total_pages = total_pages,
        on_prev = function() self:onPrevPage() end,
        on_next = function() self:onNextPage() end,
        on_goto_page = function(target_page)
            self.page = target_page
            self:buildUI()
            UIManager:setDirty(self, "ui")
        end,
        on_close = function() UIManager:close(self) end,
        actions = footer_actions,
    })

    local root_items = { align = "left" }
    if self.on_switch_mode then
        table.insert(root_items, buildModeSwitcher(self.active_mode, tier, content_w, function(mode_id)
            UIManager:close(self)
            self.on_switch_mode(mode_id)
        end))
        table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    end
    if self.on_back then
        local header = HorizontalGroup:new{
            align = "center",
            Button:new{
                text = _("← Back"),
                bordersize = 0,
                padding_left = 0,
                padding_right = Screen:scaleBySize(6),
                callback = function()
                    UIManager:close(self)
                    self.on_back()
                end,
            },
            HorizontalSpan:new{ width = Screen:scaleBySize(14) },
            TextWidget:new{
                text = self.title,
                face = Font:getFace("cfont", 19),
                bold = true,
                max_width = content_w - Screen:scaleBySize(120),
            },
        }
        table.insert(root_items, LeftContainer:new{ dimen = Geom:new{ w = content_w, h = header_h }, header })
        table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    end
    table.insert(root_items, TopContainer:new{ dimen = Geom:new{ w = content_w, h = avail_h }, grid })
    table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    table.insert(root_items, CenterContainer:new{ dimen = Geom:new{ w = content_w, h = footer_h }, footer })

    self[1] = FrameContainer:new{
        width = sw,
        height = sh,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding_left = margin_h,
        padding_right = margin_h,
        padding_top = margin_v,
        padding_bottom = margin_v,
        VerticalGroup:new(root_items),
    }
end

-- =========================================================================
-- Screen 1B: Compact Authors Directory with E-Ink-Friendly Letter-Range Pills
-- =========================================================================
local AUTHOR_RANGES = {
    { id = "all",   label = "All" },
    { id = "AD",    label = "A–D", from = "A", to = "D" },
    { id = "EK",    label = "E–K", from = "E", to = "K" },
    { id = "LP",    label = "L–P", from = "L", to = "P" },
    { id = "QS",    label = "Q–S", from = "Q", to = "S" },
    { id = "TZ",    label = "T–Z", from = "T", to = "Z" },
    { id = "other", label = "#" },
}

local AuthorsDirectoryScreen = InputContainer:extend{
    authors = nil,       -- full list from Meta.groupByAuthor
    page = 1,
    per_page = 8,
    range_id = "all",    -- "all" | "AD" | "EK" | "LP" | "QS" | "TZ"
    sort_by = "az",      -- "az" | "count"
    tier = "tier3",
    active_mode = "authors",
    on_switch_mode = nil,
    on_tier_changed = nil,
    on_refresh = nil,
}

function AuthorsDirectoryScreen:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.authors = self.authors or {}
    attachPagingControls(self)
    self:buildUI()
end

function AuthorsDirectoryScreen:onCloseWidget()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
end

function AuthorsDirectoryScreen:getFilteredAuthors()
    local filtered = {}
    local active_range = nil
    for _, r in ipairs(AUTHOR_RANGES) do
        if r.id == self.range_id then
            active_range = r
            break
        end
    end
    for _, a in ipairs(self.authors) do
        if not active_range or active_range.id == "all" then
            table.insert(filtered, a)
        else
            local ch
            if type(a.first_letter) == "string" and a.first_letter:match("^[A-Za-z]$") then
                ch = a.first_letter:upper()
            else
                ch = normalizeInitialLetter(a.label)
            end
            if active_range.id == "other" then
                if ch == "#" then
                    table.insert(filtered, a)
                end
            elseif ch >= active_range.from and ch <= active_range.to then
                table.insert(filtered, a)
            end
        end
    end
    if self.sort_by == "count" then
        table.sort(filtered, function(a, b)
            if #a.books ~= #b.books then return #a.books > #b.books end
            return a.label:lower() < b.label:lower()
        end)
    else
        table.sort(filtered, function(a, b)
            return a.label:lower() < b.label:lower()
        end)
    end
    return filtered
end

function AuthorsDirectoryScreen:onNextPage()
    local list = self:getFilteredAuthors()
    local total = math.max(1, math.ceil(#list / self.per_page))
    if self.page < total then
        self.page = self.page + 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function AuthorsDirectoryScreen:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function AuthorsDirectoryScreen:buildAuthorRow(author_grp, row_w, row_h, tier)
    local pad_v = Screen:scaleBySize(6)
    local gap_h = Screen:scaleBySize(10)
    local thumb_h = math.max(Screen:scaleBySize(44), row_h - 2 * pad_v)
    local thumb_w = math.min(Screen:scaleBySize(40), math.floor(thumb_h * 0.66))
    local right_w = Screen:scaleBySize(62)
    local text_w = math.max(Screen:scaleBySize(100), row_w - thumb_w - right_w - 2 * gap_h)

    local first_book = author_grp.books[1]
    local thumb = first_book
        and makeCoverThumb(first_book.path, first_book.name:gsub("%.[^%.]+$", ""), thumb_w, thumb_h)
        or HorizontalSpan:new{ width = thumb_w }

    local meta_parts = {}
    if author_grp.genre_summary and author_grp.genre_summary ~= "" then
        table.insert(meta_parts, author_grp.genre_summary)
    end
    if author_grp.status_summary and author_grp.status_summary ~= "" then
        table.insert(meta_parts, author_grp.status_summary)
    end
    local meta_line = table.concat(meta_parts, "  ·  ")

    local col_items = { align = "left" }
    table.insert(col_items, TextBoxWidget:new{
        text = author_grp.label,
        face = Font:getFace("cfont", 16),
        bold = true,
        width = text_w,
        height = Screen:scaleBySize(22),
        height_overflow_show_ellipsis = true,
    })
    if author_grp.titles_summary and author_grp.titles_summary ~= "" then
        table.insert(col_items, TextBoxWidget:new{
            text = author_grp.titles_summary,
            face = Font:getFace("smallinfofont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
            width = text_w,
            height = Screen:scaleBySize(18),
            height_overflow_show_ellipsis = true,
        })
    end
    if meta_line ~= "" then
        table.insert(col_items, TextBoxWidget:new{
            text = meta_line,
            face = Font:getFace("smallinfofont", 12),
            bold = author_grp.is_active_status == true,
            fgcolor = author_grp.is_active_status and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY_3,
            width = text_w,
            height = Screen:scaleBySize(17),
            height_overflow_show_ellipsis = true,
        })
    end
    local col = VerticalGroup:new(col_items)

    local right_widget
    if #author_grp.books > 1 then
        right_widget = FrameContainer:new{
            bordersize = Screen:scaleBySize(1),
            radius = Screen:scaleBySize(4),
            padding_left = Screen:scaleBySize(6),
            padding_right = Screen:scaleBySize(6),
            padding_top = Screen:scaleBySize(2),
            padding_bottom = Screen:scaleBySize(2),
            color = Blitbuffer.COLOR_BLACK,
            TextWidget:new{
                text = string.format(_("%d books"), #author_grp.books),
                face = Font:getFace("smallinfofont", 12),
                bold = true,
            },
        }
    else
        right_widget = TextWidget:new{
            text = "›",
            face = Font:getFace("cfont", 18),
            fgcolor = Blitbuffer.COLOR_GRAY_3,
        }
    end

    local row_content = FrameContainer:new{
        width = row_w,
        height = row_h,
        bordersize = 0,
        padding_top = pad_v,
        padding_bottom = pad_v,
        padding_left = 0,
        padding_right = 0,
        background = Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            align = "center",
            thumb,
            HorizontalSpan:new{ width = gap_h },
            LeftContainer:new{
                dimen = Geom:new{ w = text_w, h = math.min(thumb_h, col:getSize().h) },
                col,
            },
            HorizontalSpan:new{ width = gap_h },
            RightContainer:new{
                dimen = Geom:new{ w = right_w, h = thumb_h },
                right_widget,
            },
        },
    }

    local btn = InputContainer:new{
        dimen = Geom:new{ w = row_w, h = row_h },
        row_content,
    }
    btn.ges_events = {
        TapAuthor = {
            GestureRange:new{
                ges = "tap",
                range = function() return btn.dimen end,
            },
        },
    }
    btn.onTapAuthor = function()
        local saved_range = self.range_id
        local saved_sort = self.sort_by
        local saved_page = self.page
        local saved_authors = self.authors
        local sw_cb = self.on_switch_mode
        local tier_cb = self.on_tier_changed
        local ref_cb = self.on_refresh
        UIManager:close(self)
        UIManager:show(BookCardsScreen:new{
            genre_label = author_grp.label,
            books = author_grp.books,
            tier = tier,
            active_mode = "authors",
            on_switch_mode = sw_cb,
            on_back = function()
                UIManager:show(AuthorsDirectoryScreen:new{
                    authors = saved_authors,
                    range_id = saved_range,
                    sort_by = saved_sort,
                    page = saved_page,
                    tier = tier,
                    on_switch_mode = sw_cb,
                    on_tier_changed = tier_cb,
                    on_refresh = ref_cb,
                })
            end,
            on_refresh = ref_cb,
        })
        return true
    end
    return btn
end

function AuthorsDirectoryScreen:buildUI()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
    local tier = self.tier or resolveActiveTier(Store.getBooksRoot())
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local controls_h = Screen:scaleBySize(78)
    local lay = computeResponsiveLayout(sw, sh, {
        kind = "authors",
        has_header = false,
        has_switcher = self.on_switch_mode ~= nil,
        has_banner = false,
        extra_v_dp = 14 + 78,
    })
    self.per_page = lay.per_page
    local margin_h = lay.margin_h
    local margin_v = lay.margin_v
    local content_w = lay.content_w
    local footer_h = lay.footer_h
    local avail_h = lay.avail_h
    local row_h = lay.row_h

    local filtered = self:getFilteredAuthors()
    local total_books = 0
    for _, a in ipairs(self.authors) do total_books = total_books + #a.books end
    local total_pages = math.max(1, math.ceil(#filtered / self.per_page))
    if self.page > total_pages then self.page = total_pages end
    if self.page < 1 then self.page = 1 end

    -- Controls Row 1: Summary + Sort toggle (A-Z | Most Books)
    local function makeSortBtn(id, label)
        local active = (self.sort_by == id)
        return Button:new{
            text = label,
            bordersize = Screen:scaleBySize(1),
            radius = Screen:scaleBySize(4),
            padding_left = Screen:scaleBySize(8),
            padding_right = Screen:scaleBySize(8),
            padding_top = Screen:scaleBySize(3),
            padding_bottom = Screen:scaleBySize(3),
            text_font_size = 13,
            text_font_bold = active,
            callback = function()
                if self.sort_by ~= id then
                    self.sort_by = id
                    self.page = 1
                    self:buildUI()
                    UIManager:setDirty(self, "ui")
                end
            end,
        }
    end

    local summary_txt = (self.range_id == "all")
        and string.format(_("%d authors · %d books"), #self.authors, total_books)
        or string.format(_("%d matching authors"), #filtered)
    local sort_group = HorizontalGroup:new{
        align = "center",
        makeSortBtn("az", _("A–Z")),
        HorizontalSpan:new{ width = Screen:scaleBySize(6) },
        makeSortBtn("count", _("Most Books")),
    }
    local sort_w = sort_group:getSize().w
    local top_ctrl_row = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ w = math.max(Screen:scaleBySize(80), content_w - sort_w), h = Screen:scaleBySize(30) },
            TextWidget:new{
                text = summary_txt,
                face = Font:getFace("smallinfofont", 13),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = math.max(Screen:scaleBySize(80), content_w - sort_w - Screen:scaleBySize(6)),
            },
        },
        sort_group,
    }

    -- Controls Row 2: Wide E-Ink-Friendly Letter-Range Pills (All · A-D · E-K · L-P · Q-S · T-Z)
    local pill_gap = Screen:scaleBySize(6)
    local pill_count = #AUTHOR_RANGES
    local pill_w = math.floor((content_w - (pill_count - 1) * pill_gap) / pill_count)
    local pill_items = { align = "center" }
    for idx, r in ipairs(AUTHOR_RANGES) do
        if idx > 1 then
            table.insert(pill_items, HorizontalSpan:new{ width = pill_gap })
        end
        local is_active = (self.range_id == r.id)
        local target_id = r.id
        table.insert(pill_items, Button:new{
            text = r.label,
            width = pill_w,
            bordersize = is_active and Screen:scaleBySize(2) or Screen:scaleBySize(1),
            radius = Screen:scaleBySize(4),
            padding_top = Screen:scaleBySize(5),
            padding_bottom = Screen:scaleBySize(5),
            padding_left = Screen:scaleBySize(2),
            padding_right = Screen:scaleBySize(2),
            text_font_size = 13,
            text_font_bold = is_active,
            callback = function()
                if self.range_id ~= target_id then
                    self.range_id = target_id
                    self.page = 1
                    self:buildUI()
                    UIManager:setDirty(self, "ui")
                end
            end,
        })
    end
    local range_bar = CenterContainer:new{
        dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(38) },
        HorizontalGroup:new(pill_items),
    }

    local controls_box = FrameContainer:new{
        width = content_w,
        height = controls_h,
        bordersize = 0,
        padding_top = Screen:scaleBySize(4),
        padding_bottom = Screen:scaleBySize(4),
        padding_left = 0,
        padding_right = 0,
        VerticalGroup:new{
            align = "left",
            top_ctrl_row,
            VerticalSpan:new{ width = Screen:scaleBySize(4) },
            range_bar,
        },
    }

    -- Author List Rows
    local start_idx = (self.page - 1) * self.per_page + 1
    local end_idx = math.min(#filtered, start_idx + self.per_page - 1)
    local list_rows = { align = "left" }
    if #filtered == 0 then
        table.insert(list_rows, CenterContainer:new{
            dimen = Geom:new{ w = content_w, h = avail_h },
            TextWidget:new{
                text = _("No authors in this range."),
                face = Font:getFace("smallinfofont", 16),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
            },
        })
    else
        for idx = start_idx, end_idx do
            table.insert(list_rows, self:buildAuthorRow(filtered[idx], content_w, row_h, tier))
            if idx < end_idx then
                table.insert(list_rows, LineWidget:new{
                    dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                })
            end
        end
    end
    local rows_group = VerticalGroup:new(list_rows)

    -- Footer
    local footer = buildResponsiveFooter({
        content_w = content_w,
        page = self.page,
        total_pages = total_pages,
        on_prev = function() self:onPrevPage() end,
        on_next = function() self:onNextPage() end,
        on_goto_page = function(target_page)
            self.page = target_page
            self:buildUI()
            UIManager:setDirty(self, "ui")
        end,
        on_close = function() UIManager:close(self) end,
        actions = {
            {
                id = "filter",
                label = Store.isHideFinished() and _("Filter ✓") or _("Filter"),
                menu_text = Store.isHideFinished() and _("Filter & Discover (Unread On)") or _("Filter & Discover"),
                callback = function()
                    local ref_cb = self.on_refresh
                    local sw_cb = self.on_switch_mode
                    showMoodPickerDialog(function()
                        if ref_cb then ref_cb() end
                    end, tier, sw_cb, nil, self)
                end,
            },
            {
                id = "search",
                label = _("Search"),
                menu_text = _("Search Library"),
                callback = function()
                    local ref_cb = self.on_refresh
                    local sw_cb = self.on_switch_mode
                    showSearchDialog(function()
                        if ref_cb then ref_cb() end
                    end, tier, sw_cb, self)
                end,
            },
        },
    })

    local root_items = { align = "left" }
    if self.on_switch_mode then
        table.insert(root_items, buildModeSwitcher(self.active_mode, tier, content_w, function(mode_id)
            UIManager:close(self)
            self.on_switch_mode(mode_id)
        end))
        table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    end
    table.insert(root_items, controls_box)
    table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    table.insert(root_items, TopContainer:new{ dimen = Geom:new{ w = content_w, h = avail_h }, rows_group })
    table.insert(root_items, LineWidget:new{ dimen = Geom:new{ w = content_w, h = Screen:scaleBySize(1) }, background = Blitbuffer.COLOR_LIGHT_GRAY })
    table.insert(root_items, CenterContainer:new{ dimen = Geom:new{ w = content_w, h = footer_h }, footer })

    self[1] = FrameContainer:new{
        width = sw,
        height = sh,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding_left = margin_h,
        padding_right = margin_h,
        padding_top = margin_v,
        padding_bottom = margin_v,
        VerticalGroup:new(root_items),
    }
end

-- =========================================================================
-- Plugin Entry Point + In-UI Token Settings + Live Wi-Fi Sync
-- =========================================================================
local BookGauge = WidgetContainer:extend{
    name = "bookgauge",
}

BookGauge.buildResponsiveFooter = buildResponsiveFooter

function BookGauge:_scheduleIn(delay, fn)
    self._scheduled_timers = self._scheduled_timers or {}
    local wrapper
    wrapper = function()
        if self._scheduled_timers then
            self._scheduled_timers[wrapper] = nil
        end
        if self._closed then return end
        fn()
    end
    self._scheduled_timers[wrapper] = true
    UIManager:scheduleIn(delay, wrapper)
    return wrapper
end

function BookGauge:_unschedule(wrapper)
    if not wrapper then return end
    if self._scheduled_timers then
        self._scheduled_timers[wrapper] = nil
    end
    pcall(UIManager.unschedule, UIManager, wrapper)
end

function BookGauge:onCloseWidget()
    self._closed = true
    self._bg_indexing = false
    if self._scheduled_timers then
        for fn in pairs(self._scheduled_timers) do
            pcall(UIManager.unschedule, UIManager, fn)
        end
        self._scheduled_timers = {}
    end
    if self._active_progress_msg then
        local msg = self._active_progress_msg
        self._active_progress_msg = nil
        pcall(UIManager.close, UIManager, msg)
    end
    if self._is_filemanager_owner and _G._bookgauge_open == self._global_open_fn then
        _G._bookgauge_open = nil
    end
end

function BookGauge:init()
    self._closed = false
    self._scheduled_timers = {}
    local is_reader = (self.ui and self.ui.document) ~= nil
    self.ui.menu:registerToMainMenu(self)

    if not is_reader then
        self._is_filemanager_owner = true
        self._global_open_fn = function()
            if not self._closed then
                self:showMode("genres")
            end
        end
        _G._bookgauge_open = self._global_open_fn
    end

    pcall(function()
        Dispatcher:registerAction("bookgauge_open", {
            category = "none",
            event = "OpenBookGauge",
            title = _("Book Mood Browser"),
            general = true,
        })
    end)

    if not is_reader then
        pcall(function()
            local ok_qa, QA = pcall(require, "sui_quickactions")
            if not ok_qa or not QA or not QA.register then
                ok_qa, QA = pcall(require, "features/sui_quickactions")
            end
            if ok_qa and QA and QA.register then
                QA.register({
                    id = "bookgauge_open",
                    label = _("Moods"),
                    is_in_place = true,
                    execute = function()
                        if not self._closed then
                            self:showMode("genres")
                        end
                    end,
                })
            end
        end)

        -- Zero-patch ZenOS (zenos.koplugin) Library button hook: wraps _G.__ZEN_UI_NAVBAR_OPEN_TAB
        -- after all plugins finish loading so tapping ZenOS's "Library" ("books") tab opens BookGauge.
        UIManager:nextTick(function()
            local orig_zen_open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
            if type(orig_zen_open) == "function" and not rawget(_G, "__BOOKGAUGE_ZEN_WRAPPED") then
                rawset(_G, "__BOOKGAUGE_ZEN_WRAPPED", true)
                rawset(_G, "__ZEN_UI_NAVBAR_OPEN_TAB", function(tab_id)
                    if tab_id == "books" and Store.isTakeoverZenLibrary() and _G._bookgauge_open then
                        UIManager:scheduleIn(0, function()
                            if _G._bookgauge_open then
                                _G._bookgauge_open()
                            end
                        end)
                        return true
                    end
                    return orig_zen_open(tab_id)
                end)
            end
        end)
    end

    -- Optional: open BookGauge directly on KOReader startup (FileManager only)
    if not is_reader and Store.isOpenOnStartup() then
        self:_scheduleIn(0.6, function()
            if not (self.ui and self.ui.document) then
                self:showMode("genres")
            end
        end)
    end
end

function BookGauge:onOpenBookGauge()
    self:showMode("genres")
    return true
end

function BookGauge:promptHardcoverToken()
    local cur = Store.getSettings():readSetting("hardcover_token") or ""
    local dlg
    dlg = InputDialog:new{
        title = _("Hardcover API Token"),
        input = cur,
        input_hint = _("hardcover.app/account/api"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        Store.setHardcoverToken(dlg:getInputText())
                        UIManager:close(dlg)
                        UIManager:show(InfoMessage:new{ text = _("Hardcover token saved.") })
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function BookGauge:promptAIConfig()
    local s = Store.getSettings()
    local dlg
    dlg = MultiInputDialog:new{
        title = _("AI Settings (gemini / openai / claude / ollama)"),
        fields = {
            {
                text = s:readSetting("ai_provider") or "gemini",
                hint = _("Provider: gemini, openai, claude, or ollama"),
            },
            {
                text = s:readSetting("ai_api_key") or "",
                hint = _("API key"),
            },
            {
                text = s:readSetting("ai_model") or "",
                hint = _("Model (optional — leave blank for default)"),
            },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local vals = dlg:getFields()
                        Store.setAIConfig(vals[1], vals[2], vals[3])
                        UIManager:close(dlg)
                        UIManager:show(InfoMessage:new{ text = _("AI settings saved.") })
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

local TIER_RANK = { tier1 = 1, tier2 = 2, tier3 = 3 }

local function getTargetSyncTier()
    if Store.isDebugMode() then
        local dbg = Store.getDebugTier()
        if dbg == "tier1" or dbg == "tier2" or dbg == "tier3" then
            return dbg
        end
    end
    if Store.discoverAIKey() then return "tier3" end
    if Store.discoverHardcoverToken() then return "tier2" end
    return "tier1"
end

local NEG_CACHE_TTL = 30 * 86400

function BookGauge:getPendingSyncBooks(root, force_rescan)
    local target_rank = TIER_RANK[getTargetSyncTier()] or 1
    local books = Meta.getLibraryBooks(root, force_rescan == true)
    local now = os.time()

    -- Build lookup of recently opened / currently reading books so they sync FIRST
    local recent_rank = {}
    for idx, hb in ipairs(Store.getHistoryBooks() or {}) do
        if hb and hb.path and not recent_rank[hb.path] then
            recent_rank[hb.path] = idx
        end
    end

    local pending = {}
    local skipped = 0
    for idx, b in ipairs(books) do
        local existing = Store.getCachedEnrichment(b.path)
        local cached_rank = existing and TIER_RANK[existing.tier] or 0
        local schema_ok = existing and ((tonumber(existing.schema_ver) or 1) >= Store.CACHE_SCHEMA_VERSION)
        local neg_fresh = existing and existing.not_found == true
            and cached_rank >= target_rank
            and (now - (tonumber(existing.checked_at) or 0)) < NEG_CACHE_TTL
        if (existing and not existing.not_found and cached_rank >= target_rank and schema_ok) or neg_fresh then
            skipped = skipped + 1
        else
            local m = Meta.parseBookMeta(b.path, false)
            if not existing and m and m.effort and m.mood then
                skipped = skipped + 1
            else
                -- Priority: 1 = recent/reading, 2 = unread, 3 = finished/DNF
                local prio = 2
                if recent_rank[b.path] or (m and m.reading_status == "reading") then
                    prio = 1
                elseif m and (m.is_finished or m.reading_status == "abandoned") then
                    prio = 3
                end
                table.insert(pending, { book = b, prio = prio, rec = recent_rank[b.path] or 999999, orig = idx })
            end
        end
    end

    table.sort(pending, function(a, b)
        if a.prio ~= b.prio then return a.prio < b.prio end
        if a.rec ~= b.rec then return a.rec < b.rec end
        return a.orig < b.orig
    end)

    local ordered = {}
    for _, item in ipairs(pending) do
        table.insert(ordered, item.book)
    end
    return ordered, skipped
end

function BookGauge:getBackgroundSyncState()
    return _bg_sync_state
end

function BookGauge:showBackgroundSyncStatus(on_refresh)
    local st = _bg_sync_state
    local pct = (st.total and st.total > 0) and math.floor(((st.done or 0) * 100) / st.total) or 0
    local status_str = st.paused_for_reader
        and _("Paused while reading (auto-resumes when done)")
        or (st.active and _("Running in background") or _("Idle"))
    local lines = {
        string.format(_("Background Sync: %d / %d (%d%%)"), st.done or 0, st.total or 0, pct),
        string.format(_("Source: %s"), st.provider_label or _("Open Library")),
        string.format(_("Updated: %d · Failed: %d"), st.updated or 0, st.failed or 0),
        string.format(_("Status: %s"), status_str),
    }
    if st.last_err and st.last_err ~= "" then
        table.insert(lines, string.format(_("Last error: %s"), tostring(st.last_err):sub(1, 120)))
    end
    local dlg
    local btns = {}
    if on_refresh then
        table.insert(btns, {
            {
                text = _("Refresh View Now"),
                callback = function()
                    UIManager:close(dlg)
                    Meta.invalidateCache()
                    on_refresh()
                end,
            },
        })
    end
    local row2 = {}
    if st.active then
        table.insert(row2, {
            text = _("Pause Sync"),
            callback = function()
                st.cancel_requested = true
                UIManager:close(dlg)
                UIManager:show(InfoMessage:new{
                    text = _("Pausing background sync — progress is saved."),
                    timeout = 2,
                })
            end,
        })
    end
    table.insert(row2, {
        text = _("Close"),
        callback = function() UIManager:close(dlg) end,
    })
    table.insert(btns, row2)
    dlg = ButtonDialog:new{
        title = table.concat(lines, "\n"),
        buttons = btns,
    }
    UIManager:show(dlg)
end

function BookGauge:openSyncActionOrStatus(on_refresh)
    if _bg_sync_state.active then
        self:showBackgroundSyncStatus(on_refresh)
        return
    end
    local ok_p, pending = pcall(self.getPendingSyncBooks, self, Store.getBooksRoot())
    if ok_p and type(pending) == "table" and #pending > 10 then
        local dlg
        dlg = ButtonDialog:new{
            title = string.format(_("%d book(s) ready to sync.\n\nSync in the background so you can keep browsing?"), #pending),
            buttons = {
                {
                    {
                        text = _("Sync in Background"),
                        callback = function()
                            UIManager:close(dlg)
                            UIManager:show(InfoMessage:new{
                                text = string.format(_("Syncing %d books in the background — watch the footer for progress."), #pending),
                                timeout = 3,
                            })
                            self:startPassiveSync(pending, { max_books = #pending, notify_done = true })
                        end,
                    },
                },
                {
                    {
                        text = _("Sync Now"),
                        callback = function()
                            UIManager:close(dlg)
                            self:syncMetadataOverWifi()
                        end,
                    },
                    {
                        text = _("Cancel"),
                        callback = function() UIManager:close(dlg) end,
                    },
                },
            },
        }
        UIManager:show(dlg)
        return
    end
    self:syncMetadataOverWifi()
end

function BookGauge:startPassiveSync(pending, opts)
    if self._sync_running or not pending or #pending == 0 then return end
    opts = opts or {}
    self._sync_running = true
    local ai_cfg = Store.discoverAIKey()
    local hc_tok = (ai_cfg == nil) and Store.discoverHardcoverToken() or nil
    local max_books = tonumber(opts.max_books) or (ai_cfg and 16 or (hc_tok and 12 or 6))
    local notify_done = opts.notify_done == true
    local total = math.min(#pending, max_books)
    local idx = 1
    local updated, failed, failed_run = 0, 0, 0
    local MAX_FAILED_RUN = 3
    local AI_BATCH_SIZE = 8
    local HC_BATCH_SIZE = 6
    local pace_delay = tonumber(opts.pace_delay) or (ai_cfg and 1.2 or (hc_tok and 1.0 or 1.2))
    local reader_poll_delay = tonumber(opts.reader_poll_delay) or 10.0

    local prov_label = ai_cfg and ("AI (" .. tostring(ai_cfg.provider or "ai") .. ")")
        or (hc_tok and "Hardcover" or "Open Library")
    _bg_sync_state.active = true
    _bg_sync_state.cancel_requested = false
    _bg_sync_state.done = 0
    _bg_sync_state.total = total
    _bg_sync_state.updated = 0
    _bg_sync_state.failed = 0
    _bg_sync_state.paused_for_reader = false
    _bg_sync_state.last_err = nil
    _bg_sync_state.provider_label = prov_label
    notifySyncProgressUI()

    local function resolveBookTitleAuthor(b)
        local m = Meta.parseBookMeta(b.path, false)
        if (not m or not m.title or m.title == "") then
            local ok_bi, BookInfoManager = pcall(require, "bookinfomanager")
            if ok_bi and BookInfoManager and type(BookInfoManager.extractBookInfo) == "function" then
                pcall(BookInfoManager.extractBookInfo, BookInfoManager, b.path)
                Meta.invalidateCache()
                m = Meta.parseBookMeta(b.path, false)
            end
        end
        local title = (m and m.title and m.title ~= "") and m.title
            or b.name:gsub("%.[^%.]+$", ""):gsub("_+", " "):match("^%s*(.-)%s*$")
        return title, (m and m.authors or nil)
    end

    local function finish(paused_reason)
        self._sync_running = false
        _bg_sync_state.active = false
        _bg_sync_state.paused_for_reader = false
        pcall(Store.flushCache)
        Meta.invalidateCache()
        notifySyncProgressUI(updated > 0)
        if notify_done and (updated > 0 or paused_reason) then
            local msg = paused_reason
                and string.format(_("Background sync paused (%d/%d updated — %s)."), updated, total, paused_reason)
                or string.format(_("Background metadata sync complete (%d updated, %d skipped/failed)."), updated, failed)
            UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
        end
    end

    local function step()
        if _bg_sync_state.cancel_requested then
            finish(_("paused by user"))
            return
        end
        if idx > total or failed_run >= MAX_FAILED_RUN then
            finish(failed_run >= MAX_FAILED_RUN and _("too many errors") or nil)
            return
        end
        -- Pause politely if the user opened a book to read so page turns stay instant
        local ok_rui, ReaderUI = pcall(require, "apps/reader/readerui")
        if ok_rui and ReaderUI and ReaderUI.instance then
            if not _bg_sync_state.paused_for_reader then
                _bg_sync_state.paused_for_reader = true
                notifySyncProgressUI()
            end
            self:_scheduleIn(reader_poll_delay, step)
            return
        elseif _bg_sync_state.paused_for_reader then
            _bg_sync_state.paused_for_reader = false
            notifySyncProgressUI()
        end
        local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
        if ok_nm and NetworkMgr and type(NetworkMgr.isOnline) == "function" then
            local ok_o, is_on = pcall(NetworkMgr.isOnline, NetworkMgr)
            if not (ok_o and is_on) then
                finish(_("Wi-Fi offline"))
                return
            end
        end

        if ai_cfg and (total - idx + 1) >= 2 then
            local j = math.min(total, idx + AI_BATCH_SIZE - 1)
            local batch_items = {}
            for k = idx, j do
                local b = pending[k]
                local title, authors = resolveBookTitleAuthor(b)
                table.insert(batch_items, { path = b.path, title = title, author = authors })
            end
            idx = j + 1
            local ok_b, b_upd, b_fail, b_err = pcall(Enrich.enrichBatchAI, batch_items, ai_cfg)
            if ok_b and (tonumber(b_upd) or 0) > 0 then
                updated = updated + (tonumber(b_upd) or 0)
                failed = failed + (tonumber(b_fail) or 0)
                failed_run = 0
                if b_err then _bg_sync_state.last_err = b_err end
            else
                failed = failed + #batch_items
                failed_run = failed_run + 1
                _bg_sync_state.last_err = ok_b and b_err or tostring(b_upd)
            end
        elseif hc_tok and (total - idx + 1) >= 2 then
            local j = math.min(total, idx + HC_BATCH_SIZE - 1)
            local batch_items = {}
            for k = idx, j do
                local b = pending[k]
                local title, authors = resolveBookTitleAuthor(b)
                table.insert(batch_items, { path = b.path, title = title, author = authors })
            end
            idx = j + 1
            local ok_b, b_upd, b_fail, b_err = pcall(Enrich.enrichBatchHardcover, batch_items, hc_tok)
            if ok_b and (tonumber(b_upd) or 0) > 0 then
                updated = updated + (tonumber(b_upd) or 0)
                failed = failed + (tonumber(b_fail) or 0)
                failed_run = 0
                if b_err then _bg_sync_state.last_err = b_err end
            else
                failed = failed + #batch_items
                failed_run = failed_run + 1
                _bg_sync_state.last_err = ok_b and b_err or tostring(b_upd)
            end
        else
            local b = pending[idx]
            idx = idx + 1
            local ok_step, res, err = pcall(function()
                local title, authors = resolveBookTitleAuthor(b)
                return Enrich.enrichBook(b.path, title, authors, true)
            end)
            if ok_step and res then
                updated = updated + 1
                failed_run = 0
            else
                failed = failed + 1
                failed_run = failed_run + 1
                _bg_sync_state.last_err = ok_step and err or tostring(res)
            end
            pcall(Store.flushCache)
        end
        _bg_sync_state.done = math.min(total, idx - 1)
        _bg_sync_state.updated = updated
        _bg_sync_state.failed = failed
        notifySyncProgressUI()
        self:_scheduleIn(pace_delay, step)
    end
    self:_scheduleIn(opts.initial_delay or 0.6, step)
end

function BookGauge:checkUnsyncedOnOpen(root, pending)
    if not pending or #pending == 0 or self._sync_running then return end
    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    local is_online = false
    if ok_nm and NetworkMgr and type(NetworkMgr.isOnline) == "function" then
        local ok_o, res_o = pcall(NetworkMgr.isOnline, NetworkMgr)
        is_online = ok_o and res_o == true
    end

    if is_online and Store.isAutoSyncOnline() then
        self:startPassiveSync(pending)
    elseif #pending > (self._last_prompted_pending_count or 0) then
        self._last_prompted_pending_count = #pending
        local action_prompt = is_online
            and _("Sync now over Wi-Fi?")
            or _("Enable Wi-Fi and sync now?")
        local ok_label = is_online and _("Sync Now") or _("Enable Wi-Fi & Sync")
        local large_note = (#pending > 25) and _("\n(You can tap anytime to pause — progress is saved.)") or ""
        self:_scheduleIn(0.2, function()
            local prompt_text = (getTargetSyncTier() == "tier1")
                and string.format(
                    _("%d book(s) don't have synced Genre & Length metadata yet.\n\n%s%s\n(Add a Hardcover or AI key in Configure API Keys for Mood, Pace & Series.)"),
                    #pending, action_prompt, large_note
                )
                or string.format(
                    _("%d book(s) don't have synced Genre, Mood & Pace metadata yet.\n\n%s%s"),
                    #pending, action_prompt, large_note
                )
            if #pending > 10 and is_online then
                local dlg
                dlg = ButtonDialog:new{
                    title = prompt_text,
                    buttons = {
                        {
                            {
                                text = _("Sync in Background"),
                                callback = function()
                                    UIManager:close(dlg)
                                    UIManager:show(InfoMessage:new{
                                        text = string.format(_("Syncing %d books in the background — you can keep browsing."), #pending),
                                        timeout = 3,
                                    })
                                    self:startPassiveSync(pending, { max_books = #pending, notify_done = true })
                                end,
                            },
                        },
                        {
                            {
                                text = ok_label,
                                callback = function()
                                    UIManager:close(dlg)
                                    self:syncMetadataOverWifi()
                                end,
                            },
                            {
                                text = _("Not Now"),
                                callback = function()
                                    UIManager:close(dlg)
                                end,
                            },
                        },
                    },
                }
                UIManager:show(dlg)
            else
                UIManager:show(ConfirmBox:new{
                    text = prompt_text,
                    cancel_text = _("Not Now"),
                    ok_text = ok_label,
                    ok_callback = function()
                        self:syncMetadataOverWifi()
                    end,
                })
            end
        end)
    end
end

function BookGauge:syncMetadataOverWifi()
    if self._sync_running then
        UIManager:show(InfoMessage:new{ text = _("Metadata sync is already running."), timeout = 3 })
        return
    end
    self._sync_running = true

    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    local wifi_was_off = false
    if ok_nm and NetworkMgr then
        if type(NetworkMgr.isWifiOn) == "function" then
            local ok_w, is_on = pcall(NetworkMgr.isWifiOn, NetworkMgr)
            if ok_w and is_on == false then
                wifi_was_off = true
            end
        elseif type(NetworkMgr.isOnline) == "function" then
            local ok_o, is_on = pcall(NetworkMgr.isOnline, NetworkMgr)
            if ok_o and is_on == false then
                wifi_was_off = true
            end
        end
    end

    local function restoreWifiIfNeeded()
        if wifi_was_off and ok_nm and NetworkMgr and type(NetworkMgr.turnOffWifi) == "function" then
            pcall(NetworkMgr.turnOffWifi, NetworkMgr, nil, false)
            return true
        end
        return false
    end

    local function startSync()
        if self._closed then
            self._sync_running = false
            return
        end
        local ok_prep, pending, skipped = xpcall(function()
            local root = Store.getBooksRoot()
            return self:getPendingSyncBooks(root, true)
        end, debug.traceback)
        if not ok_prep then
            self._sync_running = false
            logError("BookGauge sync prepare error:", pending)
            UIManager:show(InfoMessage:new{ text = _("Could not prepare metadata sync. Check crash.log for details.") })
            return
        end

        if #pending == 0 then
            self._sync_running = false
            local wifi_off_note = restoreWifiIfNeeded() and _("\nWi-Fi turned back off.") or ""
            local tier_note = (getTargetSyncTier() == "tier1")
                and _("\n\nNote: Using basic Open Library metadata (no Hardcover or AI token configured). Add a token in Configure API Keys for Pace, Effort, Mood & Series.")
                or ""
            UIManager:show(InfoMessage:new{
                text = string.format(_("All %d books are already synced.%s%s"), skipped, wifi_off_note, tier_note),
                timeout = (tier_note == "") and 3 or nil,
            })
            return
        end

        local ok_trap, Trapper = pcall(require, "ui/trapper")
        if not ok_trap or not Trapper then
            self._sync_running = false
            UIManager:show(InfoMessage:new{ text = _("Background sync helper (ui/trapper) unavailable.") })
            return
        end

        local MAX_FAILED_RUN = 3
        local ai_cfg = Store.discoverAIKey()
        local hc_tok = (ai_cfg == nil) and Store.discoverHardcoverToken() or nil
        local use_ai_batch = (ai_cfg ~= nil) and (#pending >= 2)
        local use_hc_batch = (not use_ai_batch) and (hc_tok ~= nil) and (#pending >= 2)
        local is_openlibrary = (ai_cfg == nil) and (hc_tok == nil)
        local PACE_DELAY = is_openlibrary and 1.0 or (use_hc_batch and 0.6 or 0.35)
        local FLUSH_EVERY = 10
        local AI_BATCH_SIZE = 8
        local HC_BATCH_SIZE = 6

        local active_breathe_timer = nil
        local function breathe(sec)
            local co = coroutine.running()
            if co then
                local resumed = false
                local timer_cb
                timer_cb = function()
                    if active_breathe_timer == timer_cb then
                        active_breathe_timer = nil
                    end
                    if resumed then return end
                    resumed = true
                    if coroutine.status(co) == "suspended" then
                        local ok_res, err_res = coroutine.resume(co)
                        if not ok_res then
                            logError("BookGauge breathe resume error:", err_res)
                        end
                    end
                end
                active_breathe_timer = timer_cb
                UIManager:scheduleIn(sec or 0, timer_cb)
                coroutine.yield()
                resumed = true
                if active_breathe_timer == timer_cb then
                    active_breathe_timer = nil
                end
                pcall(UIManager.unschedule, UIManager, timer_cb)
            end
        end

        local ok_wrap, err_wrap = pcall(Trapper.wrap, Trapper, function()
            local updated, failed, failed_run = 0, 0, 0
            local cancelled, stopped_early = false, false
            local last_err = nil
            local total = #pending
            local unsaved_count = 0

            pcall(UIManager.preventStandby, UIManager)
            local ok_run, err_run = xpcall(function()
                if use_ai_batch then
                    local i = 1
                    while i <= total do
                        local j = math.min(total, i + AI_BATCH_SIZE - 1)
                        local go_on = Trapper:info(string.format(
                            _("Syncing %d–%d / %d (AI batch)\n\n(Tap anywhere to stop — progress is saved)"),
                            i, j, total
                        ))
                        if not go_on then
                            cancelled = true
                            break
                        end

                        local batch_items = {}
                        for k = i, j do
                            local b = pending[k]
                            local m = Meta.parseBookMeta(b.path, false)
                            local title = m.title or b.name:gsub("%.[^%.]+$", "")
                            table.insert(batch_items, { path = b.path, title = title, author = m.authors })
                        end

                        local b_upd, b_fail, b_err = Enrich.enrichBatchAI(batch_items, ai_cfg)
                        updated = updated + b_upd
                        failed = failed + b_fail
                        if b_err then last_err = b_err end
                        if b_upd > 0 then
                            failed_run = 0
                        else
                            failed_run = failed_run + 1
                            if failed_run >= MAX_FAILED_RUN then
                                stopped_early = true
                                break
                            end
                        end

                        i = j + 1
                        if i <= total then
                            breathe(PACE_DELAY)
                        end
                    end
                elseif use_hc_batch then
                    local i = 1
                    while i <= total do
                        local j = math.min(total, i + HC_BATCH_SIZE - 1)
                        local go_on = Trapper:info(string.format(
                            _("Syncing %d–%d / %d (Hardcover batch)\n\n(Tap anywhere to stop — progress is saved)"),
                            i, j, total
                        ))
                        if not go_on then
                            cancelled = true
                            break
                        end

                        local batch_items = {}
                        for k = i, j do
                            local b = pending[k]
                            local m = Meta.parseBookMeta(b.path, false)
                            local title = m.title or b.name:gsub("%.[^%.]+$", "")
                            table.insert(batch_items, { path = b.path, title = title, author = m.authors })
                        end

                        local b_upd, b_fail, b_err = Enrich.enrichBatchHardcover(batch_items, hc_tok)
                        updated = updated + b_upd
                        failed = failed + b_fail
                        if b_err then last_err = b_err end
                        if b_upd > 0 then
                            failed_run = 0
                        else
                            failed_run = failed_run + 1
                            if failed_run >= MAX_FAILED_RUN then
                                stopped_early = true
                                break
                            end
                        end

                        i = j + 1
                        if i <= total then
                            breathe(PACE_DELAY)
                        end
                    end
                else
                    for i, b in ipairs(pending) do
                        local m = Meta.parseBookMeta(b.path, false)
                        local title = m.title or b.name:gsub("%.[^%.]+$", "")
                        local go_on = Trapper:info(string.format(
                            _("Syncing %d / %d\n%s\n\n(Tap anywhere to stop — progress is saved)"),
                            i, total, title
                        ))
                        if not go_on then
                            cancelled = true
                            break
                        end

                        local res, err = Enrich.enrichBook(b.path, title, m.authors, true)
                        if res then
                            updated = updated + 1
                            unsaved_count = unsaved_count + 1
                            failed_run = 0
                            if unsaved_count >= FLUSH_EVERY then
                                Store.flushCache()
                                unsaved_count = 0
                            end
                        else
                            failed = failed + 1
                            failed_run = failed_run + 1
                            last_err = err
                            if err == "No Open Library match" or err == "No Hardcover match" then
                                unsaved_count = unsaved_count + 1
                            end
                            if failed_run >= MAX_FAILED_RUN then
                                stopped_early = true
                                break
                            end
                        end

                        if i < total then
                            breathe(PACE_DELAY)
                        end
                    end
                end
            end, debug.traceback)

            if unsaved_count > 0 then
                pcall(Store.flushCache)
            end

            local wifi_off_note = ""
            if wifi_was_off then
                pcall(Trapper.info, Trapper, _("Turning off Wi-Fi..."))
                if restoreWifiIfNeeded() then
                    wifi_off_note = _("\nWi-Fi turned back off.")
                end
            end

            if active_breathe_timer then
                pcall(UIManager.unschedule, UIManager, active_breathe_timer)
                active_breathe_timer = nil
            end

            pcall(Trapper.reset, Trapper)
            pcall(UIManager.allowStandby, UIManager)
            self._sync_running = false
            Meta.invalidateCache()
            if updated > 0 then
                notifySyncProgressUI(true)
            end

            if not ok_run then
                logError("BookGauge sync error:", err_run)
                UIManager:show(InfoMessage:new{
                    text = _("Metadata sync encountered an unexpected error. Check crash.log for details.") .. wifi_off_note,
                })
                return
            end

            local status_line = _("Metadata sync complete.")
            if cancelled then
                status_line = _("Metadata sync paused (progress saved — run again to resume).")
            elseif stopped_early then
                status_line = string.format(_("Sync stopped early after %d consecutive errors."), MAX_FAILED_RUN)
            end

            local tier_note = (getTargetSyncTier() == "tier1")
                and _("\n\nNote: Synced with basic Open Library metadata (no Hardcover or AI token configured). Add a token in Configure API Keys for Pace, Effort, Mood & Series.")
                or ""
            local msg = string.format(
                "%s\n\nUpdated: %d\nAlready cached: %d\nFailed: %d%s%s%s",
                status_line, updated, skipped, failed,
                last_err and ("\n\nLast error: " .. tostring(last_err)) or "",
                wifi_off_note,
                tier_note
            )
            UIManager:show(InfoMessage:new{ text = msg })
        end)
        if not ok_wrap then
            if active_breathe_timer then
                pcall(UIManager.unschedule, UIManager, active_breathe_timer)
                active_breathe_timer = nil
            end
            self._sync_running = false
            logError("BookGauge sync trapper wrap error:", err_wrap)
            UIManager:show(InfoMessage:new{ text = _("Could not start metadata sync. Check crash.log for details.") })
        end
    end

    if ok_nm and NetworkMgr and type(NetworkMgr.runWhenOnline) == "function" then
        if wifi_was_off then
            UIManager:show(InfoMessage:new{ text = _("Turning on Wi-Fi..."), timeout = 2 })
        end
        local ok_rwo, err_rwo = pcall(NetworkMgr.runWhenOnline, NetworkMgr, startSync)
        if not ok_rwo then
            self._sync_running = false
            logError("BookGauge runWhenOnline error:", err_rwo)
            UIManager:show(InfoMessage:new{ text = _("Could not start Wi-Fi sync. Please try again.") })
        end
    else
        local ok_s, err_s = pcall(startSync)
        if not ok_s then
            self._sync_running = false
            logError("BookGauge sync start error:", err_s)
            UIManager:show(InfoMessage:new{ text = _("Could not start metadata sync. Please try again.") })
        end
    end
end

function BookGauge:exportGenresToCollections(skip_confirm)
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local root = Store.getBooksRoot()
    local genres = Meta.scanTopGenres(root) or {}
    if #genres == 0 then
        UIManager:show(InfoMessage:new{ text = _("No genres found to export.") })
        return
    end
    local function doExport()
        local exported_colls = 0
        local exported_books = 0
        local ok_op, err_op = xpcall(function()
            for _, g in ipairs(genres) do
                if g and type(g.label) == "string" and g.label ~= "" and type(g.books) == "table" and #g.books > 0 then
                    local cname = "BG: " .. g.label
                    if not (ReadCollection.coll and ReadCollection.coll[cname]) then
                        ReadCollection:addCollection(cname)
                    end
                    for _, b in ipairs(g.books) do
                        if b and b.path and b.path ~= "" then
                            ReadCollection:addItem(b.path, cname)
                            exported_books = exported_books + 1
                        end
                    end
                    exported_colls = exported_colls + 1
                end
            end
            ReadCollection:write()
        end, debug.traceback)
        if not ok_op then
            logError("BookGauge export genres error:", err_op)
            UIManager:show(InfoMessage:new{ text = _("Could not export genre collections. Please try again.") })
            return 0, 0
        end
        UIManager:show(InfoMessage:new{
            text = string.format(
                _("Exported %d genre collections (%d books) prefixed with 'BG: '.\n\nThey are now visible in KOReader, SimpleUI, ZenOS & Project: Title."),
                exported_colls, exported_books
            ),
            timeout = 4,
        })
        return exported_colls, exported_books
    end

    if skip_confirm then
        return doExport()
    end
    UIManager:show(ConfirmBox:new{
        text = string.format(
            _("Export %d BookGauge genres as KOReader Collections (prefixed with 'BG: ')?\n\nYour existing personal collections will not be modified, and you can remove 'BG: ' collections anytime."),
            #genres
        ),
        ok_text = _("Export"),
        ok_callback = doExport,
    })
end

function BookGauge:removeExportedCollections()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return 0
    end
    local to_remove = {}
    for name in pairs(ReadCollection.coll or {}) do
        if type(name) == "string" and name:sub(1, 4) == "BG: " then
            table.insert(to_remove, name)
        end
    end
    if #to_remove == 0 then
        UIManager:show(InfoMessage:new{ text = _("No 'BG: ' collections found to remove.") })
        return 0
    end
    local ok_op, err_op = xpcall(function()
        for _, name in ipairs(to_remove) do
            if type(ReadCollection.removeCollection) == "function" then
                ReadCollection:removeCollection(name)
            elseif ReadCollection.coll then
                ReadCollection.coll[name] = nil
            end
        end
        ReadCollection:write()
    end, debug.traceback)
    if not ok_op then
        logError("BookGauge remove exported collections error:", err_op)
        UIManager:show(InfoMessage:new{ text = _("Could not remove exported collections. Please try again.") })
        return 0
    end
    UIManager:show(InfoMessage:new{
        text = string.format(_("Removed %d 'BG: ' collections. Personal collections were left untouched."), #to_remove),
        timeout = 3,
    })
    return #to_remove
end

function BookGauge:promptCreateCollection()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local dlg
    dlg = InputDialog:new{
        title = _("Create Collection (shared with SimpleUI & Bookshelf)"),
        input_hint = _("e.g., Cozy Night Reads"),
        buttons = {
            {
                { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                {
                    text = _("Create"),
                    is_enter_default = true,
                    callback = function()
                        local name = (dlg:getInputText() or ""):match("^%s*(.-)%s*$")
                        UIManager:close(dlg)
                        if name ~= "" then
                            if not (ReadCollection.coll and ReadCollection.coll[name]) then
                                local ok_op, err_op = xpcall(function()
                                    ReadCollection:addCollection(name)
                                    ReadCollection:write()
                                end, debug.traceback)
                                if not ok_op then
                                    logError("BookGauge create collection error:", err_op)
                                    UIManager:show(InfoMessage:new{ text = _("Could not create collection. Please try again.") })
                                else
                                    UIManager:show(InfoMessage:new{ text = string.format(_("Created collection '%s'."), name) })
                                end
                            else
                                UIManager:show(InfoMessage:new{ text = string.format(_("Collection '%s' already exists."), name) })
                            end
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function BookGauge:promptManageCollections(page)
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local names = {}
    for name in pairs(ReadCollection.coll or {}) do
        if name:lower() ~= "favorites" then
            table.insert(names, name)
        end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)

    local per_page = 8
    local total_pages = math.max(1, math.ceil(#names / per_page))
    local cur_page = math.max(1, math.min(page or 1, total_pages))
    local start_i = (cur_page - 1) * per_page + 1
    local end_i = math.min(#names, start_i + per_page - 1)

    local dlg
    local btns = {}
    table.insert(btns, {
        {
            text = _("+ Create New Collection"),
            callback = function()
                UIManager:close(dlg)
                self:promptCreateCollection()
            end,
        },
    })
    for idx = start_i, end_i do
        local name = names[idx]
        local count = 0
        for k in pairs((ReadCollection.coll and ReadCollection.coll[name]) or {}) do count = count + 1 end
        table.insert(btns, {
            {
                text = string.format(_("Delete '%s' (%d)"), name, count),
                callback = function()
                    UIManager:close(dlg)
                    UIManager:show(ConfirmBox:new{
                        text = string.format(_("Delete collection '%s' (%d books)?\nThis also removes it from SimpleUI & Bookshelf."), name, count),
                        ok_text = _("Delete"),
                        ok_callback = function()
                            local ok_op, err_op = xpcall(function()
                                ReadCollection:removeCollection(name)
                                ReadCollection:write()
                            end, debug.traceback)
                            if not ok_op then
                                logError("BookGauge delete collection error:", err_op)
                                UIManager:show(InfoMessage:new{ text = _("Could not delete collection. Please try again.") })
                            else
                                UIManager:show(InfoMessage:new{ text = string.format(_("Deleted collection '%s'."), name) })
                            end
                        end,
                    })
                end,
            },
        })
    end
    if total_pages > 1 then
        table.insert(btns, {
            {
                text = _("← Prev"),
                enabled = cur_page > 1,
                callback = function()
                    UIManager:close(dlg)
                    self:promptManageCollections(cur_page - 1)
                end,
            },
            {
                text = string.format(_("Page %d / %d"), cur_page, total_pages),
                enabled = false,
            },
            {
                text = _("Next →"),
                enabled = cur_page < total_pages,
                callback = function()
                    UIManager:close(dlg)
                    self:promptManageCollections(cur_page + 1)
                end,
            },
        })
    end
    table.insert(btns, {
        { text = _("Close"), callback = function() UIManager:close(dlg) end },
    })
    dlg = ButtonDialog:new{
        title = _("Manage Collections (KOReader / SimpleUI / Bookshelf)"),
        buttons = btns,
    }
    UIManager:show(dlg)
end

function BookGauge:addToMainMenu(menu_items)
    local function makeTierItem(label, tier_val)
        return {
            text = label,
            checked_func = function() return Store.getDebugTier() == tier_val end,
            callback = function() Store.setDebugTier(tier_val) end,
        }
    end

    local sub_items = {
        {
            text = _("Open Book Mood Browser"),
            callback = function() self:showMode("genres") end,
        },
        {
            text = _("Mood Picker (Filter & Surprise Me)"),
            callback = function()
                local root = Store.getBooksRoot()
                local tier = resolveActiveTier(root)
                showMoodPickerDialog(function() self:showMode("genres") end, tier, function(m) self:showMode(m) end)
            end,
        },
        {
            text_func = function()
                if _bg_sync_state.active then
                    return string.format(_("Sync Status (%d/%d)"), _bg_sync_state.done or 0, _bg_sync_state.total or 0)
                end
                return _("Sync Metadata over Wi-Fi")
            end,
            callback = function()
                if _bg_sync_state.active then
                    self:showBackgroundSyncStatus()
                else
                    self:syncMetadataOverWifi()
                end
            end,
        },
        {
            text = _("Auto-Sync New Books (When Online)"),
            checked_func = function() return Store.isAutoSyncOnline() end,
            callback = function() Store.setAutoSyncOnline(not Store.isAutoSyncOnline()) end,
        },
        {
            text = _("Hide Finished Books (Unread Only)"),
            checked_func = function() return Store.isHideFinished() end,
            callback = function() Store.setHideFinished(not Store.isHideFinished()) end,
        },
        {
            text = _("Genre Source"),
            sub_item_table = {
                {
                    text = _("Automatic (Book Tags & Synced Genres)"),
                    checked_func = function() return Store.getGenreSource() == "tags" end,
                    callback = function() Store.setGenreSource("tags") end,
                },
                {
                    text = _("Folders (Genre / Sub-Genre folders)"),
                    checked_func = function() return Store.getGenreSource() == "folders" end,
                    callback = function() Store.setGenreSource("folders") end,
                },
                {
                    text = _("Collections (SimpleUI / Bookshelf / KOReader)"),
                    checked_func = function() return Store.getGenreSource() == "collections" end,
                    callback = function() Store.setGenreSource("collections") end,
                },
            },
        },
        {
            text = _("Manage Collections"),
            callback = function() self:promptManageCollections() end,
        },
        {
            text = _("Configure API Keys"),
            sub_item_table = {
                {
                    text = _("Set Hardcover Token"),
                    callback = function() self:promptHardcoverToken() end,
                },
                {
                    text = _("Set AI Provider & Key"),
                    callback = function() self:promptAIConfig() end,
                },
                {
                    text = _("Detected Credentials Status"),
                    callback = function()
                        local unused, hc_src = Store.discoverHardcoverToken()
                        local ai = Store.discoverAIKey()
                        local eff = resolveActiveTier(Store.getBooksRoot())
                        local limit_note = (not hc_src and not ai)
                            and _("\n\nStandard mode: Add a Hardcover or AI key to unlock Pace, Effort to Read, Mood & online Series.")
                            or ""
                        local msg = string.format(
                            "Library Root: %s\nMetadata Mode: %s\nGenre Source: %s\n\nHardcover Token: %s\nAI API Key: %s%s",
                            Store.getBooksRoot(),
                            MODE_LABELS[eff] or eff,
                            Store.getGenreSource(),
                            hc_src and ("Found (" .. hc_src .. ")") or "Not configured",
                            ai and ("Found (" .. ai.provider .. " via " .. ai.source .. ")") or "Not configured",
                            limit_note
                        )
                        UIManager:show(InfoMessage:new{ text = msg })
                    end,
                },
            },
        },
        {
            text = _("Open BookGauge on Startup"),
            checked_func = function() return Store.isOpenOnStartup() end,
            callback = function() Store.setOpenOnStartup(not Store.isOpenOnStartup()) end,
        },
        {
            text = _("Use as ZenOS Library Button"),
            checked_func = function() return Store.isTakeoverZenLibrary() end,
            callback = function() Store.setTakeoverZenLibrary(not Store.isTakeoverZenLibrary()) end,
        },
        {
            text = _("Hide Metadata Tip Banner"),
            checked_func = function() return Store.isHideBanner() end,
            callback = function() Store.setHideBanner(not Store.isHideBanner()) end,
        },
        {
            text = _("Rescan Library Cache"),
            callback = function()
                Meta.invalidateCache()
                UIManager:show(InfoMessage:new{ text = _("Library cache cleared. Will refresh on next open.") })
            end,
        },
        {
            text = _("Customize Tabs"),
            sub_item_table = (function()
                local cached_tier, cached_root, cached_dbg, cached_at = nil, nil, nil, 0
                local function getMenuTier()
                    local root = Store.getBooksRoot()
                    local dbg = Store.isDebugMode() and (Store.getDebugTier() or "") or ""
                    local now = os.time()
                    if cached_tier and cached_root == root and cached_dbg == dbg and (now - cached_at) < 2 then
                        return cached_tier
                    end
                    cached_tier = resolveActiveTier(root)
                    cached_root = root
                    cached_dbg = dbg
                    cached_at = now
                    return cached_tier
                end
                local function makeTabToggle(tab_id, label)
                    return {
                        text = label,
                        checked_func = function()
                            return isTabEnabled(tab_id, getMenuTier())
                        end,
                        callback = function()
                            local cur = isTabEnabled(tab_id, getMenuTier())
                            Store.setTabVisible(tab_id, not cur)
                        end,
                    }
                end
                return {
                    makeTabToggle("series",  _("Series (Ordered #1, #2, #3)")),
                    makeTabToggle("effort",  _("Effort to Read")),
                    makeTabToggle("pace",    _("Pace")),
                    makeTabToggle("moods",   _("Moods")),
                    makeTabToggle("length",  _("Length (Reading Time)")),
                    makeTabToggle("authors", _("Authors")),
                    makeTabToggle("reading", _("Currently Reading & Recent")),
                    {
                        text = _("Reset Tabs to Defaults"),
                        callback = function()
                            Store.resetVisibleTabs()
                            UIManager:show(InfoMessage:new{ text = _("Tabs reset to defaults.") })
                        end,
                    },
                }
            end)(),
        },
        {
            text = _("Series Display"),
            sub_item_table = {
                {
                    text = _("Nested (Series → Sub-Series & All)"),
                    checked_func = function() return Store.getSeriesMode() == "nested" end,
                    callback = function() Store.setSeriesMode("nested") end,
                },
                {
                    text = _("Flat (Publication Order Only)"),
                    checked_func = function() return Store.getSeriesMode() == "flat" end,
                    callback = function() Store.setSeriesMode("flat") end,
                },
                {
                    text = _("Sub-Series (Reading Arcs Top-Level)"),
                    checked_func = function() return Store.getSeriesMode() == "subseries" end,
                    callback = function() Store.setSeriesMode("subseries") end,
                },
            },
        },
        {
            text = _("Extra Book Folders (SD Card / Multi-Root)"),
            callback = function()
                local extras = Store.getExtraRoots()
                local summary = #extras > 0
                    and (_("Currently scanning extra folders:\n• ") .. table.concat(extras, "\n• "))
                    or _("No extra folders configured. Add a secondary path (e.g. external microSD card) to include its books.")
                local dlg
                local btns = {
                    {
                        {
                            text = _("Add Folder Path"),
                            callback = function()
                                UIManager:close(dlg)
                                local in_dlg
                                in_dlg = InputDialog:new{
                                    title = _("Add Extra Book Folder"),
                                    input_hint = _("/mnt/sd/Books"),
                                    buttons = {
                                        {
                                            { text = _("Cancel"), callback = function() UIManager:close(in_dlg) end },
                                            {
                                                text = _("Add"),
                                                is_enter_default = true,
                                                callback = function()
                                                    local p = (in_dlg:getInputText() or ""):match("^%s*(.-)%s*$")
                                                    UIManager:close(in_dlg)
                                                    if p ~= "" then
                                                        Store.addExtraRoot(p)
                                                        Meta.invalidateCache()
                                                        UIManager:show(InfoMessage:new{ text = string.format(_("Added extra folder:\n%s"), p) })
                                                    end
                                                end,
                                            },
                                        },
                                    },
                                }
                                UIManager:show(in_dlg)
                                in_dlg:onShowKeyboard()
                            end,
                        },
                    },
                }
                for _, ep in ipairs(extras) do
                    local path_to_rm = ep
                    table.insert(btns, {
                        {
                            text = _("Remove: ") .. path_to_rm,
                            callback = function()
                                UIManager:close(dlg)
                                Store.removeExtraRoot(path_to_rm)
                                Meta.invalidateCache()
                                UIManager:show(InfoMessage:new{ text = string.format(_("Removed extra folder:\n%s"), path_to_rm) })
                            end,
                        },
                    })
                end
                table.insert(btns, { { text = _("Close"), callback = function() UIManager:close(dlg) end } })
                dlg = ButtonDialog:new{ title = summary, buttons = btns }
                UIManager:show(dlg)
            end,
        },
        {
            text = _("Exclude Folders (Optional)"),
            callback = function()
                local excluded = Store.getExcludedFolders()
                local summary = #excluded > 0
                    and (_("Excluded folder names/paths:\n• ") .. table.concat(excluded, "\n• "))
                    or _("No folders excluded (all subfolders are shown by default). Optionally exclude folders like Wallabag, RSS, or Manuals.")
                local dlg
                local btns = {
                    {
                        {
                            text = _("Add Folder to Exclude"),
                            callback = function()
                                UIManager:close(dlg)
                                local in_dlg
                                in_dlg = InputDialog:new{
                                    title = _("Exclude Folder Name or Path"),
                                    input_hint = _("e.g. Wallabag"),
                                    buttons = {
                                        {
                                            { text = _("Cancel"), callback = function() UIManager:close(in_dlg) end },
                                            {
                                                text = _("Exclude"),
                                                is_enter_default = true,
                                                callback = function()
                                                    local name = (in_dlg:getInputText() or ""):match("^%s*(.-)%s*$")
                                                    UIManager:close(in_dlg)
                                                    if name ~= "" then
                                                        Store.addExcludedFolder(name)
                                                        Meta.invalidateCache()
                                                        UIManager:show(InfoMessage:new{ text = string.format(_("Excluded folder: %s"), name) })
                                                    end
                                                end,
                                            },
                                        },
                                    },
                                }
                                UIManager:show(in_dlg)
                                in_dlg:onShowKeyboard()
                            end,
                        },
                    },
                }
                for _, ex in ipairs(excluded) do
                    local ex_to_rm = ex
                    table.insert(btns, {
                        {
                            text = _("Stop excluding: ") .. ex_to_rm,
                            callback = function()
                                UIManager:close(dlg)
                                Store.removeExcludedFolder(ex_to_rm)
                                Meta.invalidateCache()
                                UIManager:show(InfoMessage:new{ text = string.format(_("Included folder again: %s"), ex_to_rm) })
                            end,
                        },
                    })
                end
                table.insert(btns, { { text = _("Close"), callback = function() UIManager:close(dlg) end } })
                dlg = ButtonDialog:new{ title = summary, buttons = btns }
                UIManager:show(dlg)
            end,
        },
        {
            text = _("Export to KOReader Collections"),
            sub_item_table = {
                {
                    text = _("Export Top Genres as Collections (BG: ...)"),
                    callback = function() self:exportGenresToCollections(false) end,
                },
                {
                    text = _("Remove Exported 'BG: ' Collections"),
                    callback = function() self:removeExportedCollections() end,
                },
            },
        },
        {
            text = _("Force Re-Sync All Metadata"),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = _("Clear cached online metadata and re-sync all books over Wi-Fi?"),
                    ok_text = _("Force Re-Sync"),
                    ok_callback = function()
                        Store.clearEnrichmentCache()
                        Meta.invalidateCache()
                        self:syncMetadataOverWifi()
                    end,
                })
            end,
        },
    }
    local ok_col, is_col_screen = pcall(function() return Screen:isColorScreen() end)
    if ok_col and is_col_screen then
        table.insert(sub_items, {
            text = _("Color Accents"),
            checked_func = function() return Store.isColorAccentsEnabled() end,
            callback = function() Store.setColorAccentsEnabled(not Store.isColorAccentsEnabled()) end,
        })
    end
    if Store.isDebugMode() then
        table.insert(sub_items, {
            text = _("Debug Mode (Show Metadata Switcher)"),
            checked_func = function() return Store.isDebugMode() end,
            callback = function() Store.setDebugMode(not Store.isDebugMode()) end,
        })
        table.insert(sub_items, {
            text = _("Preview Metadata Mode"),
            sub_item_table = {
                makeTierItem(_("Auto (Use Highest Available)"), "auto"),
                makeTierItem(_("Standard (EPUB + Open Library)"), "tier1"),
                makeTierItem(_("Hardcover Community"), "tier2"),
                makeTierItem(_("Full AI Enrichment"), "tier3"),
            },
        })
    end

    -- 1-tap shortcut directly in native KOReader's top-level Main (☰) menu alongside History & Collections
    if not (self.ui and self.ui.document) then
        menu_items.bookgauge_quick_open = {
            text = _("Book Mood Browser"),
            sorting_hint = "main",
            callback = function() self:showMode("genres") end,
        }
    end

    menu_items.bookgauge = {
        text = _("Book Mood Browser"),
        sorting_hint = "tools",
        sub_item_table = sub_items,
    }
end

function BookGauge:showGroupedMode(mode_id, title, groups, tier, switch_cb, tier_cb)
    local entries = {}
    for idx, g in ipairs(groups) do
        local grp = g
        table.insert(entries, {
            label = grp.label,
            subtitle = grp.subtitle or string.format("%d %s", #grp.books, #grp.books == 1 and "book" or "books"),
            books = grp.books,
            on_select = function()
                if grp.subgenres and #grp.subgenres > 0 then
                    self:showSubGenres(grp, tier, switch_cb, mode_id)
                else
                    UIManager:show(BookCardsScreen:new{
                        genre_label = grp.label,
                        books = grp.books,
                        tier = tier,
                        on_back = function() self:showMode(mode_id) end,
                        on_refresh = function() self:showMode(mode_id) end,
                    })
                end
            end,
        })
    end
    UIManager:show(GenreGridScreen:new{
        title = title,
        entries = entries,
        tier = tier,
        active_mode = mode_id,
        on_switch_mode = switch_cb,
        on_tier_changed = tier_cb,
        on_refresh = function() self:showMode(mode_id) end,
    })
end

function BookGauge:runBackgroundIndex(missing)
    if self._bg_indexing or type(missing) ~= "table" or #missing == 0 then
        return
    end
    self._bg_indexing = true
    Meta.setDeferSyncExtract(true)
    local total = #missing
    local idx = 1

    local function step()
        if self._closed or not self._bg_indexing or idx > total then
            local finished = (not self._closed) and (idx > total)
            self._bg_indexing = false
            Meta.setDeferSyncExtract(false)
            Meta.invalidateCache()
            if finished then
                UIManager:show(InfoMessage:new{
                    text = string.format(_("Library ready (%d books indexed)."), total),
                    timeout = 3,
                })
            end
            return
        end
        local b = missing[idx]
        if b and b.path then
            Meta.indexSingleBook(b.path)
        end
        idx = idx + 1
        self:_scheduleIn(0.25, step)
    end

    self:_scheduleIn(0.3, step)
end

function BookGauge:runForegroundIndex(missing, mode_id)
    if type(missing) ~= "table" or #missing == 0 then
        self:showMode(mode_id, true)
        return
    end
    local total = #missing
    local idx = 1
    local cancelled = false
    local replacing_progress = false
    local progress_msg = nil

    local function showProgress(current, name)
        if progress_msg then
            replacing_progress = true
            UIManager:close(progress_msg)
            replacing_progress = false
        end
        local short_name = utf8Truncate((name or ""):gsub("%.[^%.]+$", ""), 42)
        progress_msg = InfoMessage:new{
            text = string.format(
                _("Preparing library: %d / %d\n%s\n\nTap to continue in background"),
                current, total, short_name
            ),
            dismiss_callback = function()
                if not replacing_progress and not cancelled and not self._closed and idx <= total then
                    cancelled = true
                    self._active_progress_msg = nil
                    local remaining = {}
                    for i = idx, total do
                        table.insert(remaining, missing[i])
                    end
                    self:runBackgroundIndex(remaining)
                    self:showMode(mode_id, true)
                end
            end,
        }
        self._active_progress_msg = progress_msg
        UIManager:show(progress_msg)
        UIManager:forceRePaint()
    end

    local function step()
        if cancelled or self._closed then return end
        if idx > total then
            cancelled = true
            if progress_msg then
                replacing_progress = true
                UIManager:close(progress_msg)
                replacing_progress = false
                progress_msg = nil
                self._active_progress_msg = nil
            end
            Meta.setDeferSyncExtract(false)
            Meta.invalidateCache()
            self:showMode(mode_id, true)
            return
        end
        local b = missing[idx]
        showProgress(idx, b and b.name or "")
        if b and b.path then
            Meta.indexSingleBook(b.path)
        end
        idx = idx + 1
        self:_scheduleIn(0.02, step)
    end

    self:_scheduleIn(0.02, step)
end

function BookGauge:showMode(mode_id, skip_index_prompt)
    local ok, err = xpcall(function()
        local root = Store.getBooksRoot()
        if not skip_index_prompt and not self._bg_indexing then
            local missing = Meta.getUnindexedBooks(root)
            if #missing >= 4 then
                local dlg
                dlg = ButtonDialog:new{
                    title = string.format(
                        _("Preparing Library (%d unindexed books)\n\nBookGauge needs to index metadata & covers once so Genres and Covers open instantly."),
                        #missing
                    ),
                    buttons = {
                        {
                            {
                                text = _("Index now (live progress)"),
                                callback = function()
                                    UIManager:close(dlg)
                                    self:runForegroundIndex(missing, mode_id)
                                end,
                            },
                        },
                        {
                            {
                                text = _("Prep in background & open now"),
                                callback = function()
                                    UIManager:close(dlg)
                                    self:runBackgroundIndex(missing)
                                    self:showMode(mode_id, true)
                                end,
                            },
                        },
                        {
                            {
                                text = _("Skip for now"),
                                callback = function()
                                    UIManager:close(dlg)
                                    Meta.setDeferSyncExtract(true)
                                    self:showMode(mode_id, true)
                                end,
                            },
                        },
                    },
                }
                UIManager:show(dlg)
                return
            end
        end

        local tier = resolveActiveTier(root)
        local switch_cb = function(next_mode) self:showMode(next_mode) end
        local tier_cb = function() self:showMode("genres") end

        if mode_id == "genres" then
            local pending_sync = self:getPendingSyncBooks(root)
            local genres = Meta.scanTopGenres(root)
            local entries = {}
            for idx, g in ipairs(genres) do
                local genre_obj = g
                local sub_text = #genre_obj.subgenres > 0
                    and string.format("%d books · %d sub-genres", #genre_obj.books, #genre_obj.subgenres)
                    or string.format("%d %s", #genre_obj.books, #genre_obj.books == 1 and "book" or "books")
                table.insert(entries, {
                    label = genre_obj.label,
                    subtitle = sub_text,
                    books = genre_obj.books,
                    on_select = function()
                        if #genre_obj.subgenres > 0 then
                            self:showSubGenres(genre_obj, tier, switch_cb)
                        else
                            UIManager:show(BookCardsScreen:new{
                                genre_label = genre_obj.label,
                                books = genre_obj.books,
                                tier = tier,
                                on_back = function() self:showMode("genres") end,
                                on_refresh = function() self:showMode("genres") end,
                            })
                        end
                    end,
                })
            end
            UIManager:show(GenreGridScreen:new{
                title = _("Genres"),
                entries = entries,
                tier = tier,
                active_mode = "genres",
                unsynced_count = #pending_sync,
                on_sync = function()
                    self:openSyncActionOrStatus(function() self:showMode("genres") end)
                end,
                on_switch_mode = switch_cb,
                on_tier_changed = tier_cb,
                on_refresh = function() self:showMode("genres") end,
            })
            self:checkUnsyncedOnOpen(root, pending_sync)
        elseif mode_id == "series" then
            self:showGroupedMode("series", _("By Series"), Meta.groupBySeries(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
        elseif mode_id == "length" then
            self:showGroupedMode("length", _("By Length"), Meta.groupByLength(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
        elseif mode_id == "effort" then
            self:showGroupedMode("effort", _("By Effort to Read"), Meta.groupByEffort(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
        elseif mode_id == "pace" then
            self:showGroupedMode("pace", _("By Pace"), Meta.groupByPace(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
        elseif mode_id == "moods" then
            self:showGroupedMode("moods", _("By Mood"), Meta.groupByMoodTags(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
        elseif mode_id == "authors" then
            UIManager:show(AuthorsDirectoryScreen:new{
                authors = Meta.groupByAuthor(Meta.getLibraryBooks(root)),
                tier = tier,
                on_switch_mode = switch_cb,
                on_tier_changed = tier_cb,
                on_refresh = function() self:showMode("authors") end,
            })
        elseif mode_id == "reading" then
            UIManager:show(BookCardsScreen:new{
                genre_label = _("Currently Reading & Recent"),
                books = Meta.filterBooks(Store.getHistoryBooks()),
                tier = tier,
                active_mode = "reading",
                on_switch_mode = switch_cb,
                on_refresh = function() self:showMode("reading") end,
            })
        end
    end, debug.traceback)
    if not ok then
        logError("BookGauge error:", err)
        UIManager:show(InfoMessage:new{ text = _("BookGauge encountered an error. Check crash.log for details.") })
    end
end

function BookGauge:showSubGenres(genre_obj, tier, switch_cb, parent_mode)
    local back_mode = parent_mode or "genres"
    local entries = {}
    for idx, sg in ipairs(genre_obj.subgenres) do
        local sub_obj = sg
        table.insert(entries, {
            label = sub_obj.label,
            subtitle = sub_obj.subtitle or string.format("%d %s", #sub_obj.books, #sub_obj.books == 1 and "book" or "books"),
            books = sub_obj.books,
            on_select = function()
                UIManager:show(BookCardsScreen:new{
                    genre_label = sub_obj.full_label,
                    books = sub_obj.books,
                    tier = tier,
                    on_back = function() self:showSubGenres(genre_obj, tier, switch_cb, back_mode) end,
                    on_refresh = function() self:showMode(back_mode) end,
                })
            end,
        })
    end
    UIManager:show(GenreGridScreen:new{
        title = genre_obj.label,
        entries = entries,
        tier = tier,
        active_mode = back_mode,
        on_switch_mode = switch_cb,
        on_back = function() self:showMode(back_mode) end,
        on_tier_changed = function() self:showSubGenres(genre_obj, resolveActiveTier(Store.getBooksRoot()), switch_cb, back_mode) end,
        on_refresh = function() self:showMode(back_mode) end,
    })
end

return BookGauge
