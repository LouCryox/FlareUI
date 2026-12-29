-- Nameplates: work that stops while nothing needs it, and comes back when something does.
-- The whole module through its own claim / release events (fixtures/nameplate-claims.lua).
local T = assert(loadfile("tools/tests/fixtures/nameplate-claims.lua"))()
local NP = T.NP
local token = "nameplate1"
local plate = T.plate(token)
T.claim(token)
local p = assert(T.parts(plate), "the plate is claimed")
local base = p.tdb

-- Threat Glow: it pulses and is anchored only while a threat border shows
do
    local pulse = p.threatFx.pulse
    p.tdb = setmetatable({ threatGlow = true, targetBorder = true }, { __index = base })
    local red = { 1, 0, 0 }
    local function paint(threat)
        p.threatRGB, p.threatKey = threat and red or nil, threat and "aggro" or nil
        p.borderDirty = true
        NP.PaintBorder(p)
    end
    paint(true)
    assert(p.threatFx:IsShown() and pulse:IsPlaying(), "threat: the border pulses")
    paint(false)
    assert(not p.threatFx:IsShown() and not pulse:IsPlaying(), "threat gone: the pulse stops")
    local function anchored(f) return f:GetNumPoints() > 0 or f.allPoints ~= nil end
    assert(not anchored(p.threatFx), "hidden: the threat border keeps no anchors")
    paint(true)
    assert(pulse:IsPlaying() and anchored(p.threatFx), "threat back: anchored and pulsing again")
    -- the plate let go while its glow pulsed: it stops too
    T.release(token)
    assert(not T.parts(plate) and not pulse:IsPlaying(), "released: the pulse stops")
    -- claimed again: the border is painted afresh, so the glow pulses again with threat on the new unit
    T.claim(token)
    p = assert(T.parts(plate))
    p.tdb = setmetatable({ threatGlow = true, targetBorder = true }, { __index = base })
    paint(true)
    assert(p.threatFx:IsShown() and pulse:IsPlaying(), "re-claimed: pulsing with threat")
    paint(false)
    p.tdb = base
end

-- Arrow Position Top: worked out only when that position is in use
do
    local asked, ArrowTop = 0, NP.ArrowTop
    NP.ArrowTop = function(...) asked = asked + 1 return ArrowTop(...) end
    local top = p.arrows.top
    p.tdb = setmetatable({ targetArrows = "npe", targetArrowSide = "both" }, { __index = base })
    NP.PlaceSides(p)
    assert(asked == 0 and top.unplaced, "Left and Right: no top arrow height worked out")
    p.targetShown = true
    NP.UpdateTargetLook(p)
    assert(asked == 0 and p.arrows.left:IsShown() and not top:IsShown(), "your target: the side arrows only")
    -- switched to Top: the next target look places it before it shows
    p.tdb = setmetatable({ targetArrows = "npe", targetArrowSide = "top" }, { __index = base })
    NP.UpdateTargetLook(p)
    assert(asked >= 1 and top:IsShown() and not top.unplaced and not p.arrows.left:IsShown(), "Top: placed, then shown")
    local _, rel, _, _, y = top:GetPoint()
    assert(rel == p.box and y == ArrowTop(p), "at the height the layout gives it")
    -- with Top in use every layout places it, as before
    asked = 0
    NP.PlaceSides(p)
    assert(asked == 1 and select(5, top:GetPoint()) == y)
    NP.ArrowTop = ArrowTop
    p.targetShown, p.tdb = nil, base
    NP.UpdateTargetLook(p)
end

-- Threat Percentage's placing is one shared function, not one made per colour update
do
    local made = 0
    local place = NP.PlaceThreatText
    NP.PlaceThreatText = function(...) made = made + 1 return place(...) end
    NP.UpdateThreatText(p, p.tdb)
    assert(made == 1, "UpdateThreatText places through NP.PlaceThreatText")
    NP.PlaceThreatText = place
end

-- Shared backdrops: repeated layouts reuse cached tables, and LayoutPulseBorder skips unchanged backdrops
do
    local tdb = setmetatable({
        border = "FlareUI-Thick", castBorder = "FlareUI-Frames",
        level = "box", threatPercent = "all", castIcon = true,
    }, { __index = base })
    -- mirror WoW's real BackdropTemplateMixin:GetBackdrop(), which returns a fresh copy every time
    local function copyBackdrop(self)
        if not self.backdropInfo then return nil end
        local copy = {}
        for k, v in pairs(self.backdropInfo) do copy[k] = v end
        return copy
    end
    p.border.GetBackdrop = copyBackdrop
    p.cast.Border.GetBackdrop = copyBackdrop

    p.tdb = tdb
    NP.Layout(p)
    NP.PaintImportantGlow(p.threatFx, { 1, 0, 0 })
    assert(p.cast.FlareUI_Divider and p.cast.FlareUI_Divider:IsShown(), "cast icon divider built and shown")
    assert(p.levelBorder.backdropInfo == p.border.backdropInfo, "level border shares plate border table")
    assert(p.threatBoxBorder.backdropInfo == p.border.backdropInfo, "threat box border shares plate border table")
    assert(p.threatFx.edge.backdropInfo == p.border.backdropInfo, "threat pulse border shares plate border table")
    assert(p.cast.FlareUI_Divider.backdropInfo == p.cast.Border.backdropInfo, "cast divider shares cast border table")
    assert(p.cast.important.edge.backdropInfo == p.cast.Border.backdropInfo, "important cast pulse shares cast border table")
    assert(p.threatFx.edge.addBlend == true and p.cast.important.edge.addBlend == true, "pulse edges have ADD blend marked")

    -- verify DividerSide reads edgeSize from the shared backdropInfo table
    local divider = p.cast.FlareUI_Divider
    divider.RightEdge = divider:CreateTexture()
    divider.TopLeftCorner = divider:CreateTexture()

    local parts = {
        p.border, p.levelBorder, p.threatBoxBorder,
        p.cast.Border, p.cast.FlareUI_Divider, p.cast.Backdrop,
        p.threatFx.edge, p.cast.important.edge,
    }
    local seen, builds, passed = {}, {}, {}
    for i, frame in ipairs(parts) do
        assert(type(frame.backdropInfo) == "table", "nameplate part " .. i .. " has a backdrop")
        seen[i], builds[i] = frame.backdropInfo, frame.backdropBuilds or 0
        local orig = frame.SetBackdrop
        frame.SetBackdrop = function(self, info)
            passed[i] = (passed[i] or 0) + 1
            assert(info == seen[i], "nameplate part " .. i .. " handed the exact same cached backdrop table")
            return orig(self, info)
        end
    end

    NP.Layout(p)
    for i, frame in ipairs(parts) do
        frame.SetBackdrop = nil
        assert(frame.backdropInfo == seen[i] and (frame.backdropBuilds or 0) == builds[i],
            "nameplate part " .. i .. " backdrop not rebuilt on repeated layout")
    end
    for i = 1, 6 do assert((passed[i] or 0) >= 1, "nameplate part " .. i .. " SetBackdrop exercised") end
    assert(passed[7] == nil and passed[8] == nil, "LayoutPulseBorder skips SetBackdrop when unchanged")
    assert(p.threatFx.edge.addBlend == true and p.cast.important.edge.addBlend == true,
        "LayoutPulseBorder keeps addBlend when unchanged")
    assert(divider.RightEdge:GetWidth() == divider.backdropInfo.edgeSize and not divider.TopLeftCorner:IsShown(),
        "DividerSide styles the right edge from the shared backdropInfo")

    -- border switched to None: pulse border moves to cached 1 px white line, clears addBlend once, then reuses it
    local noBorder = setmetatable({ border = "None" }, { __index = tdb })
    local prevBuilds = p.threatFx.edge.backdropBuilds or 0
    p.tdb = noBorder
    NP.Layout(p)
    local whiteInfo = T.ns.EdgeBackdropOf(NP.C.WHITE, 1)
    assert(p.threatFx.edge.backdropInfo == whiteInfo, "None border uses cached 1 px white backdrop")
    assert(p.threatFx.edge.backdropBuilds == prevBuilds + 1, "pulse border rebuilt once on border change")
    assert(p.threatFx.edge.addBlend == nil, "addBlend cleared when pulse backdrop changed")
    NP.PaintImportantGlow(p.threatFx, { 1, 0, 0 })
    assert(p.threatFx.edge.addBlend == true)

    local edgeCalls = 0
    local origEdgeSet = p.threatFx.edge.SetBackdrop
    p.threatFx.edge.SetBackdrop = function(self, info) edgeCalls = edgeCalls + 1 return origEdgeSet(self, info) end
    NP.Layout(p)
    p.threatFx.edge.SetBackdrop = nil
    assert(edgeCalls == 0 and p.threatFx.edge.backdropInfo == whiteInfo and p.threatFx.edge.addBlend == true,
        "repeated None layout keeps cached white pulse backdrop without rebuilding")

    p.border.GetBackdrop = nil
    p.cast.Border.GetBackdrop = nil
    p.tdb = base
    NP.Layout(p)
end
assert(#T.errors == 0, T.errors[1])
print("PASS: nameplate threat pulse sleeps with no threat border, the top arrow is placed only for Top, shared backdrops reused")
