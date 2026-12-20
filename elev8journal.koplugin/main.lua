--[[--
Elev8 Journal - a KOReader plugin for jailbroken Kindles, by Elev8 Systems.

Look & feel: dark, monochrome, rounded cards, lowercase headings, wide-tracked
Elev8 wordmark (logo_dark.png / logo_light.png sit next to this file).
A light theme is available from the menu (Elev8 Journal > Theme).

Flow:
  1. Home screen: logo + 5 large mood cards (1 low ... 5 energized).
     Touch, number keys (1-5), or page-turn keys + confirm all work.
  2. After a mood is chosen, 3 mood-specific reflection questions appear one
     by one in KOReader's InputDialog (on-screen keyboard).
  3. The entry is saved to:
       /mnt/us/documents/journal/YYYY-MM-DD.md    (readable daily file)
       /mnt/us/documents/journal/journal_log.json (master log)
  4. History: paged list of past entries (newest first); tap one to read it.

E-Ink: no animations, high contrast, full (flashing) refresh whenever a
screen opens or closes so there is no ghosting.

To customise: edit JOURNAL_DIR, QUESTIONS_PER_ENTRY, MOODS and PROMPTS below.
--]]--

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local DataStorage     = require("datastorage")
local Device          = require("device")
local Dispatcher      = require("dispatcher")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local ImageWidget     = require("ui/widget/imagewidget")
local InfoMessage     = require("ui/widget/infomessage")
local InputContainer  = require("ui/widget/container/inputcontainer")
local InputDialog     = require("ui/widget/inputdialog")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local LuaSettings     = require("luasettings")
local TextBoxWidget   = require("ui/widget/textboxwidget")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs             = require("libs/libkoreader-lfs")
local JSON            = require("json")
local ffiUtil         = require("ffi/util")
local _               = require("gettext")
local T               = ffiUtil.template
local Screen          = Device.screen

-- Folder this plugin lives in (used to find the logo images).
local PLUGIN_DIR = ((debug.getinfo(1, "S").source or ""):gsub("^@", "")):match("^(.*)/[^/]*$") or "."

-- ---------------------------------------------------------------------------
-- CONFIG
-- ---------------------------------------------------------------------------
local JOURNAL_DIR = "/mnt/us/documents/journal"   -- Kindle user storage
local LOG_NAME = "journal_log.json"
local QUESTIONS_PER_ENTRY = 3
local LOGO_RATIO = 261 / 664                      -- logo PNG height / width

local MOODS = {
    { score = 1, label = "Low / Drained" },
    { score = 2, label = "Meh" },
    { score = 3, label = "Steady" },
    { score = 4, label = "Good" },
    { score = 5, label = "Energized" },
}

-- 7 questions per mood. Three are picked per entry and rotate day to day.
local PROMPTS = {
    [1] = {
        "What's weighing on you most right now?",
        "What drained your energy today?",
        "What is one small thing that would make tomorrow a bit easier?",
        "Who or what could support you right now?",
        "What do you need that you're not getting?",
        "What is one gentle thing you can do for yourself tonight?",
        "What would you tell a friend who felt this way?",
    },
    [2] = {
        "What's one thing on your mind right now?",
        "What felt flat or routine today?",
        "What would make today feel a little better?",
        "What did you do on autopilot today?",
        "Is there something you're putting off?",
        "What's one small thing to look forward to this week?",
        "What are you curious about lately?",
    },
    [3] = {
        "What went smoothly today?",
        "What routine is working well for you right now?",
        "What's one thing on your mind right now?",
        "What are you grateful for today?",
        "What did you learn today?",
        "What's one thing you want to keep doing?",
        "What's a small improvement you could make tomorrow?",
    },
    [4] = {
        "What went well today?",
        "What gave you energy today?",
        "Who made your day better, and how?",
        "What are you proud of today?",
        "What do you want to remember about today?",
        "What contributed most to this good mood?",
        "What's one thing you'd like more of?",
    },
    [5] = {
        "What gave you energy today?",
        "What are you most excited about right now?",
        "How can you channel this energy into something meaningful?",
        "What did you accomplish that you're proud of?",
        "Who could you share this energy with?",
        "What conditions helped you feel this way?",
        "What's one bold thing you want to try next?",
    },
}

-- ---------------------------------------------------------------------------
-- THEME (dark by default, light optional; stored in KOReader's settings dir)
-- ---------------------------------------------------------------------------

local SETTINGS_FILE = DataStorage:getSettingsDir() .. "/elev8journal.lua"

local function getThemeName()
    local s = LuaSettings:open(SETTINGS_FILE)
    return (s:readSetting("theme") == "light") and "light" or "dark"
end

local function setThemeName(name)
    local s = LuaSettings:open(SETTINGS_FILE)
    s:saveSetting("theme", name)
    s:flush()
end

local function getPalette()
    local light_gray = Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_WHITE
    local dark_gray = Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK
    if getThemeName() == "dark" then
        return {
            bg = Blitbuffer.COLOR_BLACK, fg = Blitbuffer.COLOR_WHITE,
            muted = light_gray, logo = "logo_dark.png",
        }
    end
    return {
        bg = Blitbuffer.COLOR_WHITE, fg = Blitbuffer.COLOR_BLACK,
        muted = dark_gray, logo = "logo_light.png",
    }
end

-- ---------------------------------------------------------------------------
-- HELPERS (files, JSON, formatting)
-- ---------------------------------------------------------------------------

local function trim(s)
    return ((s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Shortens long text for on-screen cards (the full text stays in the files).
-- Never cuts in the middle of a UTF-8 character.
local function clip(s, n)
    if #s <= n then return s end
    local cut = n
    while cut > 0 do
        local b = s:byte(cut + 1)
        if b and b >= 0x80 and b < 0xC0 then cut = cut - 1 else break end
    end
    return s:sub(1, cut) .. "..."
end

-- Returns the journal directory, creating it if needed.
-- Falls back to KOReader's data dir when /mnt/us doesn't exist (e.g. emulator).
local function getJournalDir()
    local dir = JOURNAL_DIR
    if lfs.attributes("/mnt/us", "mode") ~= "directory" then
        dir = DataStorage:getDataDir() .. "/journal"
    end
    if lfs.attributes(dir, "mode") ~= "directory" then
        lfs.mkdir(dir)
    end
    if lfs.attributes(dir, "mode") ~= "directory" then
        return nil, "Could not create folder: " .. dir
    end
    return dir
end

-- Pretty-printed JSON when rapidjson is available, plain JSON otherwise.
local function encodeJSON(data)
    local ok, rapidjson = pcall(require, "rapidjson")
    if ok and rapidjson then
        local ok2, s = pcall(rapidjson.encode, data, { pretty = true, sort_keys = true })
        if ok2 and s then return s end
    end
    return JSON.encode(data)
end

-- Write to a temp file, then rename, so a crash can't corrupt the log.
local function writeFileAtomic(path, content)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "w")
    if not f then return nil, err end
    f:write(content)
    f:flush()
    f:close()
    local ok, rerr = os.rename(tmp, path)
    if not ok then return nil, rerr end
    return true
end

-- Renders one entry as Markdown for the daily .md file.
local function renderEntryMarkdown(entry)
    local lines = {}
    lines[#lines + 1] = string.format("## %s - Mood %d/5 (%s)",
        entry.time or "", entry.mood or 0, entry.mood_label or "")
    lines[#lines + 1] = ""
    for _i, r in ipairs(entry.responses or {}) do
        local answer = trim(r.answer)
        if answer == "" then answer = "_(skipped)_" end
        lines[#lines + 1] = "**" .. r.prompt .. "**"
        lines[#lines + 1] = answer
        lines[#lines + 1] = ""
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------------------
-- SMALL UI BUILDING BLOCKS
-- ---------------------------------------------------------------------------

local function label(text, size, bold, color)
    return TextWidget:new{
        text = text,
        face = Font:getFace("cfont", size),
        bold = bold or false,
        fgcolor = color,
    }
end

-- The Elev8 Journal wordmark (PNG next to this file; plain text fallback).
local function buildLogo(pal, max_w, max_h)
    local path = PLUGIN_DIR .. "/" .. pal.logo
    if lfs.attributes(path, "mode") == "file" then
        local w = max_w
        local h = math.floor(w * LOGO_RATIO)
        if h > max_h then
            h = max_h
            w = math.floor(h / LOGO_RATIO)
        end
        local ok, img = pcall(function()
            return ImageWidget:new{ file = path, width = w, height = h, scale_factor = 0 }
        end)
        if ok and img then return img end
    end
    return label("ELEV8  JOURNAL", 30, true, pal.fg)
end

-- A rounded, bordered, tappable card. `content` is any widget.
local TapBox = InputContainer:extend{
    width = 0,
    height = 0,
    bordersize = 2,
    radius = 0,
    bg = nil,
    border_color = nil,
    content = nil,
    left_aligned = false,
    callback = nil,       -- no callback = a plain (non-tappable) card
}

function TapBox:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    local inner = Geom:new{
        w = self.width - 2 * self.bordersize,
        h = self.height - 2 * self.bordersize,
    }
    local holder
    if self.left_aligned then
        holder = LeftContainer:new{ dimen = inner, self.content }
    else
        holder = CenterContainer:new{ dimen = inner, self.content }
    end
    self[1] = FrameContainer:new{
        bordersize = self.bordersize,
        padding = 0,
        margin = 0,
        radius = self.radius,
        background = self.bg,
        color = self.border_color,
        holder,
    }
    if self.callback then
        self.ges_events = {
            TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        }
    end
end

function TapBox:onTapSelect()
    if self.callback then self.callback() end
    return true
end

-- Base class for the full-screen themed pages.
local ThemedScreen = InputContainer:extend{}

function ThemedScreen:initBase()
    self.pal = getPalette()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.covers_fullscreen = true
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
end

-- Solid page colour first, so nothing from the screen below shows through.
function ThemedScreen:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, self.pal.bg)
    InputContainer.paintTo(self, bb, x, y)
end

-- Full (flashing) refresh on open/close = no ghosting.
function ThemedScreen:onShow()
    UIManager:setDirty(self, "full")
end

function ThemedScreen:onCloseWidget()
    UIManager:setDirty(nil, "full")
end

function ThemedScreen:refresh()
    self[1] = self:buildContent()
    UIManager:setDirty(self, "ui")
end

function ThemedScreen:onCloseScreen()
    UIManager:close(self)
    return true
end

-- Standard geometry shared by the screens.
local function metrics(sw, sh)
    return {
        cw = math.floor(sw * 0.86),                 -- content width
        row_h = math.floor(sh * 0.074),             -- card height
        gap = math.floor(sh * 0.012),               -- space between cards
        border = Screen:scaleBySize(2),
        radius = Screen:scaleBySize(16),
        pad = Screen:scaleBySize(22),
    }
end

-- ---------------------------------------------------------------------------
-- HOME SCREEN: logo + 5 large mood cards
-- ---------------------------------------------------------------------------

local HomeScreen = ThemedScreen:extend{
    plugin = nil,
    selected = nil,    -- highlighted mood (devices with physical keys)
}

function HomeScreen:init()
    self:initBase()
    if Device:hasKeys() then
        self.selected = self.selected or 3
        -- One key per entry (the most compatible key_events format).
        self.key_events = {
            CloseA  = { { "Back" },    event = "CloseScreen" },
            NextA   = { { "RPgFwd" },  event = "NextMood" },
            NextB   = { { "LPgFwd" },  event = "NextMood" },
            NextC   = { { "Down" },    event = "NextMood" },
            PrevA   = { { "RPgBack" }, event = "PrevMood" },
            PrevB   = { { "LPgBack" }, event = "PrevMood" },
            PrevC   = { { "Up" },      event = "PrevMood" },
            Confirm = { { "Press" },   event = "ConfirmMood" },
            Pick1   = { { "1" }, event = "PickMood", args = 1 },
            Pick2   = { { "2" }, event = "PickMood", args = 2 },
            Pick3   = { { "3" }, event = "PickMood", args = 3 },
            Pick4   = { { "4" }, event = "PickMood", args = 4 },
            Pick5   = { { "5" }, event = "PickMood", args = 5 },
        }
    end
    self[1] = self:buildContent()
end

function HomeScreen:buildContent()
    local pal, sw, sh = self.pal, self.sw, self.sh
    local m = metrics(sw, sh)
    local vg = VerticalGroup:new{ align = "center" }

    vg[#vg + 1] = buildLogo(pal, math.floor(sw * 0.62), math.floor(sh * 0.17))
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.018) }
    vg[#vg + 1] = label(_("how are you feeling?"), 26, true, pal.fg)
    vg[#vg + 1] = VerticalSpan:new{ width = Screen:scaleBySize(4) }
    vg[#vg + 1] = label(os.date("%A, %d %B %Y"):lower(), 17, false, pal.muted)
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.025) }

    -- 5 mood cards. The highlighted one is inverted (fg <-> bg).
    for i, mood in ipairs(MOODS) do
        local sel = (i == self.selected)
        local fg = sel and pal.bg or pal.fg
        local bg = sel and pal.fg or pal.bg
        local content = HorizontalGroup:new{
            HorizontalSpan:new{ width = m.pad },
            label(tostring(mood.score), 30, true, fg),
            HorizontalSpan:new{ width = m.pad },
            label(mood.label:lower(), 24, false, fg),
        }
        vg[#vg + 1] = TapBox:new{
            width = m.cw, height = m.row_h,
            bordersize = m.border, radius = m.radius,
            bg = bg, border_color = pal.fg,
            left_aligned = true,
            content = content,
            callback = function() self:pickMood(i) end,
        }
        vg[#vg + 1] = VerticalSpan:new{ width = m.gap }
    end

    vg[#vg + 1] = VerticalSpan:new{ width = m.gap }

    -- Bottom row: history | close
    local half = math.floor((m.cw - m.gap) / 2)
    local small_h = math.floor(m.row_h * 0.8)
    vg[#vg + 1] = HorizontalGroup:new{
        TapBox:new{
            width = half, height = small_h,
            bordersize = m.border, radius = m.radius,
            bg = pal.bg, border_color = pal.fg,
            content = label(_("history"), 20, false, pal.fg),
            callback = function()
                UIManager:close(self)
                self.plugin:showHistory()
            end,
        },
        HorizontalSpan:new{ width = m.gap },
        TapBox:new{
            width = half, height = small_h,
            bordersize = m.border, radius = m.radius,
            bg = pal.bg, border_color = pal.fg,
            content = label(_("close"), 20, false, pal.fg),
            callback = function() UIManager:close(self) end,
        },
    }
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.014) }
    vg[#vg + 1] = label(_("by elev8 systems"), 14, false, pal.muted)

    return CenterContainer:new{
        dimen = Geom:new{ w = sw, h = sh },
        vg,
    }
end

function HomeScreen:pickMood(score)
    UIManager:close(self)
    self.plugin:startReflection(score)
end

function HomeScreen:moveSelection(delta)
    self.selected = ((self.selected or 3) - 1 + delta) % #MOODS + 1
    self:refresh()
end

-- Event handlers (names come from the "event" fields in key_events).
function HomeScreen:onNextMood() self:moveSelection(1); return true end
function HomeScreen:onPrevMood() self:moveSelection(-1); return true end
function HomeScreen:onConfirmMood()
    if self.selected then self:pickMood(self.selected) end
    return true
end
function HomeScreen:onPickMood(score) self:pickMood(score); return true end

-- ---------------------------------------------------------------------------
-- ENTRY SCREEN: read one past entry
-- ---------------------------------------------------------------------------

local EntryScreen = ThemedScreen:extend{ entry = nil }

function EntryScreen:init()
    self:initBase()
    if Device:hasKeys() then
        self.key_events = { CloseA = { { "Back" }, event = "CloseScreen" } }
    end
    self[1] = self:buildContent()
end

function EntryScreen:buildContent()
    local pal, sw, sh, e = self.pal, self.sw, self.sh, self.entry
    local m = metrics(sw, sh)
    local card_pad = Screen:scaleBySize(14)
    local text_w = m.cw - 2 * (m.border + card_pad)
    local vg = VerticalGroup:new{ align = "center" }

    vg[#vg + 1] = TapBox:new{
        width = m.cw, height = math.floor(m.row_h * 0.7),
        bordersize = m.border, radius = m.radius,
        bg = pal.bg, border_color = pal.fg,
        content = label(_("back"), 20, false, pal.fg),
        callback = function() UIManager:close(self) end,
    }
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.025) }
    vg[#vg + 1] = label(e.date or "", 28, true, pal.fg)
    vg[#vg + 1] = VerticalSpan:new{ width = Screen:scaleBySize(4) }
    vg[#vg + 1] = label(string.format("%s  |  mood %d/5  %s",
        e.time or "", e.mood or 0, (e.mood_label or ""):lower()), 18, false, pal.muted)
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.025) }

    -- One rounded card per question / answer.
    for _i, r in ipairs(e.responses or {}) do
        local answer = trim(r.answer)
        if answer == "" then answer = "(skipped)" end
        vg[#vg + 1] = FrameContainer:new{
            bordersize = m.border,
            radius = m.radius,
            padding = card_pad,
            margin = 0,
            color = pal.fg,
            background = pal.bg,
            VerticalGroup:new{
                align = "left",
                TextBoxWidget:new{
                    text = r.prompt, face = Font:getFace("cfont", 16),
                    width = text_w, fgcolor = pal.muted,
                },
                VerticalSpan:new{ width = Screen:scaleBySize(8) },
                TextBoxWidget:new{
                    text = clip(answer, 320), face = Font:getFace("cfont", 21),
                    width = text_w, fgcolor = pal.fg,
                },
            },
        }
        vg[#vg + 1] = VerticalSpan:new{ width = m.gap }
    end

    return CenterContainer:new{
        dimen = Geom:new{ w = sw, h = sh },
        vg,
    }
end

-- ---------------------------------------------------------------------------
-- HISTORY SCREEN: paged list of past entries
-- ---------------------------------------------------------------------------

local HistoryScreen = ThemedScreen:extend{
    entries = nil,   -- chronological list from the JSON log
    page = 1,
}

function HistoryScreen:init()
    self:initBase()
    -- Newest first
    self.rows = {}
    for i = #self.entries, 1, -1 do
        self.rows[#self.rows + 1] = self.entries[i]
    end
    local m = metrics(self.sw, self.sh)
    local list_h = self.sh * 0.66
    self.row_h = math.floor(self.sh * 0.07)
    self.per_page = math.max(3, math.floor(list_h / (self.row_h + m.gap)))
    self.pages = math.max(1, math.ceil(#self.rows / self.per_page))

    if Device:hasKeys() then
        self.key_events = {
            CloseA = { { "Back" },    event = "CloseScreen" },
            NextA  = { { "RPgFwd" },  event = "NextPage" },
            NextB  = { { "LPgFwd" },  event = "NextPage" },
            PrevA  = { { "RPgBack" }, event = "PrevPage" },
            PrevB  = { { "LPgBack" }, event = "PrevPage" },
        }
    end
    self[1] = self:buildContent()
end

-- Average mood of the latest 7 entries, as text.
function HistoryScreen:averageText()
    local n, sum = 0, 0
    for i = 1, math.min(7, #self.rows) do
        sum = sum + (self.rows[i].mood or 0)
        n = n + 1
    end
    if n == 0 then return "" end
    return string.format("  |  last %d avg %.1f", n, sum / n)
end

function HistoryScreen:buildContent()
    local pal, sw, sh = self.pal, self.sw, self.sh
    local m = metrics(sw, sh)
    local vg = VerticalGroup:new{ align = "center" }

    vg[#vg + 1] = label(_("journal"), 30, true, pal.fg)
    vg[#vg + 1] = VerticalSpan:new{ width = Screen:scaleBySize(4) }
    vg[#vg + 1] = label(string.format("%d entries%s", #self.rows, self:averageText()),
        17, false, pal.muted)
    vg[#vg + 1] = VerticalSpan:new{ width = math.floor(sh * 0.02) }

    local first = (self.page - 1) * self.per_page + 1
    local last = math.min(#self.rows, first + self.per_page - 1)
    for i = first, last do
        local e = self.rows[i]
        local left = label(string.format("%s  %s", e.date or "?", e.time or ""), 20, false, pal.fg)
        local right = label(string.format("%d/5 %s", e.mood or 0, (e.mood_label or ""):lower()),
            20, true, pal.fg)
        local inner_w = m.cw - 2 * m.border
        local fill = inner_w - 2 * Screen:scaleBySize(18) - left:getSize().w - right:getSize().w
        local content = HorizontalGroup:new{
            HorizontalSpan:new{ width = Screen:scaleBySize(18) },
            left,
            HorizontalSpan:new{ width = math.max(fill, Screen:scaleBySize(8)) },
            right,
            HorizontalSpan:new{ width = Screen:scaleBySize(18) },
        }
        vg[#vg + 1] = TapBox:new{
            width = m.cw, height = self.row_h,
            bordersize = m.border, radius = m.radius,
            bg = pal.bg, border_color = pal.fg,
            left_aligned = true,
            content = content,
            callback = function()
                UIManager:show(EntryScreen:new{ entry = e })
            end,
        }
        vg[#vg + 1] = VerticalSpan:new{ width = m.gap }
    end

    vg[#vg + 1] = VerticalSpan:new{ width = m.gap }
    vg[#vg + 1] = label(string.format("page %d of %d", self.page, self.pages), 16, false, pal.muted)
    vg[#vg + 1] = VerticalSpan:new{ width = m.gap }

    -- Footer: prev | back | next
    local third = math.floor((m.cw - 2 * m.gap) / 3)
    local small_h = math.floor(m.row_h * 0.8)
    local function btn(text, cb)
        return TapBox:new{
            width = third, height = small_h,
            bordersize = m.border, radius = m.radius,
            bg = pal.bg, border_color = pal.fg,
            content = label(text, 20, false, pal.fg),
            callback = cb,
        }
    end
    vg[#vg + 1] = HorizontalGroup:new{
        btn(_("prev"), function() self:onPrevPage() end),
        HorizontalSpan:new{ width = m.gap },
        btn(_("back"), function() UIManager:close(self) end),
        HorizontalSpan:new{ width = m.gap },
        btn(_("next"), function() self:onNextPage() end),
    }

    return CenterContainer:new{
        dimen = Geom:new{ w = sw, h = sh },
        vg,
    }
end

function HistoryScreen:onNextPage()
    if self.page < self.pages then
        self.page = self.page + 1
        self:refresh()
    end
    return true
end

function HistoryScreen:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:refresh()
    end
    return true
end

-- ---------------------------------------------------------------------------
-- THE PLUGIN
-- ---------------------------------------------------------------------------

local Elev8Journal = WidgetContainer:extend{
    name = "elev8journal",
    is_doc_only = false,   -- available in the file manager AND inside books
}

function Elev8Journal:init()
    -- Lets the user bind "Elev8 Journal" to a gesture/tap-zone.
    Dispatcher:registerAction("elev8journal_open", {
        category = "none",
        event = "Elev8JournalOpen",
        title = _("Elev8 Journal"),
        general = true,
    })
    self.ui.menu:registerToMainMenu(self)
end

function Elev8Journal:onElev8JournalOpen()
    self:showHome()
    return true
end

function Elev8Journal:addToMainMenu(menu_items)
    menu_items.elev8_journal = {
        text = _("Elev8 Journal"),
        sorting_hint = "tools",
        sub_item_table = {
            { text = _("New entry"), callback = function() self:showHome() end },
            { text = _("History"),   callback = function() self:showHistory() end },
            {
                text_func = function() return T(_("Theme: %1"), getThemeName()) end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    setThemeName(getThemeName() == "dark" and "light" or "dark")
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
        },
    }
end

function Elev8Journal:showHome()
    UIManager:show(HomeScreen:new{ plugin = self })
end

-- ---- log reading / writing -------------------------------------------------

-- Returns the log table, or nil + error message. A missing file is an empty log.
function Elev8Journal:readLog()
    local dir, derr = getJournalDir()
    if not dir then return nil, derr end
    local path = dir .. "/" .. LOG_NAME
    local f = io.open(path, "r")
    if not f then
        return { app = "Elev8 Journal", version = 1, entries = {} }
    end
    local content = f:read("*a")
    f:close()
    if trim(content) == "" then
        return { app = "Elev8 Journal", version = 1, entries = {} }
    end
    local ok, data = pcall(JSON.decode, content)
    if not ok or type(data) ~= "table" or type(data.entries) ~= "table" then
        return nil, "corrupt"
    end
    return data
end

function Elev8Journal:appendEntry(entry)
    local dir, derr = getJournalDir()
    if not dir then return nil, derr end

    -- 1) Master JSON log
    local log, err = self:readLog()
    if not log then
        if err == "corrupt" then
            -- Never overwrite a damaged log: keep it as a backup and start fresh.
            os.rename(dir .. "/" .. LOG_NAME, dir .. "/" .. LOG_NAME .. ".corrupt-" .. os.time())
            log = { app = "Elev8 Journal", version = 1, entries = {} }
        else
            return nil, err
        end
    end
    log.entries[#log.entries + 1] = entry
    local ok, werr = writeFileAtomic(dir .. "/" .. LOG_NAME, encodeJSON(log))
    if not ok then return nil, "JSON write failed: " .. tostring(werr) end

    -- 2) Daily Markdown file (appended, so several entries per day are fine)
    local md_path = dir .. "/" .. entry.date .. ".md"
    local is_new = lfs.attributes(md_path, "mode") ~= "file"
    local f, merr = io.open(md_path, "a")
    if not f then return nil, "Markdown write failed: " .. tostring(merr) end
    if is_new then
        f:write("# Elev8 Journal - " .. entry.date .. "\n\n")
    end
    f:write(renderEntryMarkdown(entry) .. "\n")
    f:close()
    return true
end

-- ---- reflection flow -------------------------------------------------------

-- Picks QUESTIONS_PER_ENTRY prompts for this mood, rotating by day.
function Elev8Journal:pickPrompts(mood)
    local pool = PROMPTS[mood]
    local n_today = 0
    local log = self:readLog()
    if log then
        local today = os.date("%Y-%m-%d")
        for _i, e in ipairs(log.entries) do
            if e.date == today then n_today = n_today + 1 end
        end
    end
    local start = (os.date("*t").yday * QUESTIONS_PER_ENTRY + n_today) % #pool
    local picked = {}
    for k = 0, QUESTIONS_PER_ENTRY - 1 do
        picked[#picked + 1] = pool[((start + k) % #pool) + 1]
    end
    return picked
end

function Elev8Journal:startReflection(mood)
    local prompts = self:pickPrompts(mood)
    local answers = {}
    local total = #prompts

    local function ask(i)
        if i > total then
            self:saveEntry(mood, prompts, answers)
            return
        end
        local dialog
        dialog = InputDialog:new{
            title = T(_("Elev8 Journal  %1/%2"), i, total),
            description = prompts[i],
            input = "",
            input_hint = _("Type your answer (optional)"),
            allow_newline = true,
            buttons = {{
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:show(InfoMessage:new{ text = _("Entry discarded."), timeout = 2 })
                    end,
                },
                {
                    text = _("Skip"),
                    callback = function()
                        UIManager:close(dialog)
                        answers[i] = ""
                        ask(i + 1)
                    end,
                },
                {
                    text = (i == total) and _("Save") or _("Next"),
                    callback = function()
                        local text = trim(dialog:getInputText())
                        UIManager:close(dialog)
                        answers[i] = text
                        ask(i + 1)
                    end,
                },
            }},
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    ask(1)
end

function Elev8Journal:saveEntry(mood, prompts, answers)
    local now = os.time()
    local entry = {
        id = os.date("%Y%m%d%H%M%S", now),
        timestamp = now,
        iso = os.date("%Y-%m-%dT%H:%M:%S", now),
        date = os.date("%Y-%m-%d", now),
        time = os.date("%H:%M", now),
        mood = mood,
        mood_label = MOODS[mood].label,
        responses = {},
    }
    for i, p in ipairs(prompts) do
        entry.responses[i] = { prompt = p, answer = answers[i] or "" }
    end

    local ok, err = self:appendEntry(entry)
    if ok then
        UIManager:show(InfoMessage:new{
            text = T(_("Saved. Mood %1/5 - %2"), mood, MOODS[mood].label),
            timeout = 2,
        })
    else
        UIManager:show(InfoMessage:new{ text = T(_("Could not save entry:\n%1"), tostring(err)) })
    end
end

-- ---- history ---------------------------------------------------------------

function Elev8Journal:showHistory()
    local log, err = self:readLog()
    if not log then
        local msg = (err == "corrupt")
            and _("journal_log.json looks damaged and could not be read.")
            or tostring(err)
        UIManager:show(InfoMessage:new{ text = msg })
        return
    end
    if #log.entries == 0 then
        UIManager:show(InfoMessage:new{ text = _("No entries yet. Add your first one!") })
        return
    end
    UIManager:show(HistoryScreen:new{ entries = log.entries })
end

return Elev8Journal
