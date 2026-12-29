local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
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

local TIER_LABELS = {
    tier1 = "T1: Zero-Setup",
    tier2 = "T2: Hardcover",
    tier3 = "T3: Full AI",
}

local function getFirstTabLabel()
    local src = Meta.getEffectiveGenreSource()
    if src == "collections" then return _("Collections") end
    if src == "tags" then return _("Topics") end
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

local function makeCoverThumbFromInfo(info, fallback_title, max_w, max_h)
    if info and info.cover_bb and info.cover_w and info.cover_h and info.cover_w > 0 and info.cover_h > 0 then
        local scale = math.min(max_w / info.cover_w, max_h / info.cover_h)
        local img = ImageWidget:new{
            image = info.cover_bb,
            scale_factor = scale,
            image_disposable = true,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = max_w, h = max_h },
            FrameContainer:new{
                padding = 0,
                margin = 0,
                bordersize = Screen:scaleBySize(1),
                color = Blitbuffer.COLOR_LIGHT_GRAY,
                img,
            },
        }
    end
    return FrameContainer:new{
        width = max_w,
        height = max_h,
        bordersize = Screen:scaleBySize(1),
        color = Blitbuffer.COLOR_LIGHT_GRAY,
        background = Blitbuffer.COLOR_GRAY_E,
        CenterContainer:new{
            dimen = Geom:new{ w = max_w - 4, h = max_h - 4 },
            TextBoxWidget:new{
                text = (info and info.title) or fallback_title,
                face = Font:getFace("smallinfofont", 11),
                width = max_w - Screen:scaleBySize(8),
                alignment = "center",
            },
        },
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
                    background = Blitbuffer.COLOR_BLACK,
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

local function buildUnreadToggle(on_toggle)
    local active = Store.isHideFinished()
    return Button:new{
        text = active and _("Unread ✓") or _("All"),
        bordersize = Screen:scaleBySize(1),
        radius = Screen:scaleBySize(4),
        padding_left = Screen:scaleBySize(8),
        padding_right = Screen:scaleBySize(8),
        padding_top = Screen:scaleBySize(3),
        padding_bottom = Screen:scaleBySize(3),
        text_font_size = 13,
        text_font_bold = active,
        callback = function()
            Store.setHideFinished(not active)
            if on_toggle then on_toggle() end
        end,
    }
end

local function buildDebugBadge(tier, on_cycle)
    if not Store.isDebugMode() then return nil end
    local label = "[" .. (TIER_LABELS[tier] or tier) .. "]"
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

-- Attach unified KOReader hardware keys + horizontal swipe paging to any screen widget.
local function attachPagingControls(widget)
    if Device:hasKeys() then
        widget.key_events = {
            NextPage = { { Device.input.group.PgFwd } },
            PrevPage = { { Device.input.group.PgBack } },
            CloseScreen = { { Device.input.group.Back } },
        }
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
    self.per_page = (Screen:getHeight() < Screen:getWidth()) and 2 or 3
    attachPagingControls(self)
    self:buildUI()
end

function BookCardsScreen:onCloseWidget()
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
    local gap_h = Screen:scaleBySize(14)
    local cover_w = Screen:scaleBySize(92)
    local cover_h = row_h - 2 * pad_v
    local text_w = row_w - cover_w - gap_h

    local title_str = meta.title or book.name:gsub("%.[^%.]+$", "")
    local cover_widget = makeCoverThumbFromInfo(meta, title_str, cover_w, cover_h)
    local author_str = (meta.authors or ""):gsub("[\r\n]+", ", ")
    local series_badge = Meta.formatSeriesBadge(meta)
    local author_parts = {}
    if author_str ~= "" then table.insert(author_parts, author_str) end
    if series_badge then table.insert(author_parts, "[" .. series_badge .. "]") end
    if meta.is_finished then table.insert(author_parts, "✓ Read") end
    local author_line = table.concat(author_parts, "  ·  ")
    local specs_str, sub_str, body_str = Meta.formatCardLines(meta, tier)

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
    if specs_str ~= "" then
        table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(5) })
        table.insert(col_items, TextBoxWidget:new{
            text = specs_str,
            face = Font:getFace("smallinfofont", 13),
            bold = true,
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
        table.insert(col_items, VerticalSpan:new{ width = Screen:scaleBySize(6) })
        table.insert(col_items, TextBoxWidget:new{
            text = body_str,
            face = Font:getFace("smallinfofont", 14),
            width = text_w,
            height = math.max(Screen:scaleBySize(44), cover_h - Screen:scaleBySize(98)),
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
        table.insert(lines, "Status: " .. (meta.is_finished and "Finished" or "Unread / In Progress"))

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
                text = _("Add / Remove Collection"),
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

function BookCardsScreen:showCollectionPicker(filepath, title_str)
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

    local norm_path = Store.normalizePath(filepath) or filepath
    local picker
    local btns = {}
    for idx, cname in ipairs(coll_names) do
        local name = cname
        local coll_tbl = ReadCollection.coll[name]
        local in_coll = coll_tbl and (coll_tbl[filepath] ~= nil or coll_tbl[norm_path] ~= nil)
        table.insert(btns, {
            {
                text = (in_coll and "✓ " or "+ ") .. name,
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
                        UIManager:show(InfoMessage:new{ text = "Collection error:\n" .. tostring(err_op) })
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
                                            if not ReadCollection.coll[new_name] then
                                                ReadCollection:addCollection(new_name)
                                            end
                                            ReadCollection:addItem(filepath, new_name)
                                            ReadCollection:write({ [new_name] = true })
                                        end, debug.traceback)
                                        if not ok_op then
                                            UIManager:show(InfoMessage:new{ text = "Collection error:\n" .. tostring(err_op) })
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
    local margin_h = Screen:scaleBySize(18)
    local margin_v = Screen:scaleBySize(12)
    local content_w = sw - 2 * margin_h
    local header_h = Screen:scaleBySize(44)
    local switcher_h = self.on_switch_mode and Screen:scaleBySize(44) or 0
    local footer_h = Screen:scaleBySize(48)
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
        max_width = content_w - Screen:scaleBySize(190),
    })
    local header = HorizontalGroup:new(header_items)

    local avail_h = sh - header_h - switcher_h - footer_h - 2 * margin_v - Screen:scaleBySize(10)
    local row_h = math.floor(avail_h / self.per_page)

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

    local footer_items = { align = "center" }
    table.insert(footer_items, Button:new{
        text = _("← Prev"),
        bordersize = 0,
        enabled = self.page > 1,
        callback = function() self:onPrevPage() end,
    })
    table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    table.insert(footer_items, Button:new{
        text = string.format(_("%d / %d"), self.page, total_pages),
        bordersize = 0,
        text_font_size = 15,
        enabled = total_pages > 1,
        callback = function()
            UIManager:show(SpinWidget:new{
                title_text = _("Go to page"),
                value = self.page,
                value_min = 1,
                value_max = total_pages,
                ok_text = _("Go"),
                callback = function(sw)
                    self.page = sw.value
                    self:buildUI()
                    UIManager:setDirty(self, "ui")
                end,
            })
        end,
    })
    table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    table.insert(footer_items, Button:new{
        text = _("Next →"),
        bordersize = 0,
        enabled = self.page < total_pages,
        callback = function() self:onNextPage() end,
    })
    table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    table.insert(footer_items, buildUnreadToggle(function()
        UIManager:close(self)
        if self.on_refresh then self.on_refresh() end
    end))
    if self.unsynced_count and self.unsynced_count > 0 and self.on_sync then
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(12) })
        table.insert(footer_items, Button:new{
            text = string.format(_("Sync (%d)"), self.unsynced_count),
            bordersize = Screen:scaleBySize(1),
            radius = Screen:scaleBySize(6),
            padding_h = Screen:scaleBySize(10),
            padding_v = Screen:scaleBySize(4),
            text_font_size = 15,
            callback = function()
                self.on_sync()
            end,
        })
    end
    local dbg_btn = buildDebugBadge(tier, function()
        self.tier = resolveActiveTier(Store.getBooksRoot())
        self:buildUI()
        UIManager:setDirty(self, "ui")
    end)
    if dbg_btn then
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(12) })
        table.insert(footer_items, dbg_btn)
    end
    table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    table.insert(footer_items, Button:new{
        text = _("Close"),
        bordersize = 0,
        callback = function() UIManager:close(self) end,
    })
    local footer = HorizontalGroup:new(footer_items)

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
    self.per_page = (Screen:getHeight() < Screen:getWidth()) and 4 or 6
    attachPagingControls(self)
    self:buildUI()
end

function GenreGridScreen:onCloseWidget()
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
            UIManager:show(InfoMessage:new{ text = "BookGauge error:\n" .. tostring(err) })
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
    local margin_h = Screen:scaleBySize(18)
    local margin_v = Screen:scaleBySize(12)
    local content_w = sw - 2 * margin_h
    local switcher_h = self.on_switch_mode and Screen:scaleBySize(44) or 0
    local header_h = self.on_back and Screen:scaleBySize(44) or 0
    local footer_h = Screen:scaleBySize(48)
    local total_pages = math.max(1, math.ceil(#self.entries / self.per_page))
    if self.page > total_pages then self.page = total_pages end
    if self.page < 1 then self.page = 1 end

    local rows_count = math.ceil(self.per_page / 2)
    local col_gap = Screen:scaleBySize(14)
    local row_gap = Screen:scaleBySize(8)
    local tile_w = math.floor((content_w - col_gap) / 2)
    local avail_h = sh - switcher_h - header_h - footer_h - 2 * margin_v - Screen:scaleBySize(12)
    local tile_h = math.floor((avail_h - (rows_count - 1) * row_gap) / rows_count)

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
    else
        local idx = start_idx
        while idx <= end_idx do
            local left_tile = self:buildGenreTile(self.entries[idx], tile_w, tile_h)
            local row_items = { align = "top", left_tile }
            if idx + 1 <= end_idx then
                table.insert(row_items, HorizontalSpan:new{ width = col_gap })
                table.insert(row_items, self:buildGenreTile(self.entries[idx + 1], tile_w, tile_h))
            end
            table.insert(grid_rows, HorizontalGroup:new(row_items))
            if idx + 2 <= end_idx then
                table.insert(grid_rows, VerticalSpan:new{ width = row_gap })
            end
            idx = idx + 2
        end
    end
    local grid = VerticalGroup:new(grid_rows)

    local footer_items = { align = "center" }
    if total_pages > 1 then
        table.insert(footer_items, Button:new{
            text = _("← Prev"),
            bordersize = 0,
            enabled = self.page > 1,
            callback = function() self:onPrevPage() end,
        })
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
        table.insert(footer_items, Button:new{
            text = string.format(_("%d / %d"), self.page, total_pages),
            bordersize = 0,
            text_font_size = 15,
            callback = function()
                UIManager:show(SpinWidget:new{
                    title_text = _("Go to page"),
                    value = self.page,
                    value_min = 1,
                    value_max = total_pages,
                    ok_text = _("Go"),
                    callback = function(sw)
                        self.page = sw.value
                        self:buildUI()
                        UIManager:setDirty(self, "ui")
                    end,
                })
            end,
        })
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
        table.insert(footer_items, Button:new{
            text = _("Next →"),
            bordersize = 0,
            enabled = self.page < total_pages,
            callback = function() self:onNextPage() end,
        })
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    end
    table.insert(footer_items, buildUnreadToggle(function()
        UIManager:close(self)
        if self.on_refresh then self.on_refresh() end
    end))
    if self.unsynced_count and self.unsynced_count > 0 and self.on_sync then
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(12) })
        table.insert(footer_items, Button:new{
            text = string.format(_("Sync (%d)"), self.unsynced_count),
            bordersize = Screen:scaleBySize(1),
            radius = Screen:scaleBySize(6),
            padding_h = Screen:scaleBySize(10),
            padding_v = Screen:scaleBySize(4),
            text_font_size = 15,
            callback = function()
                self.on_sync()
            end,
        })
    end
    local dbg_btn = buildDebugBadge(tier, function()
        UIManager:close(self)
        if self.on_tier_changed then self.on_tier_changed() end
    end)
    if dbg_btn then
        table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(12) })
        table.insert(footer_items, dbg_btn)
    end
    table.insert(footer_items, HorizontalSpan:new{ width = Screen:scaleBySize(14) })
    table.insert(footer_items, Button:new{
        text = _("Close"),
        bordersize = 0,
        callback = function() UIManager:close(self) end,
    })
    local footer = HorizontalGroup:new(footer_items)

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
-- Plugin Entry Point + In-UI Token Settings + Live Wi-Fi Sync
-- =========================================================================
local BookGauge = WidgetContainer:extend{
    name = "bookgauge",
}

function BookGauge:init()
    self.ui.menu:registerToMainMenu(self)
    _G._bookgauge_open = function()
        self:showMode("genres")
    end

    pcall(function()
        Dispatcher:registerAction("bookgauge_open", {
            category = "none",
            event = "OpenBookGauge",
            title = _("Book Mood Browser"),
            general = true,
        })
    end)

    pcall(function()
        local QA = require("sui_quickactions")
        if QA and QA.register then
            QA.register({
                id = "bookgauge_open",
                label = _("Moods"),
                is_in_place = true,
                execute = function()
                    self:showMode("genres")
                end,
            })
        end
    end)
end

function BookGauge:onOpenBookGauge()
    self:showMode("genres")
    return true
end

function BookGauge:promptHardcoverToken()
    local cur = Store.getSettings():readSetting("hardcover_token") or ""
    local dlg
    dlg = InputDialog:new{
        title = _("Hardcover API Token (Tier 2)"),
        input = cur,
        input_hint = _("Paste token from hardcover.app/account/api"),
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
        title = _("AI Provider Settings (Tier 3)"),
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

function BookGauge:getPendingSyncBooks(root)
    local target_rank = TIER_RANK[getTargetSyncTier()] or 1
    local books = Meta.getLibraryBooks(root, true)
    local pending = {}
    local skipped = 0
    for idx, b in ipairs(books) do
        local existing = Store.getCachedEnrichment(b.path)
        local cached_rank = existing and TIER_RANK[existing.tier] or 0
        if cached_rank >= target_rank then
            skipped = skipped + 1
        else
            local m = Meta.parseBookMeta(b.path, false)
            if m and m.effort and m.mood then
                skipped = skipped + 1
            else
                table.insert(pending, b)
            end
        end
    end
    return pending, skipped
end

function BookGauge:startPassiveSync(pending)
    if self._sync_running or not pending or #pending == 0 then return end
    self._sync_running = true
    local idx = 1
    local failed_run = 0
    local MAX_FAILED_RUN = 3
    local MAX_PASSIVE_BATCH = 3

    local function step()
        if idx > #pending or idx > MAX_PASSIVE_BATCH or failed_run >= MAX_FAILED_RUN then
            self._sync_running = false
            Meta.invalidateCache()
            return
        end
        local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
        if ok_nm and NetworkMgr and type(NetworkMgr.isOnline) == "function" then
            local ok_o, is_on = pcall(NetworkMgr.isOnline, NetworkMgr)
            if not (ok_o and is_on) then
                self._sync_running = false
                return
            end
        end
        local b = pending[idx]
        idx = idx + 1
        local ok_step, res = pcall(function()
            local m = Meta.parseBookMeta(b.path, false)
            local title = m.title or b.name:gsub("%.[^%.]+$", "")
            return Enrich.enrichBook(b.path, title, m.authors)
        end)
        if ok_step and res then
            failed_run = 0
        else
            failed_run = failed_run + 1
        end
        UIManager:scheduleIn(0.6, step)
    end
    UIManager:scheduleIn(0.6, step)
end

function BookGauge:checkUnsyncedOnOpen(root, pending)
    if not pending or #pending == 0 or self._sync_running then return end
    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    local is_online = false
    if ok_nm and NetworkMgr and type(NetworkMgr.isOnline) == "function" then
        local ok_o, res_o = pcall(NetworkMgr.isOnline, NetworkMgr)
        is_online = ok_o and res_o == true
    end

    if is_online then
        if Store.isAutoSyncOnline() then
            self:startPassiveSync(pending)
        end
    elseif not self._sync_prompted_this_session then
        self._sync_prompted_this_session = true
        UIManager:scheduleIn(0.2, function()
            UIManager:show(ConfirmBox:new{
                text = string.format(
                    _("%d book(s) don't have synced Mood/Pace metadata yet.\n\nEnable Wi-Fi and sync now?"),
                    #pending
                ),
                cancel_text = _("Not Now"),
                ok_text = _("Enable Wi-Fi & Sync"),
                ok_callback = function()
                    self:syncMetadataOverWifi()
                end,
            })
        end)
    end
end

function BookGauge:syncMetadataOverWifi()
    if self._sync_running then
        UIManager:show(InfoMessage:new{ text = _("Metadata sync is already running."), timeout = 3 })
        return
    end

    local function startSync()
        if self._sync_running then return end
        self._sync_running = true
        local root = Store.getBooksRoot()
        local pending, skipped = self:getPendingSyncBooks(root)

        if #pending == 0 then
            self._sync_running = false
            UIManager:show(InfoMessage:new{
                text = string.format(_("All %d books are already synced."), skipped),
                timeout = 3,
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
        local PACE_DELAY = 0.35

        local function breathe(sec)
            local co = coroutine.running()
            if co then
                UIManager:scheduleIn(sec or 0, function()
                    if coroutine.status(co) == "suspended" then
                        coroutine.resume(co)
                    end
                end)
                coroutine.yield()
            end
        end

        Trapper:wrap(function()
            local updated, failed, failed_run = 0, 0, 0
            local cancelled, stopped_early = false, false
            local last_err = nil
            local total = #pending

            pcall(UIManager.preventStandby, UIManager)
            local ok_run, err_run = xpcall(function()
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

                    local res, err = Enrich.enrichBook(b.path, title, m.authors)
                    if res then
                        updated = updated + 1
                        failed_run = 0
                    else
                        failed = failed + 1
                        failed_run = failed_run + 1
                        last_err = err
                        if failed_run >= MAX_FAILED_RUN then
                            stopped_early = true
                            break
                        end
                    end

                    if i < total then
                        breathe(PACE_DELAY)
                    end
                end
            end, debug.traceback)

            pcall(Trapper.reset, Trapper)
            pcall(UIManager.allowStandby, UIManager)
            self._sync_running = false
            Meta.invalidateCache()

            if not ok_run then
                require("logger").err("BookGauge sync error:", err_run)
                UIManager:show(InfoMessage:new{ text = "Sync error:\n" .. tostring(err_run) })
                return
            end

            local status_line = _("Metadata sync complete.")
            if cancelled then
                status_line = _("Metadata sync paused (progress saved — run again to resume).")
            elseif stopped_early then
                status_line = string.format(_("Sync stopped early after %d consecutive errors."), MAX_FAILED_RUN)
            end

            local msg = string.format(
                "%s\n\nUpdated: %d\nAlready cached: %d\nFailed: %d%s",
                status_line, updated, skipped, failed,
                last_err and ("\n\nLast error: " .. tostring(last_err)) or ""
            )
            UIManager:show(InfoMessage:new{ text = msg })
        end)
    end

    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    if ok_nm and NetworkMgr and type(NetworkMgr.runWhenOnline) == "function" then
        NetworkMgr:runWhenOnline(startSync)
    else
        startSync()
    end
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
                            if not ReadCollection.coll[name] then
                                ReadCollection:addCollection(name)
                                ReadCollection:write()
                                UIManager:show(InfoMessage:new{ text = string.format(_("Created collection '%s'."), name) })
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

function BookGauge:promptManageCollections()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection then
        UIManager:show(InfoMessage:new{ text = _("KOReader Collections module unavailable.") })
        return
    end
    local names = {}
    for name in pairs(ReadCollection.coll or {}) do table.insert(names, name) end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)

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
    for idx, cname in ipairs(names) do
        local name = cname
        local count = 0
        for k in pairs(ReadCollection.coll[name] or {}) do count = count + 1 end
        if name:lower() ~= "favorites" then
            table.insert(btns, {
                {
                    text = string.format(_("Delete '%s' (%d)"), name, count),
                    callback = function()
                        UIManager:close(dlg)
                        UIManager:show(ConfirmBox:new{
                            text = string.format(_("Delete collection '%s' (%d books)?\nThis also removes it from SimpleUI & Bookshelf."), name, count),
                            ok_text = _("Delete"),
                            ok_callback = function()
                                ReadCollection:removeCollection(name)
                                ReadCollection:write()
                                UIManager:show(InfoMessage:new{ text = string.format(_("Deleted collection '%s'."), name) })
                            end,
                        })
                    end,
                },
            })
        end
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
            text = _("Sync Metadata over Wi-Fi"),
            callback = function() self:syncMetadataOverWifi() end,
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
                    text = _("Folders (Genre / Sub-Genre folders)"),
                    checked_func = function() return Store.getGenreSource() == "folders" end,
                    callback = function() Store.setGenreSource("folders") end,
                },
                {
                    text = _("Book Tags (EPUB / Calibre subjects)"),
                    checked_func = function() return Store.getGenreSource() == "tags" end,
                    callback = function() Store.setGenreSource("tags") end,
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
            text = _("Configure Tokens (Tier 2 & 3)"),
            sub_item_table = {
                {
                    text = _("Set Hardcover Token (Tier 2)"),
                    callback = function() self:promptHardcoverToken() end,
                },
                {
                    text = _("Set AI Provider & Key (Tier 3)"),
                    callback = function() self:promptAIConfig() end,
                },
                {
                    text = _("Detected Credentials Status"),
                    callback = function()
                        local unused, hc_src = Store.discoverHardcoverToken()
                        local ai = Store.discoverAIKey()
                        local eff = resolveActiveTier(Store.getBooksRoot())
                        local msg = string.format(
                            "Library Root: %s\nActive Tier: %s\nGenre Source: %s\n\nHardcover Token: %s\nAI API Key: %s",
                            Store.getBooksRoot(),
                            TIER_LABELS[eff] or eff,
                            Store.getGenreSource(),
                            hc_src and ("Found (" .. hc_src .. ")") or "Not configured",
                            ai and ("Found (" .. ai.provider .. " via " .. ai.source .. ")") or "Not configured"
                        )
                        UIManager:show(InfoMessage:new{ text = msg })
                    end,
                },
            },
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
                local function makeTabToggle(tab_id, label)
                    return {
                        text = label,
                        checked_func = function()
                            return isTabEnabled(tab_id, resolveActiveTier(Store.getBooksRoot()))
                        end,
                        callback = function()
                            local cur = isTabEnabled(tab_id, resolveActiveTier(Store.getBooksRoot()))
                            Store.setTabVisible(tab_id, not cur)
                        end,
                    }
                end
                return {
                    makeTabToggle("series",  _("Series (Ordered #1, #2, #3)")),
                    makeTabToggle("effort",  _("Effort to Read (Tier 3)")),
                    makeTabToggle("pace",    _("Pace (Tier 2 & 3)")),
                    makeTabToggle("moods",   _("Moods (Tier 2)")),
                    makeTabToggle("length",  _("Length (Reading Time)")),
                    makeTabToggle("authors", _("Authors")),
                    makeTabToggle("reading", _("Currently Reading & Recent")),
                    {
                        text = _("Reset Tabs to Tier Defaults"),
                        callback = function()
                            Store.resetVisibleTabs()
                            UIManager:show(InfoMessage:new{ text = _("Tabs reset to tier defaults.") })
                        end,
                    },
                }
            end)(),
        },
    }
    if Store.isDebugMode() then
        table.insert(sub_items, {
            text = _("Debug Mode (Show Tier Switcher)"),
            checked_func = function() return Store.isDebugMode() end,
            callback = function() Store.setDebugMode(not Store.isDebugMode()) end,
        })
        table.insert(sub_items, {
            text = _("Preview Tier"),
            sub_item_table = {
                makeTierItem(_("Auto (Use Highest Available)"), "auto"),
                makeTierItem(_("Tier 1 — Zero-Setup (EPUB + Open Library)"), "tier1"),
                makeTierItem(_("Tier 2 — Hardcover Community"), "tier2"),
                makeTierItem(_("Tier 3 — Full AI Experience"), "tier3"),
            },
        })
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
                UIManager:show(BookCardsScreen:new{
                    genre_label = grp.label,
                    books = grp.books,
                    tier = tier,
                    on_back = function() self:showMode(mode_id) end,
                    on_refresh = function() self:showMode(mode_id) end,
                })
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

function BookGauge:showMode(mode_id)
    local ok, err = xpcall(function()
        local root = Store.getBooksRoot()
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
                on_sync = function() self:syncMetadataOverWifi() end,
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
            self:showGroupedMode("authors", _("By Author"), Meta.groupByAuthor(Meta.getLibraryBooks(root)), tier, switch_cb, tier_cb)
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
        require("logger").err("BookGauge error:", err)
        local f = io.open(DataStorage:getDataDir() .. "/bookgauge_err.txt", "w")
        if f then f:write(tostring(err)); f:close() end
        UIManager:show(InfoMessage:new{ text = "BookGauge error:\n" .. tostring(err) })
    end
end

function BookGauge:showSubGenres(genre_obj, tier, switch_cb)
    local entries = {}
    for idx, sg in ipairs(genre_obj.subgenres) do
        local sub_obj = sg
        table.insert(entries, {
            label = sub_obj.label,
            subtitle = string.format("%d %s", #sub_obj.books, #sub_obj.books == 1 and "book" or "books"),
            books = sub_obj.books,
            on_select = function()
                UIManager:show(BookCardsScreen:new{
                    genre_label = sub_obj.full_label,
                    books = sub_obj.books,
                    tier = tier,
                    on_back = function() self:showSubGenres(genre_obj, tier, switch_cb) end,
                    on_refresh = function() self:showMode("genres") end,
                })
            end,
        })
    end
    UIManager:show(GenreGridScreen:new{
        title = genre_obj.label,
        entries = entries,
        tier = tier,
        active_mode = "genres",
        on_switch_mode = switch_cb,
        on_back = function() self:showMode("genres") end,
        on_tier_changed = function() self:showSubGenres(genre_obj, resolveActiveTier(Store.getBooksRoot()), switch_cb) end,
        on_refresh = function() self:showMode("genres") end,
    })
end

return BookGauge
