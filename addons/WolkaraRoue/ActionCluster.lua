-- Customizable right-thumb action cluster (iPhone Action layout).
--
-- Places a large primary button under the right thumb with curved inner and outer arcs of
-- circular skill buttons radiating around it, plus combat-safe set switching (3 sets) and
-- quick Target / Stop utility buttons. Out of combat, the built-in layout editor lets the
-- player add or remove buttons (1-16), drag any button freely with grid snapping, resize
-- individual buttons, snap everything back onto the curved arc, or tap any slot to bind
-- spells, items, mounts, toys, pets, professions, macros, or built-in actions.
--
-- Nothing here reads or writes game memory, and nothing automates gameplay: every cast comes
-- from a direct touch on a standard SecureActionButtonTemplate.

local _, ns = ...

local Cluster = ns.Register("Action cluster", {})
ns.ActionCluster = Cluster

local SETS = 3
local MIN_SLOTS = 1
local MAX_SLOTS = 16
local DEFAULT_COUNT = 5
local INNER_SLOTS = 4
local OUTER_SLOTS = 6
local GRID_STEP = 12

local DEFAULTS = {
    enabled = true,
    count = DEFAULT_COUNT,
    set = 1,
    primarySize = 76,
    skillSize = 56,
    spread = 100,
    alpha = 100,
    showTarget = true,
    showStop = true,
    showSet = true,
    seeded = false,
}

local root, targetButton, stopButton, setButton, addGhost, flash
local editBar, editCountLabel, editSlotLabel, editAddBtn, editRemoveBtn, editSizeMinus, editSizePlus, selectRing
local setHolders = {}
local setButtons = {}
local selectedSlot = 1
ns.clusterEditing = false

local function ClampInt(value, low, high, fallback)
    local n = tonumber(value)
    if not n or n ~= n then n = fallback end
    return ns.Clamp(math.floor(n + 0.5), low, high)
end

local function ClampFloat(value, low, high, fallback)
    local n = tonumber(value)
    if not n or n ~= n then n = fallback end
    return ns.Clamp(n, low, high)
end

local function Settings()
    local db = ns.db
    if type(db.cluster) ~= "table" then db.cluster = {} end
    local c = db.cluster
    for key, value in pairs(DEFAULTS) do
        if c[key] == nil then c[key] = value end
    end
    c.enabled = c.enabled ~= false
    c.count = ClampInt(c.count, MIN_SLOTS, MAX_SLOTS, DEFAULT_COUNT)
    c.set = ClampInt(c.set, 1, SETS, 1)
    c.primarySize = ClampInt(c.primarySize, 56, 108, DEFAULTS.primarySize)
    c.skillSize = ClampInt(c.skillSize, 40, 84, DEFAULTS.skillSize)
    c.spread = ClampInt(c.spread, 70, 145, DEFAULTS.spread)
    c.alpha = ClampInt(c.alpha, 30, 100, DEFAULTS.alpha)
    c.showTarget = c.showTarget ~= false
    c.showStop = c.showStop ~= false
    c.showSet = c.showSet ~= false
    if type(c.pages) ~= "table" then c.pages = {} end
    for s = 1, SETS do
        if type(c.pages[s]) ~= "table" then c.pages[s] = {} end
    end
    if type(c.positions) ~= "table" then c.positions = {} end
    if type(c.scales) ~= "table" then c.scales = {} end
    return c
end

Cluster.Settings = function() return Settings() end
Cluster.MIN_SLOTS = MIN_SLOTS
Cluster.MAX_SLOTS = MAX_SLOTS
Cluster.SETS = SETS

function Cluster:Enabled()
    if not (ns.PhoneLayout and ns.PhoneLayout()) then return false end
    local db = ns.db
    if not db then return false end
    local c = Settings()
    return c.enabled == true
end

local function CopyEntry(entry)
    if type(entry) ~= "table" or not entry.kind then return nil end
    local out = {}
    for k, v in pairs(entry) do out[k] = v end
    return out
end

local function Seed(c)
    if c.seeded then return end
    c.seeded = true
    local slot = 1
    -- Carry over existing spells if the player previously configured the Duo fan or free slots.
    local fanPages = ns.db and ns.db.fan and ns.db.fan.pages
    if type(fanPages) == "table" and type(fanPages[1]) == "table" then
        for i = 1, 10 do
            local copied = CopyEntry(fanPages[1][i])
            if copied and slot <= MAX_SLOTS then
                c.pages[1][slot] = copied
                slot = slot + 1
            end
        end
    end
    if slot == 1 then
        local freeButtons = ns.db and ns.db.free and ns.db.free.buttons
        if type(freeButtons) == "table" then
            for i = 1, (ns.MAX_FREE or 12) do
                local stored = freeButtons[i]
                local copied = type(stored) == "table" and CopyEntry(stored.entry)
                if copied and slot <= MAX_SLOTS then
                    c.pages[1][slot] = copied
                    slot = slot + 1
                end
            end
        end
    end
    if slot > DEFAULT_COUNT then
        c.count = ns.Clamp(slot - 1, DEFAULT_COUNT, MAX_SLOTS)
    end
end

local function IconPath(path, fallback)
    if GetFileIDFromPath and not GetFileIDFromPath(path) then return fallback end
    return path
end

local function PolarOffset(radius, degrees)
    local rad = math.rad(degrees)
    return radius * math.cos(rad), radius * math.sin(rad)
end

-- Computes the default (x, y) offset relative to UIParent's BOTTOMRIGHT corner for slot `index`
-- out of `count` active buttons. Slot 1 is the large primary thumb anchor; slots 2..5 form
-- the curved inner skill arc; slots 6..11 form the concentric outer arc; slots 12..16 form
-- an upper third tier. All coordinates respect landscape safe margins (Dynamic Island & Home).
function Cluster.DefaultPoint(index, count, width, height, primarySize, skillSize, spread, insetX, insetY)
    width = width or (UIParent and UIParent:GetWidth()) or 956
    height = height or (UIParent and UIParent:GetHeight()) or 440
    primarySize = primarySize or DEFAULTS.primarySize
    skillSize = skillSize or DEFAULTS.skillSize
    spread = spread or DEFAULTS.spread
    insetX = insetX ~= nil and insetX or (ns.SafeInsetX and ns.SafeInsetX() or 0)
    insetY = insetY ~= nil and insetY or (ns.SafeInsetBottom and ns.SafeInsetBottom() or 0)

    local px = -(insetX + primarySize * 0.60 + 18)
    local py = insetY + primarySize * 0.60 + 16
    if index <= 1 then return px, py end

    local factor = spread / 100
    local innerR = math.max(primarySize * 0.5 + skillSize * 0.5 + 22, skillSize * 1.98) * factor
    local outerR = innerR + (skillSize + 14) * factor
    local extraR = outerR + (skillSize + 14) * factor

    if index <= 1 + INNER_SLOTS then
        local innerCount = math.min(INNER_SLOTS, math.max(1, (count or DEFAULT_COUNT) - 1))
        local slot = index - 1
        local startDeg, endDeg
        if innerCount == 1 then
            startDeg, endDeg = 136, 136
        elseif innerCount == 2 then
            startDeg, endDeg = 162, 110
        elseif innerCount == 3 then
            startDeg, endDeg = 176, 96
        else
            startDeg, endDeg = 186, 86
        end
        local t = innerCount <= 1 and 0 or (slot - 1) / (innerCount - 1)
        local dx, dy = PolarOffset(innerR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    elseif index <= 1 + INNER_SLOTS + OUTER_SLOTS then
        local outerCount = math.min(OUTER_SLOTS, math.max(1, (count or MAX_SLOTS) - 1 - INNER_SLOTS))
        local slot = index - 1 - INNER_SLOTS
        local startDeg, endDeg
        if outerCount == 1 then
            startDeg, endDeg = 136, 136
        elseif outerCount == 2 then
            startDeg, endDeg = 160, 112
        elseif outerCount == 3 then
            startDeg, endDeg = 172, 100
        elseif outerCount == 4 then
            startDeg, endDeg = 180, 92
        elseif outerCount == 5 then
            startDeg, endDeg = 184, 86
        else
            startDeg, endDeg = 188, 82
        end
        local t = outerCount <= 1 and 0 or (slot - 1) / (outerCount - 1)
        local dx, dy = PolarOffset(outerR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    else
        local extraStart = 1 + INNER_SLOTS + OUTER_SLOTS
        local extraCount = math.min(MAX_SLOTS - extraStart, math.max(1, (count or MAX_SLOTS) - extraStart))
        local slot = index - extraStart
        local startDeg = extraCount <= 1 and 144 or 184
        local endDeg = extraCount <= 1 and 144 or 104
        local t = extraCount <= 1 and 0 or (slot - 1) / (extraCount - 1)
        local dx, dy = PolarOffset(extraR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    end
end

local function SlotSize(c, index)
    local base = index == 1 and c.primarySize or c.skillSize
    local scale = ClampFloat(c.scales[index], 0.70, 1.45, 1.0)
    return math.floor(base * scale + 0.5)
end

local function ActiveSetIndex()
    if setButton and setButton.GetAttribute then
        local current = tonumber(setButton:GetAttribute("set"))
        if current and current >= 1 and current <= SETS then return current end
    end
    local c = ns.db and ns.db.cluster
    return c and ClampInt(c.set, 1, SETS, 1) or 1
end

local function SlotButton(index, setIndex)
    local s = setIndex or ActiveSetIndex()
    return setButtons[s] and setButtons[s][index] or nil
end

local function DockPickerLeft()
    local picker = _G.WolkaraMobilePicker
    if not picker then return end
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    local insetX = ns.SafeInsetX and ns.SafeInsetX() or 0
    picker:SetScale(1)
    local scale = math.min(1, (W * 0.52) / picker:GetWidth(), (H * 0.78) / picker:GetHeight())
    picker:SetScale(scale)
    picker:ClearAllPoints()
    picker:SetPoint("LEFT", UIParent, "LEFT", (insetX + 12) / scale, -(H * 0.04) / scale)
end

local function UpdateSelectionVisuals()
    if not editBar then return end
    local c = Settings()
    selectedSlot = ns.Clamp(selectedSlot or 1, 1, c.count)
    if editCountLabel then
        editCountLabel:SetText(c.count .. "/" .. MAX_SLOTS)
    end
    if editSlotLabel then
        local currentScale = math.floor(ClampFloat(c.scales[selectedSlot], 0.70, 1.45, 1.0) * 100 + 0.5)
        editSlotLabel:SetText("#" .. selectedSlot .. " (" .. currentScale .. "%)")
    end
    if editAddBtn then
        editAddBtn:SetAlpha(c.count < MAX_SLOTS and 1 or 0.4)
    end
    if editRemoveBtn then
        editRemoveBtn:SetAlpha(c.count > MIN_SLOTS and 1 or 0.4)
    end
    local target = SlotButton(selectedSlot)
    if selectRing then
        if ns.clusterEditing and target and target:IsShown() then
            selectRing:ClearAllPoints()
            selectRing:SetSize(target:GetWidth() + 16, target:GetHeight() + 16)
            selectRing:SetPoint("CENTER", target, "CENTER")
            selectRing:Show()
        else
            selectRing:Hide()
        end
    end
end

local function SelectSlot(index, openPicker)
    local c = Settings()
    selectedSlot = ns.Clamp(index or 1, 1, c.count)
    UpdateSelectionVisuals()
    if openPicker and ns.Picker and not InCombatLockdown() then
        local button = SlotButton(selectedSlot)
        if button then
            ns.Picker:Open(button)
            DockPickerLeft()
        end
    end
end

function Cluster.AddButton()
    if InCombatLockdown() then
        ns.Print(ns.T("change the controls out of combat."))
        return nil
    end
    local c = Settings()
    if c.count >= MAX_SLOTS then
        ns.Print((ns.T("maximum buttons reached (%d).")):format(MAX_SLOTS))
        return nil
    end
    c.count = c.count + 1
    local newIndex = c.count
    c.positions[newIndex] = nil
    c.scales[newIndex] = nil
    selectedSlot = newIndex
    ns.MarkChanged("cluster.add")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return newIndex
end

function Cluster.RemoveButton(slotIndex)
    if InCombatLockdown() then
        ns.Print(ns.T("change the controls out of combat."))
        return false
    end
    local c = Settings()
    if c.count <= MIN_SLOTS then
        ns.Print(ns.T("at least one action button is required."))
        return false
    end
    local index = ClampInt(slotIndex or selectedSlot, 1, c.count, c.count)
    for s = 1, SETS do
        local page = c.pages[s]
        for i = index, c.count - 1 do
            page[i] = page[i + 1]
        end
        page[c.count] = nil
    end
    for i = index, c.count - 1 do
        c.positions[i] = c.positions[i + 1]
        c.scales[i] = c.scales[i + 1]
    end
    c.positions[c.count] = nil
    c.scales[c.count] = nil
    c.count = c.count - 1
    selectedSlot = ns.Clamp(index, 1, c.count)
    ns.MarkChanged("cluster.remove")
    if ns.Picker and ns.Picker:IsOpen() then ns.Picker:Close() end
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.SnapToArc()
    if InCombatLockdown() then
        ns.Print(ns.T("change the controls out of combat."))
        return false
    end
    local c = Settings()
    c.positions = {}
    ns.MarkChanged("cluster.snap")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.ResizeSlot(slotIndex, delta)
    if InCombatLockdown() then return false end
    local c = Settings()
    local index = ClampInt(slotIndex or selectedSlot, 1, c.count, 1)
    local current = ClampFloat(c.scales[index], 0.70, 1.45, 1.0)
    local updated = ClampFloat(math.floor((current + delta) * 20 + 0.5) / 20, 0.70, 1.45, 1.0)
    if math.abs(updated - 1.0) < 0.01 then c.scales[index] = nil else c.scales[index] = updated end
    ns.MarkChanged("cluster.resize")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.ResetLayout()
    if InCombatLockdown() then
        ns.Print(ns.T("change the controls out of combat."))
        return false
    end
    local c = Settings()
    c.count = DEFAULT_COUNT
    c.primarySize = DEFAULTS.primarySize
    c.skillSize = DEFAULTS.skillSize
    c.spread = DEFAULTS.spread
    c.alpha = DEFAULTS.alpha
    c.positions = {}
    c.scales = {}
    c.showTarget = true
    c.showStop = true
    c.showSet = true
    selectedSlot = 1
    ns.MarkChanged("cluster.reset")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster:EnterEditor(slotIndex)
    if InCombatLockdown() then
        ns.Print(ns.T("customize out of combat."))
        return
    end
    if not self:Enabled() then return end
    ns.clusterEditing = true
    ns.slotEditing = true
    local quick = ns.db and ns.db.quick
    if type(quick) == "table" and quick.enabled ~= false and not quick.open then
        quick.open = true
        ns.clusterOpenedQuick = true
    end
    selectedSlot = ClampInt(slotIndex or selectedSlot, 1, Settings().count, 1)
    ns.Layout()
    ns.Refresh()
    if editBar then editBar:Show() end
    UpdateSelectionVisuals()
    ns.Print(ns.T("Button editor: drag buttons, tap + to add, x to remove, or tap Bind for spells."))
end

function Cluster:ExitEditor()
    ns.clusterEditing = false
    ns.slotEditing = false
    if editBar then editBar:Hide() end
    if selectRing then selectRing:Hide() end
    if addGhost then addGhost:Hide() end
    if ns.Picker and ns.Picker:IsOpen() then ns.Picker:Close() end
    if ns.clusterOpenedQuick then
        ns.clusterOpenedQuick = nil
        if ns.db and type(ns.db.quick) == "table" then ns.db.quick.open = false end
    end
    if InCombatLockdown() then return end
    ns.Layout()
    ns.Refresh()
end

function Cluster:ToggleEditor(slotIndex)
    if ns.clusterEditing then self:ExitEditor() else self:EnterEditor(slotIndex) end
end

local function BuildMicroButton(name, template)
    local button = CreateFrame("Button", name, root, template)
    ns.Disc(button, "BACKGROUND", 0.05, 0.05, 0.08, 0.88, 3)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    ns.Circle(button, button.icon)
    button.label = ns.Label(button, "GameFontNormalSmall")
    button.label:SetPoint("CENTER", 0, 0)
    button.label:SetShadowOffset(1, -1)
    local highlight = ns.Disc(button, "HIGHLIGHT", 1, 1, 1, 0.2, 0)
    highlight:SetBlendMode("ADD")
    return button
end

local function AttachRemoveBadge(button, index)
    local badge = CreateFrame("Button", nil, button)
    badge:SetSize(22, 22)
    badge:SetPoint("TOPRIGHT", button, "TOPRIGHT", 6, 6)
    badge:SetFrameLevel(button:GetFrameLevel() + 10)
    badge:RegisterForClicks("AnyUp")
    ns.Disc(badge, "BACKGROUND", 0.72, 0.12, 0.12, 0.96, 1)
    local cross = ns.Label(badge, "GameFontHighlightSmall", "x")
    cross:SetPoint("CENTER", 0, 0)
    badge:SetScript("OnClick", function()
        if not InCombatLockdown() and ns.clusterEditing then
            Cluster.RemoveButton(index)
        end
    end)
    badge:Hide()
    button.removeBadge = badge
end

local function AttachDragging(button, index)
    button:SetMovable(true)
    button:SetClampedToScreen(true)
    button:RegisterForDrag("LeftButton")
    button:HookScript("OnDragStart", function(self)
        if not ns.clusterEditing or InCombatLockdown() then return end
        self.swiped = true
        self.clusterMoving = true
        SelectSlot(index, false)
        self:StartMoving()
    end)
    button:HookScript("OnDragStop", function(self)
        if not self.clusterMoving then return end
        self.clusterMoving = nil
        self:StopMovingOrSizing()
        local cx, cy = self:GetCenter()
        local W, H = UIParent:GetWidth(), UIParent:GetHeight()
        if cx and cy and W and H then
            local insetX = ns.SafeInsetX and ns.SafeInsetX() or 0
            local insetY = ns.SafeInsetBottom and ns.SafeInsetBottom() or 0
            local half = (self:GetWidth() or 56) * 0.5
            cx = ns.Clamp(cx, insetX + half + 6, W - insetX - half - 6)
            cy = ns.Clamp(cy, insetY + half + 6, H - half - 12)
            local rx = cx - W
            local ry = cy
            rx = math.floor(rx / GRID_STEP + 0.5) * GRID_STEP
            ry = math.floor(ry / GRID_STEP + 0.5) * GRID_STEP
            local c = Settings()
            c.positions[index] = { x = rx, y = ry }
            ns.MarkChanged("cluster.move")
            ns.Layout()
            UpdateSelectionVisuals()
        end
    end)
    button:HookScript("PostClick", function(self, _, down)
        if down or not ns.clusterEditing or InCombatLockdown() then return end
        SelectSlot(index, false)
        if ns.Picker and ns.Picker:IsOpen() then DockPickerLeft() end
    end)
end

local function BuildEditBar()
    editBar = CreateFrame("Frame", "WolkaraMobileClusterEditBar", UIParent)
    editBar:SetFrameStrata("FULLSCREEN_DIALOG")
    editBar:SetSize(700, 48)
    editBar:SetPoint("TOP", UIParent, "TOP", 0, -14)
    editBar:EnableMouse(true)
    ns.Box(editBar, "BACKGROUND", 0.06, 0.05, 0.04, 0.94)
    if ns.Skin and ns.Skin.Surface then ns.Skin.Surface(editBar, "panel", 2) end

    local x = 10
    local function AddTool(text, width, onClick, r, g, b)
        local btn = ns.UIButton(editBar, text, width, 34, onClick)
        btn:SetPoint("LEFT", editBar, "LEFT", x, 0)
        if r then btn.back:SetVertexColor(r, g, b, 0.95) end
        x = x + width + 6
        return btn
    end

    editCountLabel = ns.Label(editBar, "GameFontNormal", "5/16")
    editCountLabel:SetPoint("LEFT", editBar, "LEFT", x, 0)
    editCountLabel:SetWidth(42)
    x = x + 46

    editAddBtn = AddTool("+ " .. ns.T("Add"), 78, function()
        local idx = Cluster.AddButton()
        if idx then SelectSlot(idx, true) end
    end, 0.2, 0.48, 0.25)

    editRemoveBtn = AddTool("- " .. ns.T("Remove"), 88, function()
        Cluster.RemoveButton(selectedSlot)
    end, 0.55, 0.16, 0.16)

    AddTool(ns.T("Bind"), 66, function()
        SelectSlot(selectedSlot, true)
    end)

    editSlotLabel = ns.Label(editBar, "GameFontHighlightSmall", "#1 (100%)")
    editSlotLabel:SetPoint("LEFT", editBar, "LEFT", x, 0)
    editSlotLabel:SetWidth(68)
    x = x + 70

    editSizeMinus = AddTool("-", 32, function() Cluster.ResizeSlot(selectedSlot, -0.10) end)
    editSizePlus = AddTool("+", 32, function() Cluster.ResizeSlot(selectedSlot, 0.10) end)

    AddTool(ns.T("Snap arc"), 84, function() Cluster.SnapToArc() end)
    AddTool(ns.T("Reset"), 62, function() Cluster.ResetLayout() end)

    local done = ns.UIButton(editBar, ns.T("Save & Exit"), 102, 34, function() Cluster:ExitEditor() end)
    done:SetPoint("RIGHT", editBar, "RIGHT", -8, 0)
    done.back:SetVertexColor(0.2, 0.48, 0.25, 0.95)
    if ns.SaveOver then ns.SaveOver(done, function() Cluster:ExitEditor() end) end
    editBar:SetWidth(math.max(x + 114, 720))
    editBar:Hide()

    selectRing = CreateFrame("Frame", "WolkaraMobileClusterSelection", UIParent)
    selectRing:SetFrameStrata("MEDIUM")
    selectRing:EnableMouse(false)
    local glow = ns.Disc(selectRing, "OVERLAY", 1, 0.84, 0.25, 0.55, 0)
    glow:SetBlendMode("ADD")
    selectRing:Hide()
end

local function SetFeedback()
    if PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.IG_ABILITY_PAGE_TURN) or 836, "Master") end
    if flash and flash.anim then flash.anim:Stop(); flash.anim:Play() end
end

function Cluster:Init()
    local c = Settings()
    Seed(c)

    root = CreateFrame("Frame", "WolkaraMobileCluster", UIParent)
    root:SetAllPoints(UIParent)
    root:SetFrameStrata("LOW")
    root:Hide()

    for s = 1, SETS do
        local holder = CreateFrame("Frame", "WolkaraMobileClusterSet" .. s, root, "SecureHandlerBaseTemplate")
        holder:SetAllPoints(UIParent)
        holder:EnableMouse(false)
        setHolders[s] = holder
        setButtons[s] = {}
        for index = 1, MAX_SLOTS do
            local size = index == 1 and c.primarySize or c.skillSize
            local button = ns.CreateActionButton("WolkaraMobileCluster" .. s .. "Slot" .. index, holder, size,
                function() return Settings().pages[s][index] end,
                function(entry) Settings().pages[s][index] = entry end)
            button:SetAttribute("useOnKeyDown", true)
            if index == 1 then
                button.primaryRim = ns.Disc(button, "BACKGROUND", 0.92, 0.72, 0.24, 0.95, 7)
                button.primaryRim:SetDrawLayer("BACKGROUND", -6)
            end
            AttachRemoveBadge(button, index)
            AttachDragging(button, index)
            button:Hide()
            setButtons[s][index] = button
        end
    end

    flash = CreateFrame("Frame", nil, root)
    flash:EnableMouse(false)
    flash:SetFrameLevel(root:GetFrameLevel() + 2)
    flash.disc = ns.Disc(flash, "BACKGROUND", 1, 0.82, 0.3, 1, 0)
    flash:SetAlpha(0)
    flash.anim = flash:CreateAnimationGroup()
    local rise = flash.anim:CreateAnimation("Alpha")
    rise:SetFromAlpha(0); rise:SetToAlpha(0.24); rise:SetDuration(0.06); rise:SetOrder(1)
    local fall = flash.anim:CreateAnimation("Alpha")
    fall:SetFromAlpha(0.24); fall:SetToAlpha(0); fall:SetDuration(0.22); fall:SetOrder(2)

    targetButton = BuildMicroButton("WolkaraMobileClusterTarget", "SecureActionButtonTemplate")
    targetButton:RegisterForClicks("AnyUp", "AnyDown")
    targetButton:SetAttribute("useOnKeyDown", true)
    targetButton:SetAttribute("type", "macro")
    targetButton:SetAttribute("macrotext", "/targetenemy")
    targetButton.icon:SetTexture(IconPath("Interface\\Icons\\Ability_Hunter_SniperTraining", "Interface\\Icons\\Ability_Hunter_SniperShot"))
    targetButton.icon:SetAlpha(0.75)
    targetButton.label:SetText("Tab")

    stopButton = BuildMicroButton("WolkaraMobileClusterStop", "SecureActionButtonTemplate")
    stopButton:RegisterForClicks("AnyUp", "AnyDown")
    stopButton:SetAttribute("useOnKeyDown", true)
    stopButton:SetAttribute("type", "macro")
    stopButton:SetAttribute("macrotext", "/stopcasting\n/cleartarget [dead]")
    stopButton.icon:SetTexture(IconPath("Interface\\Icons\\Spell_Shadow_SacrificialShield", "Interface\\Icons\\INV_Misc_QuestionMark"))
    stopButton.icon:SetAlpha(0.72)
    stopButton.label:SetText("Esc")

    setButton = BuildMicroButton("WolkaraMobileClusterSetSwitch", "SecureHandlerClickTemplate")
    setButton:RegisterForClicks("AnyUp")
    for s = 1, SETS do setButton:SetFrameRef("set" .. s, setHolders[s]) end
    setButton:SetAttribute("_onclick", [=[
        local nextSet = (self:GetAttribute("set") or 1) % 3 + 1
        self:SetAttribute("set", nextSet)
        for idx = 1, 3 do
            local holder = self:GetFrameRef("set" .. idx)
            if idx == nextSet then holder:Show() else holder:Hide() end
        end
    ]=])
    setButton.icon:SetTexture("Interface\\Icons\\INV_Misc_Note_04")
    setButton.icon:SetAlpha(0.45)
    setButton:HookScript("OnClick", function(self)
        local active = tonumber(self:GetAttribute("set")) or 1
        self.label:SetText(active .. "/" .. SETS)
        if ns.db and type(ns.db.cluster) == "table" then ns.db.cluster.set = active end
        SetFeedback()
        UpdateSelectionVisuals()
    end)

    -- Ghost "+" button shown at the next arc slot in Edit Mode for one-tap button creation.
    addGhost = CreateFrame("Button", "WolkaraMobileClusterAddGhost", root)
    addGhost:SetFrameStrata("MEDIUM")
    addGhost:RegisterForClicks("AnyUp")
    ns.Disc(addGhost, "BACKGROUND", 0.14, 0.45, 0.22, 0.72, 2)
    addGhost.plus = ns.Label(addGhost, "GameFontNormalHuge", "+")
    addGhost.plus:SetPoint("CENTER", 0, 0)
    addGhost.plus:SetTextColor(0.85, 1, 0.85)
    local ghostGlow = ns.Disc(addGhost, "HIGHLIGHT", 0.4, 1, 0.5, 0.25, 0)
    ghostGlow:SetBlendMode("ADD")
    addGhost:SetScript("OnClick", function()
        if ns.clusterEditing and not InCombatLockdown() then
            local idx = Cluster.AddButton()
            if idx then SelectSlot(idx, true) end
        end
    end)
    addGhost:Hide()

    BuildEditBar()
end

local function HideFreeRight()
    for index = 1, (ns.MAX_FREE or 12) do
        local button = _G["WolkaraMobileFree" .. index]
        if button then button:Hide() end
    end
end

function Cluster:Layout()
    if not root or InCombatLockdown() then return end
    local c = Settings()
    if not self:Enabled() then
        root:Hide()
        if editBar then editBar:Hide() end
        if selectRing then selectRing:Hide() end
        return
    end

    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    local insetX = ns.SafeInsetX and ns.SafeInsetX() or 0
    local insetY = ns.SafeInsetBottom and ns.SafeInsetBottom() or 0
    local alpha = c.alpha / 100

    for s = 1, SETS do
        for index = 1, MAX_SLOTS do
            local button = setButtons[s][index]
            if index <= c.count then
                local size = SlotSize(c, index)
                local pos = c.positions[index]
                local x, y
                if type(pos) == "table" and tonumber(pos.x) and tonumber(pos.y) then
                    x, y = tonumber(pos.x), tonumber(pos.y)
                else
                    x, y = Cluster.DefaultPoint(index, c.count, W, H, c.primarySize, c.skillSize, c.spread, insetX, insetY)
                end
                button:ClearAllPoints()
                button:SetSize(size, size)
                button:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", x, y)
                local reach = math.floor(size * 0.14 + 0.5)
                button:SetHitRectInsets(-reach, -reach, -reach, -reach)
                button:SetFrameLevel(root:GetFrameLevel() + (index == 1 and 5 or 4))
                if button.removeBadge then
                    button.removeBadge:SetShown(ns.clusterEditing and c.count > MIN_SLOTS)
                end
                button:Show()
            else
                if button.removeBadge then button.removeBadge:Hide() end
                button:Hide()
            end
            ns.ApplyButton(button)
        end
        setHolders[s]:SetShown(s == c.set)
    end

    -- Place utility micro-buttons around the primary anchor.
    local px, py = Cluster.DefaultPoint(1, c.count, W, H, c.primarySize, c.skillSize, c.spread, insetX, insetY)
    local small = math.floor(c.skillSize * 0.74 + 0.5)
    local microReach = math.floor(small * 0.25 + 0.5)

    setButton:ClearAllPoints()
    setButton:SetSize(small, small)
    setButton:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", -(insetX + small * 0.60 + 8), py + c.primarySize * 0.62 + small * 0.50 + 8)
    setButton:SetHitRectInsets(-microReach, -microReach, -microReach, -microReach)
    setButton:SetFrameLevel(root:GetFrameLevel() + 6)
    setButton:SetAttribute("set", c.set)
    setButton.label:SetText(c.set .. "/" .. SETS)
    setButton:SetAlpha(alpha)
    setButton:SetShown(c.showSet)

    targetButton:ClearAllPoints()
    targetButton:SetSize(small, small)
    targetButton:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", px - c.primarySize * 0.65 - small * 0.55 - 8, insetY + small * 0.55 + 8)
    targetButton:SetHitRectInsets(-microReach, -microReach, -microReach, -microReach)
    targetButton:SetFrameLevel(root:GetFrameLevel() + 6)
    targetButton:SetAlpha(alpha)
    targetButton:SetShown(c.showTarget)

    stopButton:ClearAllPoints()
    stopButton:SetSize(small, small)
    stopButton:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", px - c.primarySize * 0.65 - small * 1.75 - 16, insetY + small * 0.55 + 8)
    stopButton:SetHitRectInsets(-microReach, -microReach, -microReach, -microReach)
    stopButton:SetFrameLevel(root:GetFrameLevel() + 6)
    stopButton:SetAlpha(alpha)
    stopButton:SetShown(c.showStop)

    local flashSize = (c.primarySize + c.skillSize * 3.5)
    flash:ClearAllPoints()
    flash:SetSize(flashSize, flashSize)
    flash:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", px, py)

    if addGhost then
        if ns.clusterEditing and c.count < MAX_SLOTS then
            local gx, gy = Cluster.DefaultPoint(c.count + 1, c.count + 1, W, H, c.primarySize, c.skillSize, c.spread, insetX, insetY)
            addGhost:ClearAllPoints()
            addGhost:SetSize(c.skillSize, c.skillSize)
            addGhost:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", gx, gy)
            addGhost:Show()
        else
            addGhost:Hide()
        end
    end

    if editBar then
        editBar:SetScale(1)
        editBar:SetScale(math.min(1, (W - 2 * insetX - 24) / editBar:GetWidth()))
        editBar:SetShown(ns.clusterEditing)
    end

    root:Show()
    HideFreeRight()
    self:Refresh()
    UpdateSelectionVisuals()
end

function Cluster:Refresh()
    if not root or not ns.db then return end
    local c = Settings()
    local alpha = c.alpha / 100
    for s = 1, SETS do
        for index = 1, c.count do
            local button = setButtons[s][index]
            ns.RefreshButton(button)
            local emptyAlpha = (ns.editing or ns.slotEditing or ns.clusterEditing) and 0.95 or (alpha * 0.42)
            button:SetAlpha(button:GetEntry() and alpha or emptyAlpha)
            if button.removeBadge then
                button.removeBadge:SetShown(ns.clusterEditing and c.count > MIN_SLOTS)
            end
        end
    end
end

function Cluster:SetEditing(on)
    if on and self:Enabled() then
        self:EnterEditor(selectedSlot)
    elseif not on and ns.clusterEditing then
        self:ExitEditor()
    else
        self:Refresh()
    end
end

function Cluster:CombatStarts()
    if ns.clusterEditing then
        ns.clusterEditing = false
        ns.slotEditing = false
        if editBar then editBar:Hide() end
        if selectRing then selectRing:Hide() end
        if addGhost then addGhost:Hide() end
    end
    for s = 1, SETS do
        for index = 1, MAX_SLOTS do
            local button = setButtons[s][index]
            if button and button.removeBadge then button.removeBadge:Hide() end
            if button and button.suppressed then ns.ApplyButton(button) end
        end
    end
end

function Cluster:Buttons()
    local list = {}
    for s = 1, SETS do
        for index = 1, MAX_SLOTS do
            local button = setButtons[s] and setButtons[s][index]
            if button then list[#list + 1] = button end
        end
    end
    return list
end

local function Each(fn)
    if not root then return end
    for s = 1, SETS do
        for index = 1, MAX_SLOTS do
            local button = setButtons[s] and setButtons[s][index]
            if button then fn(button) end
        end
    end
end

local ticker = CreateFrame("Frame")
local since = 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    since = since + elapsed
    if since < 0.2 or not root or not root:IsShown() then return end
    since = 0
    local active = ActiveSetIndex()
    local list = setButtons[active]
    if not list then return end
    for _, button in ipairs(list) do
        if button:IsShown() then ns.UpdateState(button) end
    end
end)

local function Cooldowns() if ns.db then Each(ns.UpdateCooldown) end end
ns.On("SPELL_UPDATE_COOLDOWN", Cooldowns)
ns.On("BAG_UPDATE_COOLDOWN", Cooldowns)
ns.On("PLAYER_TARGET_CHANGED", Cooldowns)
ns.On("UNIT_AURA", function(unit) if unit == "player" or unit == "target" then Cooldowns() end end)
ns.On("BAG_UPDATE", function() if ns.db then Cluster:Refresh() end end)
ns.On("SPELLS_CHANGED", function()
    if not ns.db then return end
    Cluster:Refresh()
    if not InCombatLockdown() then Each(ns.ApplyButton) end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
    if not (ns.db and setButton and type(ns.db.cluster) == "table") then return end
    ns.db.cluster.set = ActiveSetIndex()
end)

local slash = SlashCmdList.WOLKARAMOBILE
SlashCmdList.WOLKARAMOBILE = function(message)
    local command, value = (message or ""):lower():match("^%s*cluster%s*(%S*)%s*(%S*)")
    if not command or not ns.db then return slash(message) end
    if InCombatLockdown() then ns.Print(ns.T("change the controls out of combat.")); return end
    local c = Settings()
    local number = tonumber(value)
    if command == "edit" then
        ns.db.layout = "phone"
        Cluster:ToggleEditor()
        return
    elseif command == "add" then
        Cluster.AddButton()
        return
    elseif command == "remove" or command == "del" then
        Cluster.RemoveButton(number or selectedSlot)
        return
    elseif command == "snap" then
        Cluster.SnapToArc()
        return
    elseif command == "reset" then
        Cluster.ResetLayout()
        return
    elseif command == "on" then c.enabled = true
    elseif command == "off" then c.enabled = false
    elseif command == "count" and number then c.count = ClampInt(number, MIN_SLOTS, MAX_SLOTS, c.count)
    elseif command == "primary" and number then c.primarySize = ClampInt(number, 56, 108, c.primarySize)
    elseif command == "size" and number then c.skillSize = ClampInt(number, 40, 84, c.skillSize)
    elseif command == "spread" and number then c.spread = ClampInt(number, 70, 145, c.spread)
    elseif command == "alpha" and number then c.alpha = ClampInt(number, 30, 100, c.alpha)
    elseif command == "set" and number then c.set = ClampInt(number, 1, SETS, c.set)
    else
        ns.Print("/mobile cluster edit | add | remove [slot] | snap | reset | count 1-16 | primary 56-108 | size 40-84 | spread 70-145 | alpha 30-100 | set 1-3")
        return
    end
    ns.MarkChanged("cluster.slash")
    ns.Layout()
    ns.Refresh()
end
