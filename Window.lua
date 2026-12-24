--------------------------------------------------------------------------------
-- nugsPortals
-- Copyright (c) 2026 nugs. All Rights Reserved.
-- Unauthorized copying, distribution, or modification is prohibited. See LICENSE.
--------------------------------------------------------------------------------
-- nugsPortals  -  Window.lua
-- The portal list.
--
-- This season's dungeons first, because that is the list people are actually looking
-- up during a season; then every expansion, newest first. Each row is named for the
-- DUNGEON, with the portal's own name underneath for anybody who knows it that way.
-- Clicking a row you have earned casts it.
--
-- COMBAT
--
-- Casting a spell from an addon button needs a secure action button, and secure
-- buttons cannot be changed, shown, hidden or moved during combat - nor can a frame
-- that contains them. So:
--   * the window closes on PLAYER_REGEN_DISABLED, which fires just before the
--     lockdown starts and is the last moment hiding it is allowed;
--   * it refuses to open during combat, and says why;
--   * nothing here rebuilds while InCombatLockdown() is true.
-- Since a portal cannot be cast in combat anyway, none of that costs anything real.
--
-- Shared namespace: the second vararg is the same table across every Lua file in
-- this addon, so all state and functions hang off of it.
--------------------------------------------------------------------------------

local ADDON_NAME, NPT = ...

local Window = {}
NPT.Window = Window

local Data = NPT.Data
local Kit = NPT.Kit

-- The family's own colours, for what is drawn here by hand.
local C = {
    accent = { 0.35, 0.72, 1.00, 1.00 },
    text   = { 0.82, 0.82, 0.82 },
    faint  = { 0.50, 0.50, 0.50 },
    gold   = { 1.00, 0.84, 0.42 },
    raid   = { 1.00, 0.60, 0.25, 1.00 },
}

-- One colour per section, so where you are in a long scroll is readable from the
-- edge of your eye. Raids get the warm one because they are the odd ones out: a
-- different kind of content from everything else in the list.
local SECTIONS = {
    season   = { title = "This season", color = C.gold,
                 tip = "The dungeons in the current Mythic+ season." },
    dungeons = { title = "Dungeons",    color = C.accent },
    raids    = { title = "Raids",       color = C.raid   },
}

local ADDON_ICON = "Interface\\AddOns\\nugsPortals\\icon"
local QUESTION   = "Interface\\Icons\\INV_Misc_QuestionMark"

local WIDTH, HEIGHT = 480, 660
local EDGE      = 18
local HEAD_H    = 62                -- the title row, which also drags the window
local FOOT_H    = 74
local LIST_W    = WIDTH - EDGE * 2  -- the scroll bar sits in the window's own margin
local ROW_H     = 40
local SECTION_H = 38
local GROUP_H   = 28
local SECTION_GAP = 12              -- between two sections
local INSET     = 9                 -- a row, inside its section's card
-- Notes wrap to two lines, and a wrapped FontString cannot report its height until
-- the layout pass that would ask has already run - so they get a fixed height with
-- room for two lines, rather than one measured too early and overlapping the row
-- beneath.
local NOTE_H    = 44
local BAR_W     = 118               -- how much of the list is earned

local window, scroll
local filterText = ""

--------------------------------------------------------------------------------
-- Rows
--
-- Pooled and reused, never destroyed: a secure button cannot be thrown away, and
-- building a new set on every refresh would leak them. A refresh takes as many as
-- it needs from the front of each pool and hides the rest.
--------------------------------------------------------------------------------

local rowPool, groupPool, notePool = {}, {}, {}
local sections = {}                 -- by key: a card and its heading
local liveRows = {}

local function StateText(row)
    local p = row.portal
    if not p then
        return "|cff808080No portal|r"
    elseif not p.known then
        return "|cff808080Not earned|r"
    end
    local left = Data.CooldownLeft(p.spellID)
    if not left then return "|cff808080?|r" end   -- the game is not saying
    local text = Data.FormatTime(left)
    if text then return "|cfff2b34d" .. text .. "|r" end
    return "|cff73d973Ready|r"
end

-- The expansion's name as the game spells it. A raid flyout calls itself "War Within
-- Raids"; under a Raids heading the expansion is just "The War Within", the same name
-- its dungeons sit under.
local function ExpansionName(g)
    local name = g.level and NPT.PlainString(_G["EXPANSION_NAME" .. g.level])
    return name or g.expansion or g.label
end

local function RowEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local p = self.portal
    if p then
        GameTooltip:SetSpellByID(p.spellID)
    else
        GameTooltip:AddLine(self.titleText or "?")
    end
    GameTooltip:AddLine(" ")
    if not p then
        GameTooltip:AddLine("No teleport to this dungeon was found among your Hero's Path "
            .. "portals. It may not have one, or its name did not match.", 0.6, 0.6, 0.6, true)
    elseif p.known then
        GameTooltip:AddLine("Click to teleport.", 0.45, 0.85, 0.45)
        GameTooltip:AddLine(p.group.flyoutName, 0.6, 0.6, 0.6)
    else
        GameTooltip:AddLine(p.group.kind == "raids"
            and "Not earned yet. Raid portals are unlocked in the raid itself, on its harder "
                .. "difficulties."
            or "Not earned yet. Portals are unlocked through Mythic+ while "
                .. "their dungeon is in the season.", 0.6, 0.6, 0.6, true)
        GameTooltip:AddLine(p.group.flyoutName, 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
end

local function NewRow()
    -- A secure action button: the only kind of button an addon may cast a spell from.
    -- Its OnClick belongs to the template and is never replaced here - SetScript on it
    -- would take the casting away. Enter and Leave are ours to set.
    local b = CreateFrame("Button", nil, scroll.content, "SecureActionButtonTemplate")
    b:SetHeight(ROW_H)
    -- Both halves of the click, so it casts whichever way the game's "cast on key
    -- down" option is set. The template acts on one of them and ignores the other.
    b:RegisterForClicks("AnyUp", "AnyDown")

    -- Behind the icon and the text, and solid: a see-through Round shows its seams. Only
    -- textures are shown and hidden, so this is fine in combat.
    local hover = Kit.Round(b, 7, Kit.C.control)
    hover:SetShown(false)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(28, 28)
    b.icon:SetPoint("LEFT", 8, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    b.state = Kit.Text(b, "", 11.5)
    b.state:SetPoint("RIGHT", -12, 0)
    b.state:SetJustifyH("RIGHT")

    b.title = Kit.Text(b, "", 12.5)
    b.title:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 10, 0)
    b.title:SetPoint("RIGHT", b, "RIGHT", -92, 0)
    b.title:SetWordWrap(false)

    b.sub = Kit.Text(b, "", 10.5, Kit.C.sub)
    b.sub:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 10, 0)
    b.sub:SetPoint("RIGHT", b, "RIGHT", -92, 0)
    b.sub:SetWordWrap(false)

    b:SetScript("OnEnter", function(self) hover:SetShown(true); RowEnter(self) end)
    b:SetScript("OnLeave", function() hover:SetShown(false); GameTooltip:Hide() end)
    return b
end

--------------------------------------------------------------------------------
-- Folding
--
-- Every section and every expansion folds. The state is saved per key, and a key
-- that has never been folded is open - so a group the game adds next patch arrives
-- open, where somebody will notice it, rather than folded away.
--
-- A search ignores the folds. Typing "ara" and getting nothing back because The War
-- Within happens to be folded would read as "it is not in here", which is the one
-- thing a search must never say wrongly. The arrows hide while searching, so the
-- headers do not look clickable when clicking would change nothing you can see.
--------------------------------------------------------------------------------

local function Searching() return filterText ~= "" end

local function IsOpen(key)
    if Searching() then return true end
    return not (NPT.db.collapsed and NPT.db.collapsed[key])
end

local function HeaderClick(self)
    if not self.key or Searching() then return end
    NPT.db.collapsed = NPT.db.collapsed or {}
    -- Stored as true or removed, never false, so the table only ever holds the folds.
    NPT.db.collapsed[self.key] = (not NPT.db.collapsed[self.key]) or nil
    Window:Refresh()
end

local function SetHead(h, key, title, count, color)
    local open = IsOpen(key)
    h.key = key
    h:Set({ title = title, count = count, color = color, open = open })
    h.arrow:SetShown(not Searching())
    h:Show()
    return open
end

-- A section - This season, Dungeons, Raids - is a card with its heading at the top and
-- a thin line of its colour down the side, so a row seen half-way down a long scroll
-- still says which section it is in.
local function NewSection(key)
    local def = SECTIONS[key]
    local card = CreateFrame("Frame", nil, scroll.content)
    card:SetFrameLevel(scroll.content:GetFrameLevel())   -- behind the rows
    Kit.Panel(card, 10, Kit.C.card, Kit.C.cardRim)
    local strip = card:CreateTexture(nil, "ARTWORK")
    strip:SetColorTexture(0, 0, 0, 0)
    strip:SetPoint("TOPLEFT", 1, -11)
    strip:SetPoint("BOTTOMLEFT", 1, 11)
    strip:SetWidth(3)
    Kit.Round(card, 1.5, { def.color[1], def.color[2], def.color[3], 0.75 }, "ARTWORK", 1, strip)

    local head = Kit.ListHead(scroll.content)
    head:SetHeight(SECTION_H)
    head.title:SetFont(head.title:GetFont(), 14, "")
    head.count:SetFont(head.count:GetFont(), 11.5, "")
    head.onClick = HeaderClick
    if def.tip then
        head:HookScript("OnEnter", function(self) Kit.ShowTip(self, def.title, def.tip) end)
        head:HookScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return { card = card, head = head }
end

-- An expansion, inside a section. The spellbook files its portals under another name,
-- which the tooltip gives.
local function NewGroup()
    local h = Kit.ListHead(scroll.content)
    h:SetHeight(GROUP_H)
    h.onClick = HeaderClick
    h:HookScript("OnEnter", function(self) Kit.ShowTip(self, self.flyoutName, "Where these are in your spellbook.") end)
    h:HookScript("OnLeave", function() GameTooltip:Hide() end)
    return h
end

local function NewNote()
    local h = CreateFrame("Frame", nil, scroll.content)
    h.text = Kit.Text(h, "", 11.5, Kit.C.sub)
    h.text:SetPoint("TOPLEFT", 6, -4)
    h.text:SetPoint("RIGHT", h, "RIGHT", -8, 0)
    h.text:SetSpacing(2)
    h.text:SetWordWrap(true)
    return h
end

--------------------------------------------------------------------------------
-- Filtering
--------------------------------------------------------------------------------

local function Matches(p, extra)
    if filterText == "" then return true end
    local hay = ((p and p.dungeon or "") .. " " .. (p and p.portalName or "") .. " "
                 .. (p and p.group and (p.group.label .. " " .. ExpansionName(p.group)) or "")
                 .. " " .. (extra or "")):lower()
    return hay:find(filterText, 1, true) ~= nil
end

local function Wanted(p)
    if p and not p.known and not NPT.db.showUnearned then return false end
    return true
end

local function Earned(n, total)
    return ("|cffe6ebf2%d|r of %d"):format(n, total)
end

--------------------------------------------------------------------------------
-- Refresh
--------------------------------------------------------------------------------

function Window:Refresh()
    if not window or not window:IsShown() then return end
    -- Secure buttons cannot be touched in combat. The window is closed by then, but
    -- an event can still land in the gap, and this is the line that holds.
    if InCombatLockdown() then return end

    local cat = Data.Build()

    ------------------------------------------------------------------ summary
    local currentLevel, expName = Data.CurrentExpansion()
    local seasonNo = Data.SeasonNumber()
    local line = seasonNo and ("Season " .. seasonNo) or "no Mythic+ season data yet"
    window.seasonFS:SetText(expName and (expName .. ", " .. line) or (line:gsub("^%l", string.upper)))
    window.countFS:SetText(("|cffe6ebf2%d|r of %d earned"):format(cat.earned, cat.total))
    local part = cat.total > 0 and cat.earned / cat.total or 0
    window.earnedBar:SetWidth(math.max(4, BAR_W * part))
    window.earnedFill:SetShown(part > 0)
    Window:RefreshFooter()

    ------------------------------------------------------------------ the list
    local y = 0
    local ri, gi, ni = 0, 0, 0
    local current                   -- the section being filled
    wipe(liveRows)
    for _, s in pairs(sections) do s.used = false end

    local function Place(f, indent)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", indent, -y)
        f:SetPoint("TOPRIGHT", scroll.content, "TOPRIGHT", -INSET, -y)
    end

    -- Sizes the last section's card to what went into it.
    local function CloseSection()
        if not current then return end
        if current.open then y = y + 7 end
        current.card:SetHeight(y - current.top)
        current = nil
    end

    local function Section(key, count)
        if current then
            CloseSection()
            y = y + SECTION_GAP
        end
        local s = sections[key]
        if not s then s = NewSection(key); sections[key] = s end
        s.used, s.top, s.groups, current = true, y, nil, s
        s.card:ClearAllPoints()
        s.card:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, -y)
        s.card:SetPoint("TOPRIGHT", scroll.content, "TOPRIGHT", 0, -y)
        s.card:Show()
        Place(s.head, INSET)
        s.open = SetHead(s.head, key, SECTIONS[key].title, count, SECTIONS[key].color)
        y = y + SECTION_H
        return s.open
    end

    local function Group(key, title, flyoutName, count)
        gi = gi + 1
        local h = groupPool[gi]
        if not h then h = NewGroup(); groupPool[gi] = h end
        if current.groups then y = y + 6 end      -- clear of the rows above
        current.groups = true
        Place(h, INSET)
        h.flyoutName = flyoutName
        local open = SetHead(h, key, title, count)
        y = y + GROUP_H
        return open
    end

    local function Note(text)
        ni = ni + 1
        local h = notePool[ni]
        if not h then h = NewNote(); notePool[ni] = h end
        Place(h, INSET)
        h:SetHeight(NOTE_H)
        h.text:SetText(text)
        h:Show()
        y = y + NOTE_H
    end

    local function Row(title, sub, portal, icon)
        ri = ri + 1
        local b = rowPool[ri]
        if not b then b = NewRow(); rowPool[ri] = b end
        Place(b, INSET)

        b.portal, b.titleText = portal, title
        local usable = portal and portal.known
        if usable then
            b:SetAttribute("type", "spell")
            b:SetAttribute("spell", portal.spellID)
        else
            -- Cleared, not left over from whatever this pooled row showed last time:
            -- a greyed row that still cast the previous portal would be a nasty one.
            b:SetAttribute("type", nil)
            b:SetAttribute("spell", nil)
        end

        b.icon:SetTexture(icon or QUESTION)
        b.icon:SetDesaturated(not usable)
        b.icon:SetAlpha(usable and 1 or 0.55)
        b.title:SetText(title)
        b.title:SetTextColor(unpack(usable and C.text or C.faint))
        b.sub:SetText(sub or "")
        b.sub:SetAlpha(usable and 1 or 0.7)
        b.state:SetText(StateText(b))
        b:Show()

        liveRows[#liveRows + 1] = b
        y = y + ROW_H
    end

    ------------------------------------------------------------- This season
    local seasonRows, seasonEarned = {}, 0
    for _, s in ipairs(cat.season) do
        if s.portal and s.portal.known then seasonEarned = seasonEarned + 1 end
        if Wanted(s.portal) and Matches(s.portal, s.name) then seasonRows[#seasonRows + 1] = s end
    end

    if #cat.season == 0 and not Searching() then
        if Section("season") then
            Note("The season's dungeons have not arrived from the server yet. They "
                 .. "usually do within a few seconds of logging in.")
        end
    elseif #seasonRows > 0 then
        if Section("season", Earned(seasonEarned, #cat.season)) then
            for _, s in ipairs(seasonRows) do
                local p = s.portal
                local sub = p and (p.portalName .. ", " .. ExpansionName(p.group))
                              or "No teleport found for this dungeon"
                Row(s.name, sub, p, (p and p.icon) or s.texture)
            end
        end
    end

    ------------------------------------------------- Dungeons and Raids
    local anyGroupShown, hiddenMatches = false, 0

    local function Kind(key, groups)
        -- Which groups have anything to show, worked out first, so a section with
        -- nothing in it under the current search or toggle is left out entirely
        -- instead of drawing an empty bar.
        local visible, earned, total = {}, 0, 0
        for _, g in ipairs(groups) do
            local rows, gEarned = {}, 0
            for _, p in ipairs(g.portals) do
                if p.known then gEarned = gEarned + 1 end
                if Matches(p) then
                    if Wanted(p) then rows[#rows + 1] = p else hiddenMatches = hiddenMatches + 1 end
                end
            end
            earned, total = earned + gEarned, total + #g.portals
            if #rows > 0 then
                visible[#visible + 1] = { g = g, rows = rows, earned = gEarned }
            end
        end
        if #visible == 0 then return end
        anyGroupShown = true

        if not Section(key, Earned(earned, total)) then return end

        for _, v in ipairs(visible) do
            local g = v.g
            local title = ExpansionName(g)
            if currentLevel and g.level == currentLevel then
                title = title .. "  |cff66707f(current)|r"
            end
            if Group("g" .. g.flyoutID, title, g.flyoutName, Earned(v.earned, #g.portals)) then
                for _, p in ipairs(v.rows) do
                    local sub = p.dungeon and p.portalName or "Name not loaded yet"
                    Row(p.dungeon or p.portalName, sub, p, p.icon)
                end
            end
        end
    end

    Kind("dungeons", cat.dungeons)
    Kind("raids", cat.raids)
    CloseSection()

    -------------------------------------------------------------- nothing
    if #cat.dungeons == 0 and #cat.raids == 0 then
        y = y + (y > 0 and SECTION_GAP or 0)
        Note("The game listed no Hero's Path portals. |cff8cd2ff/np dump|r records what "
             .. "it does say, so this can be fixed.")
    elseif not anyGroupShown and #seasonRows == 0 then
        Note(Searching() and hiddenMatches > 0
             and "Not earned yet. Switch on Show unearned to see them."
             or Searching() and ("Nothing matches \"" .. filterText .. "\".")
             or "Every portal is hidden. Switch on Show unearned to see them.")
    end

    for i = ri + 1, #rowPool do
        rowPool[i]:Hide()
        rowPool[i].portal = nil
    end
    for _, s in pairs(sections) do
        if not s.used then s.card:Hide(); s.head:Hide() end
    end
    for i = gi + 1, #groupPool do groupPool[i]:Hide() end
    for i = ni + 1, #notePool do notePool[i]:Hide() end

    scroll.content:SetHeight(math.max(1, y + 6))
    scroll:UpdateBar()
end

-- Many events can arrive together - a login brings spell data, map info and a
-- cooldown update in the same second - so they are collected into one refresh.
local refreshQueued = false

function Window:RequestRefresh()
    if not window or not window:IsShown() or refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.15, function()
        refreshQueued = false
        Window:Refresh()
    end)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

-- Just the footer switches, so flipping one does not rebuild the whole list.
function Window:RefreshFooter()
    if not window then return end
    window.unearned.toggle:SetOn(NPT.db.showUnearned)
    window.attach.toggle:SetOn(NPT.db.attachToMythicPage)
end

-- A switch with its name beside it. The name can be clicked too.
local function Switch(parent, label, tip, onClick)
    local b = CreateFrame("Button", nil, parent)
    b.kitLabel = label
    b.toggle = Kit.Toggle(b, onClick, 16)
    b.toggle:SetPoint("LEFT")
    local text = Kit.Text(b, label, 11.5, Kit.C.sub)
    text:SetPoint("LEFT", b.toggle, "RIGHT", 8, 0)
    b:SetSize(math.floor((text:GetStringWidth() or 80) + 37.5), 24)
    b:SetScript("OnClick", onClick)
    for _, f in ipairs({ b, b.toggle }) do
        f:HookScript("OnEnter", function()
            text:SetTextColor(unpack(Kit.C.text))
            Kit.ShowTip(b, label, tip)
        end)
        f:HookScript("OnLeave", function()
            text:SetTextColor(unpack(Kit.C.sub))
            GameTooltip:Hide()
        end)
    end
    return b
end

local function SavePosition(f)
    local point, _, _, x, y = f:GetPoint(1)
    if point then
        NPT.db.point, NPT.db.x, NPT.db.y = point, x, y
    end
end

local function BuildWindow()
    local f = CreateFrame("Frame", "nugsPortalsWindow", UIParent)
    f:SetSize(WIDTH, HEIGHT)
    if NPT.db.point and NPT.db.x and NPT.db.y then
        f:SetPoint(NPT.db.point, UIParent, NPT.db.point, NPT.db.x, NPT.db.y)
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    Kit.Shadow(f, 26, 0.6, 12)
    Kit.Panel(f, 12, Kit.C.window, Kit.C.rim, "BACKGROUND", -6)
    -- Escape closes it. Safe here only because the window is never open in combat,
    -- where hiding a frame holding secure buttons would be refused.
    table.insert(UISpecialFrames, "nugsPortalsWindow")

    -------------------------------------------------------------- title row
    local header = CreateFrame("Frame", nil, f)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:SetHeight(HEAD_H)

    -- Dragging, from the shared nugsMove.lua. Read the note at the top of that file
    -- before changing anything here.
    NPT.InstallMove(f, { label = "the portals window", handle = header, body = true,
                         onEnd = SavePosition })

    local icon = header:CreateTexture(nil, "ARTWORK")
    icon:SetSize(30, 30)
    icon:SetPoint("TOPLEFT", EDGE, -16)
    icon:SetTexture(ADDON_ICON)
    local glow = Kit.Glyph(header, "glow", 84, { C.accent[1], C.accent[2], C.accent[3], 0.22 }, "BACKGROUND")
    glow:SetPoint("CENTER", icon)

    local title = Kit.Text(header, "nugsPortals", 14)
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 11, 0)
    local version = Kit.Text(header, NPT.version, 10.5, Kit.C.faint)
    version:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 7, 1)
    f.seasonFS = Kit.Text(header, "", 11.5, Kit.C.sub)
    f.seasonFS:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 11, 0)

    local close = Kit.Button(f, "", 28, 28, function() f:Hide() end, "ghost")
    close:SetIcon("close", 13)
    close:SetPoint("TOPRIGHT", -12, -17)
    close:SetFrameLevel(header:GetFrameLevel() + 5)

    f.countFS = Kit.Text(header, "", 11.5, Kit.C.sub)
    f.countFS:SetPoint("TOPRIGHT", -54, -19)
    f.countFS:SetJustifyH("RIGHT")
    f.seasonFS:SetPoint("RIGHT", header, "RIGHT", -(54 + BAR_W + 12), 0)
    f.seasonFS:SetWordWrap(false)
    local track = header:CreateTexture(nil, "BACKGROUND")
    track:SetColorTexture(0, 0, 0, 0)
    track:SetSize(BAR_W, 4)
    track:SetPoint("TOPRIGHT", -54, -39)
    Kit.Round(header, 2, Kit.C.hover, "BORDER", 0, track)
    f.earnedBar = header:CreateTexture(nil, "BACKGROUND")
    f.earnedBar:SetColorTexture(0, 0, 0, 0)
    f.earnedBar:SetPoint("LEFT", track)
    f.earnedBar:SetSize(4, 4)
    f.earnedFill = Kit.Round(header, 2, C.accent, "ARTWORK", 0, f.earnedBar)

    --------------------------------------------------------------- search
    f.search = Kit.Field(f, {
        placeholder = "Find a dungeon, portal or expansion", icon = "search", height = 30,
        live = function(text)
            filterText = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
            Window:Refresh()
        end,
    })
    f.search:SetPoint("TOPLEFT", EDGE, -HEAD_H)
    f.search:SetPoint("TOPRIGHT", -EDGE, -HEAD_H)

    --------------------------------------------------------------- the list
    scroll = Kit.Scroll(f, LIST_W)
    scroll:SetPoint("TOPLEFT", EDGE, -(HEAD_H + 42))
    scroll:SetPoint("BOTTOMRIGHT", -EDGE, FOOT_H)
    Kit.Fade(scroll, Kit.C.window)

    --------------------------------------------------------------- footer
    f.unearned = Switch(f, "Show unearned", "Also list the portals you do not have yet.", function()
        NPT.db.showUnearned = not NPT.db.showUnearned
        Window:Refresh()
    end)
    f.unearned:SetPoint("BOTTOMLEFT", EDGE, 36)

    -- The switch for the panel beside the Mythic+ page. Here rather than buried in a
    -- settings page, because this window IS the settings for an addon this small, and
    -- a feature that opens on its own needs its off switch where people look first.
    f.attach = Switch(f, "Beside Mythic+ page", "When the Mythic+ Dungeons page is open, a small panel beside "
        .. "it lists this season's portals. Click one to teleport.", function()
        NPT.SetAttach(not NPT.db.attachToMythicPage)
    end)
    f.attach:SetPoint("BOTTOMRIGHT", -EDGE, 36)

    local hint = Kit.Text(f, "Click a portal to teleport. |cff8cd2ff/np help|r for commands.", 10.5, Kit.C.sub)
    hint:SetPoint("BOTTOMLEFT", EDGE, 16)
    -- Shown only when nugsSuite is absent. A note, never a dependency.
    if not _G.nugsSuite then
        local suite = Kit.Text(f, "Part of the |cff8cd2ffnugs suite|r", 10.5, Kit.C.sub)
        suite:SetPoint("BOTTOMRIGHT", -EDGE, 16)
    end

    -- Cooldowns tick down while the window is open. Once a second, and only the text:
    -- nothing secure is touched, so this is safe whenever it runs.
    --
    -- HookScript, NOT SetScript. InstallMove above already put the drag invariant into
    -- this frame's OnUpdate, and SetScript would replace it outright - silently - which
    -- is the exact mechanism that killed the drag fix twice in the sibling addons.
    local elapsed = 0
    f:HookScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 1 then return end
        elapsed = 0
        for _, row in ipairs(liveRows) do
            if row.portal and row.portal.known then row.state:SetText(StateText(row)) end
        end
    end)

    -- A frame created with CreateFrame is shown from birth, so without this the first
    -- /np builds a visible window and then toggles it straight back off.
    f:Hide()

    window = f
    return f
end

local function EnsureWindow()
    if window then return end
    BuildWindow()
    window:HookScript("OnShow", function(self)
        self._fade = 0
        Kit.Tween(self, "_fade", 1, 0.16, function(v) self:SetAlpha(v) end)
        -- Map info is asked for again on every open: it is cheap, and a season that
        -- had not arrived at login has usually arrived by now.
        if C_MythicPlus and C_MythicPlus.RequestMapInfo then pcall(C_MythicPlus.RequestMapInfo) end
    end)
    window:HookScript("OnHide", function()
        window.search:ClearFocus()
        GameTooltip:Hide()
        -- A wheel scroll still gliding would go on after the window closed, and into the
        -- fight that closed it, where moving a list of secure buttons is refused.
        if not InCombatLockdown() then scroll:Go(scroll:GetVerticalScroll() or 0, true) end
    end)
end

function Window:Toggle()
    if InCombatLockdown() then
        NPT.Print("not in combat - the buttons that cast portals are locked by the game "
                  .. "until the fight ends.")
        return
    end
    EnsureWindow()
    if window:IsShown() then
        window:Hide()
    else
        window:Show()
        Window:Refresh()
    end
end

function Window:IsShown()
    return window and window:IsShown() or false
end

-- PLAYER_REGEN_DISABLED fires just before the lockdown begins; this is the last
-- moment hiding a frame full of secure buttons is allowed. Nothing reopens it
-- afterwards - a window popping up at the end of every pull would be worse than
-- having to open it again.
function Window:OnCombatStart()
    if window and window:IsShown() then window:Hide() end
end

-- The entry in the game's own settings list, so the addon is findable there.
function NPT.InitOptions()
    Kit.GameSettings("nugsPortals", "Every dungeon and raid teleport, listed by the place it goes to. The minimap "
        .. "button opens it too, and a key can be bound to it under Key Bindings, AddOns.",
        "/np", function() Window:Toggle() end)
end
