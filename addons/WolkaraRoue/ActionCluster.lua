-- Customizable right-thumb action cluster (iPhone Action layout).
--
-- Places a large primary button under the right thumb with curved inner and outer arcs of
-- circular skill buttons radiating around it, plus combat-safe set switching (3 sets) and
-- customizable Target / Stop utility buttons. Out of combat, the built-in visual Arc editor
-- lets the player add or remove buttons (1-16), drag individual buttons or move the entire
-- arc, adjust arc radius / angle / curve live, resize individual buttons, swap slots, sync
-- spells from WoW's action bars, and assign any spell, item, macro, mount, or custom spell
-- icon to any specific button.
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
    arcAngle = 0,
    arcSweep = 100,
    anchorX = 0,
    anchorY = 0,
    alpha = 100,
    gridSnap = true,
    showLabels = false,
    showTarget = true,
    showStop = true,
    showSet = true,
    seeded = false,
    barsSynced = false,
}

local DEFAULT_UTIL_ICONS = {
    target = "Interface\\Icons\\Ability_Hunter_SniperTraining",
    stop = "Interface\\Icons\\Spell_Shadow_SacrificialShield",
    set = "Interface\\Icons\\INV_Misc_Note_04",
}

local root, targetButton, stopButton, setButton, addGhost, moveHandle, flash
local editBar, editPreviewIcon, editSlotLabel, editAddBtn, editRemoveBtn, editSwapBtn, editGridBtn, editSetBtn, selectRing
local setHolders = {}
local setButtons = {}
local selectedSlot = 1
local selectedUtil = nil
local swapSourceSlot = nil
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
    c.arcAngle = ClampInt(c.arcAngle, -35, 35, DEFAULTS.arcAngle)
    c.arcSweep = ClampInt(c.arcSweep, 65, 135, DEFAULTS.arcSweep)
    c.anchorX = ClampInt(c.anchorX, -420, 120, DEFAULTS.anchorX)
    c.anchorY = ClampInt(c.anchorY, -120, 260, DEFAULTS.anchorY)
    c.alpha = ClampInt(c.alpha, 30, 100, DEFAULTS.alpha)
    c.gridSnap = c.gridSnap ~= false
    c.showLabels = c.showLabels == true
    c.showTarget = c.showTarget ~= false
    c.showStop = c.showStop ~= false
    c.showSet = c.showSet ~= false
    if type(c.pages) ~= "table" then c.pages = {} end
    for s = 1, SETS do
        if type(c.pages[s]) ~= "table" then c.pages[s] = {} end
    end
    if type(c.positions) ~= "table" then c.positions = {} end
    if type(c.scales) ~= "table" then c.scales = {} end
    if type(c.utilPositions) ~= "table" then c.utilPositions = {} end
    if type(c.utilIcons) ~= "table" then c.utilIcons = {} end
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

local function ActionSlotEntry(actionSlot)
    if not GetActionInfo then return nil end
    local ok, kind, id = pcall(GetActionInfo, actionSlot)
    if not ok or not kind or not id then return nil end
    if kind == "spell" then
        return { kind = "spell", id = id }
    elseif kind == "item" then
        return { kind = "item", id = id }
    elseif kind == "macro" then
        local name = GetMacroInfo and (GetMacroInfo(id)) or nil
        if name then return { kind = "macro", id = name } end
    end
    return nil
end

local SET_ACTION_SLOTS = {
    { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 61, 62, 63, 64 },
    { 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 49, 50, 51, 52 },
    { 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40 },
}

local function HasAnyBoundSlot(page)
    if type(page) ~= "table" then return false end
    for i = 1, MAX_SLOTS do
        if type(page[i]) == "table" and page[i].kind then return true end
    end
    return false
end

local function ActiveSetIndex()
    if setButton and setButton.GetAttribute then
        local current = tonumber(setButton:GetAttribute("set"))
        if current and current >= 1 and current <= SETS then return current end
    end
    local c = ns.db and ns.db.cluster
    return c and ClampInt(c.set, 1, SETS, 1) or 1
end

-- Pulls real spells, items, and macros (with their native spell icons) from WoW's action bars
-- into the requested cluster set. When `overwrite` is false, existing bindings are kept.
function Cluster.SyncFromActionBars(overwrite, setIndex)
    if InCombatLockdown() then
        ns.Print(ns.T("change the controls out of combat."))
        return 0
    end
    local c = Settings()
    local s = ClampInt(setIndex or ActiveSetIndex(), 1, SETS, 1)
    local page = c.pages[s]
    local slots = SET_ACTION_SLOTS[s] or SET_ACTION_SLOTS[1]
    local filled, highest = 0, 0
    local targetIdx = 1
    for _, actionSlot in ipairs(slots) do
        if targetIdx > MAX_SLOTS then break end
        local entry = ActionSlotEntry(actionSlot)
        if entry then
            if overwrite or not page[targetIdx] then
                page[targetIdx] = entry
                filled = filled + 1
            end
            highest = math.max(highest, targetIdx)
            targetIdx = targetIdx + 1
        end
    end
    if highest > c.count then
        c.count = ns.Clamp(highest, DEFAULT_COUNT, MAX_SLOTS)
    end
    if filled > 0 then
        c.barsSynced = true
        if ns.MarkChanged then ns.MarkChanged("cluster.sync") end
        if ns.Layout then ns.Layout() end
        if ns.Refresh then ns.Refresh() end
    end
    return filled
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
    if GetFileIDFromPath and type(path) == "string" and not GetFileIDFromPath(path) then return fallback end
    return path
end

local function PolarOffset(radius, degrees)
    local rad = math.rad(degrees)
    return radius * math.cos(rad), radius * math.sin(rad)
end

local function ArcSpan(startDeg, endDeg, sweepPct, angleOffset)
    local mid = (startDeg + endDeg) * 0.5 + (angleOffset or 0)
    local half = ((startDeg - endDeg) * 0.5) * ((sweepPct or 100) / 100)
    return mid + half, mid - half
end

-- Computes the default (x, y) offset relative to UIParent's BOTTOMRIGHT corner for slot `index`
-- out of `count` active buttons. Slot 1 is the large primary thumb anchor; slots 2..5 form
-- the curved inner skill arc; slots 6..11 form the concentric outer arc; slots 12..16 form
-- an upper third tier. Respects safe margins plus optional arcAngle, arcSweep, and anchor offset.
function Cluster.DefaultPoint(index, count, width, height, primarySize, skillSize, spread, insetX, insetY, arcAngle, arcSweep, anchorX, anchorY)
    width = width or (UIParent and UIParent:GetWidth()) or 956
    height = height or (UIParent and UIParent:GetHeight()) or 440
    primarySize = primarySize or DEFAULTS.primarySize
    skillSize = skillSize or DEFAULTS.skillSize
    spread = spread or DEFAULTS.spread
    insetX = insetX ~= nil and insetX or (ns.SafeInsetX and ns.SafeInsetX() or 0)
    insetY = insetY ~= nil and insetY or (ns.SafeInsetBottom and ns.SafeInsetBottom() or 0)
    arcAngle = arcAngle or 0
    arcSweep = arcSweep or 100
    anchorX = anchorX or 0
    anchorY = anchorY or 0

    local px = -(insetX + primarySize * 0.60 + 18) + anchorX
    local py = insetY + primarySize * 0.60 + 16 + anchorY
    if index <= 1 then return math.floor(px + 0.5), math.floor(py + 0.5) end

    local factor = spread / 100
    local innerR = math.max(primarySize * 0.5 + skillSize * 0.5 + 22, skillSize * 1.98) * factor
    local outerR = innerR + (skillSize + 14) * factor
    local extraR = outerR + (skillSize + 14) * factor

    if index <= 1 + INNER_SLOTS then
        local innerCount = math.min(INNER_SLOTS, math.max(1, (count or DEFAULT_COUNT) - 1))
        local slot = index - 1
        local baseStart, baseEnd
        if innerCount == 1 then
            baseStart, baseEnd = 136, 136
        elseif innerCount == 2 then
            baseStart, baseEnd = 162, 110
        elseif innerCount == 3 then
            baseStart, baseEnd = 176, 96
        else
            baseStart, baseEnd = 186, 86
        end
        local startDeg, endDeg = ArcSpan(baseStart, baseEnd, arcSweep, arcAngle)
        local t = innerCount <= 1 and 0 or (slot - 1) / (innerCount - 1)
        local dx, dy = PolarOffset(innerR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    elseif index <= 1 + INNER_SLOTS + OUTER_SLOTS then
        local outerCount = math.min(OUTER_SLOTS, math.max(1, (count or MAX_SLOTS) - 1 - INNER_SLOTS))
        local slot = index - 1 - INNER_SLOTS
        local baseStart, baseEnd
        if outerCount == 1 then
            baseStart, baseEnd = 136, 136
        elseif outerCount == 2 then
            baseStart, baseEnd = 160, 112
        elseif outerCount == 3 then
            baseStart, baseEnd = 172, 100
        elseif outerCount == 4 then
            baseStart, baseEnd = 180, 92
        elseif outerCount == 5 then
            baseStart, baseEnd = 184, 86
        else
            baseStart, baseEnd = 188, 82
        end
        local startDeg, endDeg = ArcSpan(baseStart, baseEnd, arcSweep, arcAngle)
        local t = outerCount <= 1 and 0 or (slot - 1) / (outerCount - 1)
        local dx, dy = PolarOffset(outerR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    else
        local extraStart = 1 + INNER_SLOTS + OUTER_SLOTS
        local extraCount = math.min(MAX_SLOTS - extraStart, math.max(1, (count or MAX_SLOTS) - extraStart))
        local slot = index - extraStart
        local baseStart = extraCount <= 1 and 144 or 184
        local baseEnd = extraCount <= 1 and 144 or 104
        local startDeg, endDeg = ArcSpan(baseStart, baseEnd, arcSweep, arcAngle)
        local t = extraCount <= 1 and 0 or (slot - 1) / (extraCount - 1)
        local dx, dy = PolarOffset(extraR, startDeg + (endDeg - startDeg) * t)
        return math.floor(px + dx + 0.5), math.floor(py + dy + 0.5)
    end
end

local function SlotSize(c, index)
    local base = index == 1 and c.primarySize or c.skillSize
    local scale = ClampFloat(c.scales[index], 0.70, 1.50, 1.0)
    return math.floor(base * scale + 0.5)
end

local function SlotButton(index, setIndex)
    local s = setIndex or ActiveSetIndex()
    return setButtons[s] and setButtons[s][index] or nil
end

local function UtilButton(key)
    if key == "target" then return targetButton
    elseif key == "stop" then return stopButton
    elseif key == "set" then return setButton end
    return nil
end

local function UtilDisplayName(key)
    if key == "target" then return ns.T("Target")
    elseif key == "stop" then return ns.T("Stop cast")
    elseif key == "set" then return ns.T("Set") end
    return ""
end

local function UtilCurrentIcon(key)
    local c = Settings()
    local custom = c.utilIcons[key]
    if custom then return custom end
    if key == "target" then
        return IconPath(DEFAULT_UTIL_ICONS.target, "Interface\\Icons\\Ability_Hunter_SniperShot")
    elseif key == "stop" then
        return IconPath(DEFAULT_UTIL_ICONS.stop, ns.QUESTION or "Interface\\Icons\\INV_Misc_QuestionMark")
    end
    return DEFAULT_UTIL_ICONS.set
end

local function DockPickerLeft()
    local picker = _G.WolkaraMobilePicker
    if not picker then return end
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    local insetX = ns.SafeInsetX and ns.SafeInsetX() or 0
    picker:SetScale(1)
    local scale = math.min(1, (W * 0.50) / picker:GetWidth(), (H * 0.72) / picker:GetHeight())
    picker:SetScale(scale)
    picker:ClearAllPoints()
    picker:SetPoint("LEFT", UIParent, "LEFT", (insetX + 10) / scale, -(H * 0.08) / scale)
end

local function ShortName(text, maxChars)
    if not text or text == "" then return "" end
    if #text <= maxChars then return text end
    return text:sub(1, maxChars - 1) .. "."
end

local function UpdateSelectionVisuals()
    if not editBar then return end
    local c = Settings()
    local activeSet = ActiveSetIndex()
    selectedSlot = ns.Clamp(selectedSlot or 1, 1, c.count)

    local targetFrame, iconTex, labelText
    if selectedUtil then
        targetFrame = UtilButton(selectedUtil)
        iconTex = UtilCurrentIcon(selectedUtil)
        labelText = UtilDisplayName(selectedUtil) .. " (" .. ns.T("icon") .. ")"
    else
        targetFrame = SlotButton(selectedSlot, activeSet)
        local entry = c.pages[activeSet][selectedSlot]
        iconTex = entry and ns.EntryIcon(entry) or ns.QUESTION
        local name = entry and ns.EntryName(entry) or ns.T("Empty")
        local pct = math.floor(ClampFloat(c.scales[selectedSlot], 0.70, 1.50, 1.0) * 100 + 0.5)
        labelText = "#" .. selectedSlot .. " " .. ShortName(name, 12) .. " " .. pct .. "%"
    end

    if editPreviewIcon then
        editPreviewIcon:SetTexture(iconTex or ns.QUESTION)
    end
    if editSlotLabel then
        editSlotLabel:SetText(labelText)
    end
    if editAddBtn then
        editAddBtn:SetAlpha(c.count < MAX_SLOTS and 1 or 0.4)
    end
    if editRemoveBtn then
        editRemoveBtn:SetAlpha((not selectedUtil and c.count > MIN_SLOTS) and 1 or 0.4)
    end
    if editSwapBtn then
        local swapping = swapSourceSlot ~= nil
        editSwapBtn.back:SetVertexColor(swapping and 0.85 or 0.18, swapping and 0.68 or 0.18, swapping and 0.22 or 0.22, 0.95)
    end
    if editGridBtn then
        editGridBtn.text:SetText(c.gridSnap and ns.T("Grid: On") or ns.T("Grid: Off"))
        editGridBtn.back:SetVertexColor(c.gridSnap and 0.84 or 0.18, c.gridSnap and 0.65 or 0.18, c.gridSnap and 0.16 or 0.22, 0.95)
    end
    if editSetBtn then
        editSetBtn.text:SetText(ns.T("Set") .. " " .. activeSet .. "/" .. SETS)
    end

    if selectRing then
        if ns.clusterEditing and targetFrame and targetFrame:IsShown() then
            selectRing:ClearAllPoints()
            selectRing:SetSize(targetFrame:GetWidth() + 16, targetFrame:GetHeight() + 16)
            selectRing:SetPoint("CENTER", targetFrame, "CENTER")
            selectRing:Show()
        else
            selectRing:Hide()
        end
    end
end

local function OpenTargetPicker(openMode)
    if not ns.Picker or InCombatLockdown() then return end
    local targetFrame = selectedUtil and UtilButton(selectedUtil) or SlotButton(selectedSlot)
    if not targetFrame then return end
    if openMode == "icons" or selectedUtil then
        ns.Picker:OpenIcons(targetFrame)
    else
        ns.Picker:Open(targetFrame, openMode)
    end
    DockPickerLeft()
end

local function SelectSlot(index, openMode)
    local c = Settings()
    selectedUtil = nil
    selectedSlot = ns.Clamp(index or 1, 1, c.count)
    UpdateSelectionVisuals()
    if openMode then
        OpenTargetPicker(openMode == true and nil or openMode)
    elseif ns.Picker and ns.Picker:IsOpen() then
        OpenTargetPicker(nil)
    end
end

local function SelectUtil(key, openIcons)
    selectedUtil = key
    swapSourceSlot = nil
    UpdateSelectionVisuals()
    if openIcons or (ns.Picker and ns.Picker:IsOpen()) then
        OpenTargetPicker("icons")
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
    selectedUtil = nil
    swapSourceSlot = nil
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
    selectedUtil = nil
    swapSourceSlot = nil
    selectedSlot = ns.Clamp(index, 1, c.count)
    ns.MarkChanged("cluster.remove")
    if ns.Picker and ns.Picker:IsOpen() then ns.Picker:Close() end
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.ClearSlot(slotIndex, setIndex)
    if InCombatLockdown() then return false end
    local c = Settings()
    local s = ClampInt(setIndex or ActiveSetIndex(), 1, SETS, 1)
    local index = ClampInt(slotIndex or selectedSlot, 1, c.count, 1)
    c.pages[s][index] = nil
    ns.MarkChanged("cluster.clear")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    if ns.Picker and ns.Picker:IsOpen() then OpenTargetPicker(nil) end
    return true
end

function Cluster.SwapSlots(slotA, slotB, setIndex)
    if InCombatLockdown() then return false end
    local c = Settings()
    local s = ClampInt(setIndex or ActiveSetIndex(), 1, SETS, 1)
    local a = ClampInt(slotA, 1, c.count, 0)
    local b = ClampInt(slotB, 1, c.count, 0)
    if a < 1 or b < 1 or a == b then return false end
    local page = c.pages[s]
    page[a], page[b] = page[b], page[a]
    ns.MarkChanged("cluster.swap")
    ns.Layout()
    ns.Refresh()
    selectedSlot = b
    swapSourceSlot = nil
    UpdateSelectionVisuals()
    if ns.Picker and ns.Picker:IsOpen() then OpenTargetPicker(nil) end
    return true
end

function Cluster.SetSlotIcon(slotIndex, icon, setIndex)
    if InCombatLockdown() then return false end
    local c = Settings()
    local s = ClampInt(setIndex or ActiveSetIndex(), 1, SETS, 1)
    local index = ClampInt(slotIndex or selectedSlot, 1, c.count, 1)
    local entry = c.pages[s][index]
    if type(entry) ~= "table" then return false end
    entry.customIcon = icon or nil
    ns.MarkChanged("cluster.icon")
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.SetUtilityIcon(utilKey, icon)
    if InCombatLockdown() then return false end
    if utilKey ~= "target" and utilKey ~= "stop" and utilKey ~= "set" then return false end
    local c = Settings()
    c.utilIcons[utilKey] = icon or nil
    ns.MarkChanged("cluster.utilIcon")
    ns.Refresh()
    UpdateSelectionVisuals()
    return true
end

function Cluster.SwitchSet(targetSet)
    if InCombatLockdown() then return false end
    local c = Settings()
    local nextSet = targetSet and ClampInt(targetSet, 1, SETS, 1) or (ActiveSetIndex() % SETS + 1)
    c.set = nextSet
    swapSourceSlot = nil
    ns.MarkChanged("cluster.set")
    ns.Layout()
    ns.Refresh()
    UpdateSelectionVisuals()
    if ns.Picker and ns.Picker:IsOpen() then OpenTargetPicker(nil) end
    return nextSet
end

function Cluster.AdjustArc(field, delta)
    if InCombatLockdown() then return false end
    local c = Settings()
    if field == "spread" then
        c.spread = ClampInt(c.spread + delta, 70, 145, DEFAULTS.spread)
    elseif field == "arcAngle" then
        c.arcAngle = ClampInt(c.arcAngle + delta, -35, 35, DEFAULTS.arcAngle)
    elseif field == "arcSweep" then
        c.arcSweep = ClampInt(c.arcSweep + delta, 65, 135, DEFAULTS.arcSweep)
    else
        return false
    end
    ns.MarkChanged("cluster." .. field)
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
    c.utilPositions = {}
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
    local current = ClampFloat(c.scales[index], 0.70, 1.50, 1.0)
    local updated = ClampFloat(math.floor((current + delta) * 20 + 0.5) / 20, 0.70, 1.50, 1.0)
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
    c.arcAngle = DEFAULTS.arcAngle
    c.arcSweep = DEFAULTS.arcSweep
    c.anchorX = DEFAULTS.anchorX
    c.anchorY = DEFAULTS.anchorY
    c.alpha = DEFAULTS.alpha
    c.gridSnap = DEFAULTS.gridSnap
    c.showLabels = DEFAULTS.showLabels
    c.positions = {}
    c.scales = {}
    c.utilPositions = {}
    c.utilIcons = {}
    c.showTarget = true
    c.showStop = true
    c.showSet = true
    selectedUtil = nil
    swapSourceSlot = nil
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
    selectedUtil = nil
    swapSourceSlot = nil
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
    OpenTargetPicker("spells")
    ns.Print(ns.T("Arc editor: tap a button to pick its spell or custom icon, drag buttons or Move Arc, then Save & Exit."))
end

function Cluster:ExitEditor()
    ns.clusterEditing = false
    ns.slotEditing = false
    selectedUtil = nil
    swapSourceSlot = nil
    if editBar then editBar:Hide() end
    if selectRing then selectRing:Hide() end
    if addGhost then addGhost:Hide() end
    if moveHandle then moveHandle:Hide() end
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

local function SnapCoord(v, snapOn)
    if snapOn then return math.floor(v / GRID_STEP + 0.5) * GRID_STEP end
    return math.floor(v + 0.5)
end

local function BuildMicroButton(name, template, utilKey)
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

    button.GetCurrentIcon = function() return UtilCurrentIcon(utilKey) end
    button.HasCustomIcon = function() return Settings().utilIcons[utilKey] ~= nil end
    button.GetSlotTitle = function() return UtilDisplayName(utilKey) end
    button.SetCustomIcon = function(_, icon) Cluster.SetUtilityIcon(utilKey, icon) end

    button:SetMovable(true)
    button:SetClampedToScreen(true)
    button:RegisterForDrag("LeftButton")
    button:HookScript("OnDragStart", function(self)
        if not ns.clusterEditing or InCombatLockdown() then return end
        self.utilMoving = true
        SelectUtil(utilKey, false)
        self:StartMoving()
    end)
    button:HookScript("OnDragStop", function(self)
        if not self.utilMoving then return end
        self.utilMoving = nil
        self:StopMovingOrSizing()
        local cx, cy = self:GetCenter()
        local W, H = UIParent:GetWidth(), UIParent:GetHeight()
        if cx and cy and W and H then
            local insetX = ns.SafeInsetX and ns.SafeInsetX() or 0
            local insetY = ns.SafeInsetBottom and ns.SafeInsetBottom() or 0
            local half = (self:GetWidth() or 42) * 0.5
            cx = ns.Clamp(cx, insetX + half + 6, W - insetX - half - 6)
            cy = ns.Clamp(cy, insetY + half + 6, H - half - 12)
            local c = Settings()
            c.utilPositions[utilKey] = { x = SnapCoord(cx - W, c.gridSnap), y = SnapCoord(cy, c.gridSnap) }
            ns.MarkChanged("cluster.utilMove")
            ns.Layout()
            UpdateSelectionVisuals()
        end
    end)
    button:HookScript("PostClick", function(_, _, down)
        if down or not ns.clusterEditing or InCombatLockdown() then return end
        SelectUtil(utilKey, true)
    end)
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

local function AttachSlotBadge(button, index)
    local badge = ns.Label(button, "GameFontHighlightSmall", "")
    badge:SetPoint("TOP", button, "BOTTOM", 0, -2)
    badge:SetShadowOffset(1, -1)
    badge:Hide()
    button.slotBadge = badge
    button.slotIndex = index
end

local function AttachDragging(button, index)
    button:SetMovable(true)
    button:SetClampedToScreen(true)
    button:RegisterForDrag("LeftButton")
    button:HookScript("OnDragStart", function(self)
        if not ns.clusterEditing or InCombatLockdown() then return end
        self.swiped = true
        self.clusterMoving = true
        swapSourceSlot = nil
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
            local c = Settings()
            c.positions[index] = {
                x = SnapCoord(cx - W, c.gridSnap),
                y = SnapCoord(cy, c.gridSnap),
            }
            ns.MarkChanged("cluster.move")
            ns.Layout()
            UpdateSelectionVisuals()
        end
    end)
    button.OnEditTap = function()
        if not ns.clusterEditing or InCombatLockdown() then return end
        if swapSourceSlot and swapSourceSlot ~= index then
            Cluster.SwapSlots(swapSourceSlot, index)
            return
        end
        swapSourceSlot = nil
        SelectSlot(index, true)
    end
    button.OnAssigned = function()
        UpdateSelectionVisuals()
        if ns.clusterEditing and ns.Refresh then Cluster:Refresh() end
    end
    button.GetSlotTitle = function(self)
        local entry = self:GetEntry()
        if entry then
            return "#" .. index .. " " .. (ns.EntryName(entry) or "")
        end
        return "#" .. index .. " (" .. ns.T("Empty") .. ")"
    end
end

local function BuildEditBar()
    editBar = CreateFrame("Frame", "WolkaraMobileClusterEditBar", UIParent)
    editBar:SetFrameStrata("FULLSCREEN_DIALOG")
    editBar:SetSize(748, 86)
    editBar:SetPoint("TOP", UIParent, "TOP", 0, -10)
    editBar:EnableMouse(true)
    ns.Box(editBar, "BACKGROUND", 0.06, 0.05, 0.04, 0.95)
    if ns.Skin and ns.Skin.Surface then ns.Skin.Surface(editBar, "panel", 2) end

    local function AddTool(rowY, x, text, width, onClick, r, g, b)
        local btn = ns.UIButton(editBar, text, width, 32, onClick)
        btn:SetPoint("TOPLEFT", editBar, "TOPLEFT", x, rowY)
        if btn.text and btn.text.SetFontObject then btn.text:SetFontObject("GameFontHighlightSmall") end
        if r then btn.back:SetVertexColor(r, g, b, 0.95) end
        return btn, x + width + 5
    end

    -- Row 1: Selected specific button preview + spell/icon/swap/size/clear/add/remove
    local row1Y = -8
    local x1 = 10
    local previewHolder = CreateFrame("Frame", nil, editBar)
    previewHolder:SetSize(30, 30)
    previewHolder:SetPoint("TOPLEFT", editBar, "TOPLEFT", x1, row1Y - 1)
    ns.Disc(previewHolder, "BACKGROUND", 0.79, 0.64, 0.36, 0.95, 2)
    editPreviewIcon = previewHolder:CreateTexture(nil, "ARTWORK")
    editPreviewIcon:SetAllPoints()
    editPreviewIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    ns.Circle(previewHolder, editPreviewIcon)
    x1 = x1 + 36

    editSlotLabel = ns.Label(editBar, "GameFontHighlightSmall", "#1 Empty 100%")
    editSlotLabel:SetPoint("TOPLEFT", editBar, "TOPLEFT", x1, row1Y - 9)
    editSlotLabel:SetWidth(128)
    editSlotLabel:SetJustifyH("LEFT")
    x1 = x1 + 132

    _, x1 = AddTool(row1Y, x1, ns.T("Spell"), 62, function()
        if selectedUtil then selectedUtil = nil end
        OpenTargetPicker("spells")
    end)

    _, x1 = AddTool(row1Y, x1, ns.T("Icon"), 56, function()
        OpenTargetPicker("icons")
    end, 0.56, 0.42, 0.14)

    editSwapBtn, x1 = AddTool(row1Y, x1, ns.T("Swap"), 56, function()
        if selectedUtil then return end
        if swapSourceSlot == selectedSlot then
            swapSourceSlot = nil
        else
            swapSourceSlot = selectedSlot
            ns.Print(ns.T("Tap another button in the arc to swap with #") .. selectedSlot .. ".")
        end
        UpdateSelectionVisuals()
    end)

    _, x1 = AddTool(row1Y, x1, "S-", 32, function()
        if not selectedUtil then Cluster.ResizeSlot(selectedSlot, -0.10) end
    end)
    _, x1 = AddTool(row1Y, x1, "S+", 32, function()
        if not selectedUtil then Cluster.ResizeSlot(selectedSlot, 0.10) end
    end)

    _, x1 = AddTool(row1Y, x1, ns.T("Clear"), 56, function()
        if selectedUtil then
            Cluster.SetUtilityIcon(selectedUtil, nil)
        else
            Cluster.ClearSlot(selectedSlot)
        end
    end)

    editAddBtn, x1 = AddTool(row1Y, x1, "+ " .. ns.T("Add"), 68, function()
        local idx = Cluster.AddButton()
        if idx then SelectSlot(idx, "spells") end
    end, 0.2, 0.48, 0.25)

    editRemoveBtn, x1 = AddTool(row1Y, x1, "- " .. ns.T("Del"), 66, function()
        if not selectedUtil then Cluster.RemoveButton(selectedSlot) end
    end, 0.55, 0.16, 0.16)

    -- Row 2: Whole-Arc geometry (Set, Radius, Angle, Curve, Grid, Sync, Snap, Reset, Save & Exit)
    local row2Y = -46
    local x2 = 10

    editSetBtn, x2 = AddTool(row2Y, x2, "Set 1/3", 68, function()
        Cluster.SwitchSet()
    end)

    _, x2 = AddTool(row2Y, x2, "R-", 32, function() Cluster.AdjustArc("spread", -5) end)
    _, x2 = AddTool(row2Y, x2, "R+", 32, function() Cluster.AdjustArc("spread", 5) end)

    _, x2 = AddTool(row2Y, x2, "A-", 32, function() Cluster.AdjustArc("arcAngle", -5) end)
    _, x2 = AddTool(row2Y, x2, "A+", 32, function() Cluster.AdjustArc("arcAngle", 5) end)

    _, x2 = AddTool(row2Y, x2, "C-", 32, function() Cluster.AdjustArc("arcSweep", -5) end)
    _, x2 = AddTool(row2Y, x2, "C+", 32, function() Cluster.AdjustArc("arcSweep", 5) end)

    editGridBtn, x2 = AddTool(row2Y, x2, ns.T("Grid: On"), 72, function()
        local c = Settings()
        c.gridSnap = not c.gridSnap
        ns.MarkChanged("cluster.grid")
        UpdateSelectionVisuals()
    end)

    _, x2 = AddTool(row2Y, x2, ns.T("Sync"), 56, function()
        local added = Cluster.SyncFromActionBars(false)
        if added == 0 then added = Cluster.SyncFromActionBars(true) end
        ns.Print((ns.T("Synced %d button(s) from your action bar.")):format(added))
        UpdateSelectionVisuals()
    end)

    _, x2 = AddTool(row2Y, x2, ns.T("Snap arc"), 76, function() Cluster.SnapToArc() end)
    _, x2 = AddTool(row2Y, x2, ns.T("Reset"), 56, function() Cluster.ResetLayout() end)

    local done = ns.UIButton(editBar, ns.T("Save & Exit"), 104, 32, function() Cluster:ExitEditor() end)
    done:SetPoint("TOPRIGHT", editBar, "TOPRIGHT", -10, row2Y)
    if done.text and done.text.SetFontObject then done.text:SetFontObject("GameFontHighlightSmall") end
    done.back:SetVertexColor(0.2, 0.48, 0.25, 0.95)
    if ns.SaveOver then ns.SaveOver(done, function() Cluster:ExitEditor() end) end

    editBar:SetWidth(math.max(x1 + 8, x2 + 120, 748))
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
            AttachSlotBadge(button, index)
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

    targetButton = BuildMicroButton("WolkaraMobileClusterTarget", "SecureActionButtonTemplate", "target")
    targetButton:RegisterForClicks("AnyUp", "AnyDown")
    targetButton:SetAttribute("useOnKeyDown", true)
    targetButton:SetAttribute("type", "macro")
    targetButton:SetAttribute("macrotext", "/targetenemy")
    targetButton.icon:SetTexture(UtilCurrentIcon("target"))
    targetButton.icon:SetAlpha(0.85)
    targetButton.label:SetText("Tab")

    stopButton = BuildMicroButton("WolkaraMobileClusterStop", "SecureActionButtonTemplate", "stop")
    stopButton:RegisterForClicks("AnyUp", "AnyDown")
    stopButton:SetAttribute("useOnKeyDown", true)
    stopButton:SetAttribute("type", "macro")
    stopButton:SetAttribute("macrotext", "/stopcasting\n/cleartarget [dead]")
    stopButton.icon:SetTexture(UtilCurrentIcon("stop"))
    stopButton.icon:SetAlpha(0.85)
    stopButton.label:SetText("Esc")

    setButton = BuildMicroButton("WolkaraMobileClusterSetSwitch", "SecureHandlerClickTemplate", "set")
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
    setButton.icon:SetTexture(UtilCurrentIcon("set"))
    setButton.icon:SetAlpha(0.60)
    setButton:HookScript("OnClick", function(self)
        local active = tonumber(self:GetAttribute("set")) or 1
        self.label:SetText(active .. "/" .. SETS)
        if ns.db and type(ns.db.cluster) == "table" then ns.db.cluster.set = active end
        SetFeedback()
        UpdateSelectionVisuals()
    end)

    -- Draggable "Move Arc" pill shown in Edit Mode to reposition the entire arc cleanly.
    moveHandle = CreateFrame("Button", "WolkaraMobileClusterMoveHandle", root)
    moveHandle:SetFrameStrata("MEDIUM")
    moveHandle:SetSize(88, 24)
    moveHandle:SetMovable(true)
    moveHandle:SetClampedToScreen(true)
    moveHandle:RegisterForDrag("LeftButton")
    ns.Box(moveHandle, "BACKGROUND", 0.72, 0.54, 0.16, 0.92)
    moveHandle.text = ns.Label(moveHandle, "GameFontHighlightSmall", ns.T("Move Arc"))
    moveHandle.text:SetPoint("CENTER", 0, 0)
    moveHandle.text:SetTextColor(0.12, 0.08, 0.02)
    moveHandle:SetScript("OnDragStart", function(self)
        if not ns.clusterEditing or InCombatLockdown() then return end
        self.startX, self.startY = self:GetCenter()
        self.movingArc = true
        self:StartMoving()
    end)
    moveHandle:SetScript("OnDragStop", function(self)
        if not self.movingArc then return end
        self.movingArc = nil
        self:StopMovingOrSizing()
        local cx, cy = self:GetCenter()
        if cx and cy and self.startX and self.startY then
            local c = Settings()
            local dx = cx - self.startX
            local dy = cy - self.startY
            c.anchorX = ClampInt(SnapCoord(c.anchorX + dx, c.gridSnap), -420, 120, 0)
            c.anchorY = ClampInt(SnapCoord(c.anchorY + dy, c.gridSnap), -120, 260, 0)
            ns.MarkChanged("cluster.anchor")
            ns.Layout()
            UpdateSelectionVisuals()
        end
    end)
    moveHandle:Hide()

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
            if idx then SelectSlot(idx, "spells") end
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
        if moveHandle then moveHandle:Hide() end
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
                    x, y = Cluster.DefaultPoint(index, c.count, W, H, c.primarySize, c.skillSize, c.spread,
                        insetX, insetY, c.arcAngle, c.arcSweep, c.anchorX, c.anchorY)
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
                if button.slotBadge then button.slotBadge:Hide() end
                button:Hide()
            end
            ns.ApplyButton(button)
        end
        setHolders[s]:SetShown(s == c.set)
    end

    -- Place utility micro-buttons around the primary anchor (or at their custom dragged spots).
    local px, py = Cluster.DefaultPoint(1, c.count, W, H, c.primarySize, c.skillSize, c.spread,
        insetX, insetY, c.arcAngle, c.arcSweep, c.anchorX, c.anchorY)
    local small = math.floor(c.skillSize * 0.74 + 0.5)
    local microReach = math.floor(small * 0.25 + 0.5)

    local function PlaceUtil(button, utilKey, defaultX, defaultY, shown)
        local saved = c.utilPositions[utilKey]
        local ux = (type(saved) == "table" and tonumber(saved.x)) or defaultX
        local uy = (type(saved) == "table" and tonumber(saved.y)) or defaultY
        button:ClearAllPoints()
        button:SetSize(small, small)
        button:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", ux, uy)
        button:SetHitRectInsets(-microReach, -microReach, -microReach, -microReach)
        button:SetFrameLevel(root:GetFrameLevel() + 6)
        button:SetAlpha(alpha)
        button:SetShown(shown)
    end

    PlaceUtil(setButton, "set", -(insetX + small * 0.60 + 8) + c.anchorX, py + c.primarySize * 0.62 + small * 0.50 + 8, c.showSet)
    setButton:SetAttribute("set", c.set)
    setButton.label:SetText(c.set .. "/" .. SETS)

    PlaceUtil(targetButton, "target", px - c.primarySize * 0.65 - small * 0.55 - 8, insetY + small * 0.55 + 8 + c.anchorY, c.showTarget)
    PlaceUtil(stopButton, "stop", px - c.primarySize * 0.65 - small * 1.75 - 16, insetY + small * 0.55 + 8 + c.anchorY, c.showStop)

    local flashSize = (c.primarySize + c.skillSize * 3.5)
    flash:ClearAllPoints()
    flash:SetSize(flashSize, flashSize)
    flash:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", px, py)

    if moveHandle then
        if ns.clusterEditing then
            moveHandle:ClearAllPoints()
            moveHandle:SetPoint("CENTER", UIParent, "BOTTOMRIGHT", px, math.max(insetY + 14, py - c.primarySize * 0.5 - 18))
            moveHandle:Show()
        else
            moveHandle:Hide()
        end
    end

    if addGhost then
        if ns.clusterEditing and c.count < MAX_SLOTS then
            local gx, gy = Cluster.DefaultPoint(c.count + 1, c.count + 1, W, H, c.primarySize, c.skillSize, c.spread,
                insetX, insetY, c.arcAngle, c.arcSweep, c.anchorX, c.anchorY)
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
        editBar:SetScale(math.min(1, (W - 2 * insetX - 16) / editBar:GetWidth()))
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
            local entry = button:GetEntry()
            local emptyAlpha = (ns.editing or ns.slotEditing or ns.clusterEditing) and 0.95 or (alpha * 0.42)
            button:SetAlpha(entry and alpha or emptyAlpha)
            if button.removeBadge then
                button.removeBadge:SetShown(ns.clusterEditing and c.count > MIN_SLOTS)
            end
            if button.slotBadge then
                if ns.clusterEditing then
                    button.slotBadge:SetText("#" .. index)
                    button.slotBadge:Show()
                elseif c.showLabels and entry then
                    button.slotBadge:SetText(ShortName(ns.EntryName(entry), 10))
                    button.slotBadge:Show()
                else
                    button.slotBadge:Hide()
                end
            end
        end
    end
    if targetButton then
        targetButton.icon:SetTexture(UtilCurrentIcon("target"))
        targetButton.label:SetShown(c.utilIcons.target == nil)
    end
    if stopButton then
        stopButton.icon:SetTexture(UtilCurrentIcon("stop"))
        stopButton.label:SetShown(c.utilIcons.stop == nil)
    end
    if setButton then
        setButton.icon:SetTexture(UtilCurrentIcon("set"))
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
        selectedUtil = nil
        swapSourceSlot = nil
        if editBar then editBar:Hide() end
        if selectRing then selectRing:Hide() end
        if addGhost then addGhost:Hide() end
        if moveHandle then moveHandle:Hide() end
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
ns.On("PLAYER_ENTERING_WORLD", function()
    if not ns.db or InCombatLockdown() then return end
    local c = Settings()
    if not c.barsSynced and not HasAnyBoundSlot(c.pages[1]) then
        Cluster.SyncFromActionBars(false, 1)
    end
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
    elseif command == "clear" then
        Cluster.ClearSlot(number or selectedSlot)
        return
    elseif command == "sync" then
        local added = Cluster.SyncFromActionBars(value == "all")
        ns.Print((ns.T("Synced %d button(s) from your action bar.")):format(added))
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
    elseif command == "angle" and number then c.arcAngle = ClampInt(number, -35, 35, c.arcAngle)
    elseif command == "curve" and number then c.arcSweep = ClampInt(number, 65, 135, c.arcSweep)
    elseif command == "alpha" and number then c.alpha = ClampInt(number, 30, 100, c.alpha)
    elseif command == "set" and number then c.set = ClampInt(number, 1, SETS, c.set)
    else
        ns.Print("/mobile cluster edit | add | remove [slot] | clear [slot] | sync [all] | snap | reset | count 1-16 | spread 70-145 | angle -35..35 | curve 65-135 | set 1-3")
        return
    end
    ns.MarkChanged("cluster.slash")
    ns.Layout()
    ns.Refresh()
end
