-- The Interface mobile add-on's iPhone Action Cluster (addons/WolkaraRoue/ActionCluster.lua)
-- and widescreen phone layout detection (Language.lua), run outside the game.
--
-- Verifies:
--  1. Aspect-ratio layout detection picks "phone" on iPhone 17 Pro Max (956x440, 2.17:1),
--     "duo" on iPhone Duo (951x669, 1.42:1), and "standard" on 16:9 displays (1920x1080).
--  2. Safe-area insets apply on "phone" and stay 0 on "duo" / "standard".
--  3. ActionCluster defaults, range clamping, add/remove button slot shifting across all 3
--     sets (keeping spells, custom dragged positions, and per-slot scales synchronized),
--     resize, snap-to-arc, reset, and combat-lockdown refusal.
--  4. Curved arc geometry places every button (counts 1..16) without circle overlap and
--     inside the iPhone 17 Pro Max horizontal and bottom safe insets.
--
-- usage: luajit test_mobile_addon_cluster.lua <addons/WolkaraRoue>

local directory = assert(arg[1], "usage: luajit test_mobile_addon_cluster.lua <addons/WolkaraRoue>")

local uiWidth, uiHeight = 956, 440
local inCombat = false
local markedChanges = 0
local modules = {}
local ns = {}
ns.db = {}

function ns.Register(name, module) modules[name] = module; return module end
function ns.Clamp(value, low, high)
    if not value or value ~= value then return low end
    if value < low then return low elseif value > high then return high end
    return value
end
function ns.Print() end
function ns.On() end
function ns.Guard(_, fn, ...) return fn(...) end
function ns.MarkChanged() markedChanges = markedChanges + 1 end
function ns.Layout()
    for _, mod in pairs(modules) do
        if mod.Layout then mod:Layout() end
    end
end
function ns.Refresh()
    for _, mod in pairs(modules) do
        if mod.Refresh then mod:Refresh() end
    end
end
function ns.ApplyButton() end
function ns.RefreshButton() end
function ns.UpdateState() end
function ns.UpdateCooldown() end
function ns.SaveOver() end
ns.MAX_FREE, ns.MAX_SLOTS, ns.MAX_WHEELS = 12, 12, 4

local function Frame()
    local frame = { _w = 56, _h = 56, _shown = false, _attrs = {} }
    function frame:GetWidth() return self._w end
    function frame:GetHeight() return self._h end
    function frame:SetSize(w, h) self._w = w; self._h = h end
    function frame:SetWidth(w) self._w = w end
    function frame:SetHeight(h) self._h = h end
    function frame:GetFrameLevel() return 1 end
    function frame:Show() self._shown = true end
    function frame:Hide() self._shown = false end
    function frame:SetShown(v) self._shown = v and true or false end
    function frame:IsShown() return self._shown end
    function frame:SetAttribute(k, v) self._attrs[k] = v end
    function frame:GetAttribute(k) return self._attrs[k] end
    function frame:CreateTexture() return Frame() end
    function frame:CreateFontString() return Frame() end
    function frame:CreateAnimationGroup()
        local g = Frame()
        function g:CreateAnimation() return Frame() end
        return g
    end
    setmetatable(frame, { __index = function(_, key)
        if type(key) == "string" and key:match("^%u") then return function() end end
    end })
    return frame
end

function ns.Disc() return Frame() end
function ns.Box() return Frame() end
function ns.Label() return Frame() end
function ns.Circle() return true end
function ns.UIButton(_, text, w, h)
    local b = Frame()
    b:SetSize(w or 80, h or 32)
    b.back = Frame()
    b.text = Frame()
    return b
end
function ns.CreateActionButton(name, parent, size, getEntry, setEntry)
    local b = Frame()
    b:SetSize(size or 56, size or 56)
    b.GetEntry = function() return getEntry() end
    b.SetEntry = function(_, entry) setEntry(entry) end
    return b
end

CreateFrame = function() return Frame() end
UIParent = {
    GetWidth = function() return uiWidth end,
    GetHeight = function() return uiHeight end,
}
InCombatLockdown = function() return inCombat end
SlashCmdList = { WOLKARAMOBILE = function() end }
DEFAULT_CHAT_FRAME = { AddMessage = function() end }

assert(loadfile(directory .. "/Language.lua"))("WolkaraRoue", ns)
assert(loadfile(directory .. "/ActionCluster.lua"))("WolkaraRoue", ns)

-- 1. Aspect-ratio layout detection & safe insets.
ns.db = {}
uiWidth, uiHeight = 956, 440 -- iPhone 17 Pro Max landscape (2.17:1)
assert(ns.LayoutMode() == "phone", "iPhone 17 Pro Max viewport should auto-select phone layout")
assert(ns.PhoneLayout() == true and ns.DuoLayout() == false and ns.CompactLayout() == true)
assert(ns.SafeInsetX() > 40 and ns.SafeInsetBottom() > 15, "phone layout must reserve Dynamic Island and Home Indicator margins")

ns.db = {}
uiWidth, uiHeight = 951, 669 -- iPhone Duo (1.42:1)
assert(ns.LayoutMode() == "duo", "iPhone Duo viewport should auto-select duo layout")
assert(ns.DuoLayout() == true and ns.PhoneLayout() == false and ns.CompactLayout() == true)
assert(ns.SafeInsetX() == 0 and ns.SafeInsetBottom() == 0, "duo layout must keep zero slab safe insets")

ns.db = {}
uiWidth, uiHeight = 1920, 1080 -- 16:9 desktop (1.78:1)
assert(ns.LayoutMode() == "standard", "16:9 viewport should auto-select standard layout")
assert(ns.CompactLayout() == false)

-- Layout mode cycling: phone -> duo -> standard -> phone
ns.db = { layout = "phone" }
assert(ns.NextLayoutMode() == "duo")
assert(ns.NextLayoutMode() == "standard")
assert(ns.NextLayoutMode() == "phone")

-- 2. ActionCluster defaults, clamping, and Init.
uiWidth, uiHeight = 1100, 506 -- scaled iPhone 17 Pro Max UI coordinates
ns.db = { layout = "phone" }
ns.ActionCluster:Init()
local c = ns.ActionCluster.Settings()
assert(c.enabled == true and c.count == 5 and c.primarySize == 76 and c.skillSize == 56 and c.spread == 100 and c.alpha == 100)
assert(ns.ActionCluster:Enabled() == true, "ActionCluster should be active in phone layout")

-- Hand-edited out-of-range settings are clamped cleanly.
c.count, c.primarySize, c.skillSize, c.spread, c.alpha, c.set = 999, 10, 500, 10, 5, 9
c = ns.ActionCluster.Settings()
assert(c.count == 16 and c.primarySize == 56 and c.skillSize == 84 and c.spread == 70 and c.alpha == 30 and c.set == 3)

-- Reset back to defaults and test Add / Remove / Drag / Resize / Snap.
assert(ns.ActionCluster.ResetLayout() == true)
c = ns.ActionCluster.Settings()
assert(c.count == 5 and c.primarySize == 76 and c.skillSize == 56)

-- Populate spells across sets 1 and 2, plus custom position and scale on slots 2, 3, 4.
c.pages[1][1] = { kind = "spell", id = 101 }
c.pages[1][2] = { kind = "spell", id = 102 }
c.pages[1][3] = { kind = "spell", id = 103 }
c.pages[1][4] = { kind = "spell", id = 104 }
c.pages[2][3] = { kind = "spell", id = 203 }
c.pages[2][4] = { kind = "spell", id = 204 }
c.positions[3] = { x = -220, y = 180 }
c.positions[4] = { x = -180, y = 240 }
c.scales[4] = 1.25

-- Add a 6th button.
local added = ns.ActionCluster.AddButton()
assert(added == 6 and c.count == 6, "AddButton should increment count to 6")

-- Remove slot 3: slot 4 must shift cleanly into slot 3 across all sets, positions, and scales.
assert(ns.ActionCluster.RemoveButton(3) == true and c.count == 5)
assert(c.pages[1][2].id == 102 and c.pages[1][3].id == 104 and c.pages[1][4] == nil, "set 1 slots did not shift cleanly")
assert(c.pages[2][3].id == 204 and c.pages[2][4] == nil, "set 2 slots did not shift cleanly")
assert(c.positions[3].x == -180 and c.positions[4] == nil, "custom positions did not shift cleanly")
assert(math.abs(c.scales[3] - 1.25) < 0.001 and c.scales[4] == nil, "custom scales did not shift cleanly")

-- Resize slot 3 and snap back to arc.
assert(ns.ActionCluster.ResizeSlot(3, 0.10) == true)
assert(math.abs(c.scales[3] - 1.35) < 0.001)
assert(ns.ActionCluster.SnapToArc() == true)
assert(next(c.positions) == nil, "SnapToArc must clear custom dragged positions")

-- Add up to max (16) and refuse 17.
while c.count < 16 do assert(ns.ActionCluster.AddButton() ~= nil) end
assert(c.count == 16 and ns.ActionCluster.AddButton() == nil, "must cap at 16 buttons")

-- Remove down to min (1) and refuse 0.
while c.count > 1 do assert(ns.ActionCluster.RemoveButton(c.count) == true) end
assert(c.count == 1 and ns.ActionCluster.RemoveButton(1) == false, "must require at least 1 button")

-- Combat lockdown refuses structural mutations.
inCombat = true
assert(ns.ActionCluster.AddButton() == nil, "AddButton must refuse in combat")
assert(ns.ActionCluster.RemoveButton(1) == false, "RemoveButton must refuse in combat")
assert(ns.ActionCluster.SnapToArc() == false, "SnapToArc must refuse in combat")
inCombat = false

-- Disabled outside phone layout.
ns.db.layout = "duo"
assert(ns.ActionCluster:Enabled() == false, "ActionCluster must stay off in duo layout")
ns.db.layout = "phone"
assert(ns.ActionCluster:Enabled() == true)

-- 3. Geometry check: for every button count 1..16 on iPhone 17 Pro Max, no two buttons overlap
--    and all buttons stay inside the horizontal and bottom safe insets.
local insetX, insetY = ns.SafeInsetX(), ns.SafeInsetBottom()
for total = 1, 16 do
    local pts = {}
    for idx = 1, total do
        local x, y = ns.ActionCluster.DefaultPoint(idx, total, uiWidth, uiHeight, 76, 56, 100, insetX, insetY)
        local r = (idx == 1 and 76 or 56) * 0.5
        assert(x + r <= -insetX, ("slot %d/%d crossed right safe inset: x=%d r=%d insetX=%d"):format(idx, total, x, r, insetX))
        assert(y - r >= insetY, ("slot %d/%d crossed bottom safe inset: y=%d r=%d insetY=%d"):format(idx, total, y, r, insetY))
        pts[idx] = { x = x, y = y, r = r }
    end
    for i = 1, total do
        for j = i + 1, total do
            local dx = pts[i].x - pts[j].x
            local dy = pts[i].y - pts[j].y
            local dist = math.sqrt(dx * dx + dy * dy)
            local minDist = pts[i].r + pts[j].r + 2
            assert(dist >= minDist, ("overlap in count=%d between slots %d and %d: dist=%.1f < %.1f"):format(total, i, j, dist, minDist))
        end
    end
end

print("mobile add-on iPhone Action Cluster: layout auto-detection, safe insets, add/remove slot compaction across sets, resize/snap/combat guards, and non-overlapping 1..16 arc geometry: PASS")
