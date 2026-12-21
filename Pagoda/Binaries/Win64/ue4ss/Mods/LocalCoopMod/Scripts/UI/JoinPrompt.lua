-- Dive Bar drop-in prompt: how Player 2 joins, hold progress, and connection status.

local UObjectUtils = require("Utils.UObjectUtils")
local SessionManager = require("Core.SessionManager")
local ViewportController = require("Camera.ViewportController")
local InputRouting = require("Input.InputRouting")
local UITheme = require("UI.UITheme")
local GameUI = require("UI.GameUI")

local JoinPrompt = {}

local INK    = { R = 0.016, G = 0.008, B = 0.030, A = 0.90 }
local PINK   = UITheme.Colors.Magenta
local YELLOW = UITheme.Colors.Gold
local CYAN   = UITheme.Colors.Cyan
local WHITE  = UITheme.Colors.TextPrimary
local MUTED  = { R = 0.80, G = 0.76, B = 0.88, A = 0.72 }

local Config = {}
local HoldProgress = 0.0
local IsConnecting = false
local ConnectingStatus = "CONNECTING"
local ConnectedFlashUntil = 0.0
local LastVisualState = nil
local LastText = nil
local ShownAt = 0.0

local UI = { Visible = false }

function JoinPrompt.Init(config)
    Config = config or {}
    ViewportController.RegisterModWidget("JoinPrompt", function() return UI.Widget end)
end

function JoinPrompt.Destroy()
    if UObjectUtils.IsValid(UI.Widget) then
        pcall(function() UI.Widget:RemoveFromParent() end)
    end
    UI = { Visible = false }
    HoldProgress = 0.0
    IsConnecting = false
    ConnectedFlashUntil = 0.0
    LastVisualState = nil
    LastText = nil
end

function JoinPrompt.Hide()
    if UObjectUtils.IsValid(UI.Widget) and UI.Visible then
        pcall(function() UI.Widget:SetVisibility(2) end)
        UI.Visible = false
    end
end

function JoinPrompt.SetJoinProgress(frac)
    HoldProgress = math.max(0.0, math.min(1.0, tonumber(frac) or 0.0))
end

function JoinPrompt.ShowConnecting(statusText)
    IsConnecting = true
    ConnectedFlashUntil = 0.0
    ConnectingStatus = (type(statusText) == "string" and statusText ~= "")
        and statusText:gsub("%.+$", ""):upper()
        or "CONNECTING"
    JoinPrompt.Tick(os.clock())
end

function JoinPrompt.FinishConnecting(success)
    IsConnecting = false
    HoldProgress = 0.0
    if success then
        ConnectedFlashUntil = os.clock() + 1.4
        JoinPrompt.Tick(os.clock())
    else
        ConnectedFlashUntil = 0.0
        JoinPrompt.Hide()
    end
end

local function ShouldShow(now)
    local inGameplay, world = UObjectUtils.IsGameplayWorld()
    if not (inGameplay and UObjectUtils.IsValid(world)) then return false end
    local p1 = SessionManager.GetP1()
    if not UObjectUtils.IsLive(p1) then return false end
    if IsConnecting or now < ConnectedFlashUntil then return true, p1, world end

    local hudCfg = Config.HUD or {}
    if hudCfg.ShowDiveBarJoinPrompt == false then return false end
    if not UObjectUtils.IsInDiveBar(p1) then return false end
    if SessionManager.IsP2Active() then return false end
    if SessionManager.State.IsInCutscene or InputRouting.IsGamePaused() then return false end
    if InputRouting.IsAnyNativeMenuOpen() then return false end
    return true, p1, world
end

local function KeyCap(wt, cls, label)
    local cap = StaticConstructObject(cls.Border, wt)
    UITheme.StyleDiscoFrame(cap, { R = 1.0, G = 1.0, B = 1.0, A = 0.10 }, WHITE, 1.2, 3.0)
    cap:SetPadding({ Left = 6, Top = 1, Right = 6, Bottom = 1 })
    local t = GameUI.Text(wt, cls, label, 12, UITheme.Fonts.Primary, WHITE, 1)
    cap:SetContent(t)
    return cap
end

local function Glyph(wt, cls, h, texKey, fallback, padRight)
    local box, _, ok = GameUI.Image(wt, cls, texKey, 24, 24)
    local w = ok and box or KeyCap(wt, cls, fallback)
    local s = h:AddChildToHorizontalBox(w)
    pcall(function() s:SetVerticalAlignment(2); s:SetPadding({ Left = 0, Top = 0, Right = padRight or 4, Bottom = 0 }) end)
    return w
end

local function EnsureBuilt(ownerPC, world)
    if UObjectUtils.IsValid(UI.Widget) and UObjectUtils.Same(UI.OwnerPC, ownerPC) and UObjectUtils.Same(UI.World, world) then
        return true
    end
    JoinPrompt.Destroy()
    local cls = UITheme.GetUMGClasses()
    if not cls then return false end

    local hudCfg = Config.HUD or {}
    local ax = tonumber(hudCfg.JoinPromptAnchorX) or 0.022
    local ay = tonumber(hudCfg.JoinPromptAnchorY) or 0.952
    local family = GameUI.GetPadFamily(ownerPC)

    local ok, built = pcall(function()
        local uw = cls.WBL:Create(world, cls.Widget, ownerPC)
        if not (UObjectUtils.IsValid(uw) and UObjectUtils.IsValid(uw.WidgetTree)) then return false end
        local wt = uw.WidgetTree
        local root = StaticConstructObject(cls.Canvas, wt)
        wt.RootWidget = root

        local outer = StaticConstructObject(cls.HBox, wt)
        local cSlot = root:AddChildToCanvas(outer)
        cSlot:SetAnchors({ Minimum = { X = ax, Y = ay }, Maximum = { X = ax, Y = ay } })
        pcall(function() cSlot:SetAlignment({ X = 0.0, Y = 1.0 }) end)
        pcall(function() cSlot:SetAutoSize(true) end)
        pcall(function() outer:SetRenderTransformPivot({ X = 0.0, Y = 1.0 }) end)

        -- Pink "P2" slab, as on the game's own player tags.
        local slab = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(slab, PINK)
        slab:SetPadding({ Left = 10, Top = 4, Right = 10, Bottom = 4 })
        UITheme.ApplyNativeSkew(slab, -8.0)
        local slabTxt = GameUI.Text(wt, cls, "P2", 22, UITheme.Fonts.Primary, INK, 1)
        slab:SetContent(slabTxt)
        local slS = outer:AddChildToHorizontalBox(slab)
        pcall(function() slS:SetVerticalAlignment(0) end)

        local card = StaticConstructObject(cls.Border, wt)
        UITheme.StyleDiscoFrame(card, INK, nil, 0.0, 2.0)
        card:SetPadding({ Left = 12, Top = 5, Right = 14, Bottom = 6 })
        UITheme.ApplyNativeSkew(card, -8.0)
        local cdS = outer:AddChildToHorizontalBox(card)
        pcall(function() cdS:SetVerticalAlignment(0) end)

        local v = StaticConstructObject(cls.VBox, wt)
        card:SetContent(v)
        local title = GameUI.Text(wt, cls, "JOIN THE PARTY", 14, UITheme.Fonts.Primary, YELLOW)
        GameUI.SetLetterSpacing(title, 40)
        v:AddChildToVerticalBox(title)

        local row = StaticConstructObject(cls.HBox, wt)
        local rS = v:AddChildToVerticalBox(row)
        pcall(function() rS:SetPadding({ Left = 0, Top = 3, Right = 0, Bottom = 0 }) end)
        local l3Key, l3Txt = GameUI.GetGlyph("L3", family)
        local r3Key, r3Txt = GameUI.GetGlyph("R3", family)
        Glyph(wt, cls, row, l3Key, l3Txt, 2)
        local plus = GameUI.Text(wt, cls, "+", 12, UITheme.Fonts.Primary, MUTED)
        local plS = row:AddChildToHorizontalBox(plus)
        pcall(function() plS:SetVerticalAlignment(2); plS:SetPadding({ Left = 0, Top = 0, Right = 2, Bottom = 0 }) end)
        Glyph(wt, cls, row, r3Key, r3Txt, 6)
        local holdTxt = GameUI.Text(wt, cls, "HOLD", 12, UITheme.Fonts.Secondary, WHITE)
        local hS = row:AddChildToHorizontalBox(holdTxt)
        pcall(function() hS:SetVerticalAlignment(2); hS:SetPadding({ Left = 0, Top = 0, Right = 12, Bottom = 0 }) end)
        local kc = KeyCap(wt, cls, "F6")
        local kS = row:AddChildToHorizontalBox(kc)
        pcall(function() kS:SetVerticalAlignment(2); kS:SetPadding({ Left = 0, Top = 0, Right = 6, Bottom = 0 }) end)
        local kbTxt = GameUI.Text(wt, cls, "KEYBOARD", 12, UITheme.Fonts.Secondary, MUTED)
        local kbS = row:AddChildToHorizontalBox(kbTxt)
        pcall(function() kbS:SetVerticalAlignment(2) end)

        -- Hold progress strip
        local barBox = StaticConstructObject(cls.SizeBox, wt)
        pcall(function() barBox:SetHeightOverride(3.0) end)
        local bS = v:AddChildToVerticalBox(barBox)
        pcall(function() bS:SetPadding({ Left = 0, Top = 5, Right = 0, Bottom = 0 }) end)
        local track = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(track, { R = 1.0, G = 1.0, B = 1.0, A = 0.10 })
        track:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        barBox:AddChild(track)
        local bh = StaticConstructObject(cls.HBox, wt)
        track:SetContent(bh)
        local fill = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(fill, CYAN)
        fill:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        local fillSlot = bh:AddChildToHorizontalBox(fill)
        local empty = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(empty, UITheme.Colors.Transparent)
        empty:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        local emptySlot = bh:AddChildToHorizontalBox(empty)

        ViewportController.RehostingGuard = true
        uw:AddToViewport(45)
        ViewportController.RehostingGuard = false
        pcall(function() uw:SetVisibility(2) end)

        UI = {
            Widget = uw, OwnerPC = ownerPC, World = world, Outer = outer,
            Slab = slab, Title = title, Row = row, BarBox = barBox, Fill = fill,
            FillSlot = fillSlot, EmptySlot = emptySlot, Visible = false,
        }
        return true
    end)
    ViewportController.RehostingGuard = false
    return ok == true and built == true
end

local function SetBar(frac)
    frac = math.max(0.0, math.min(1.0, frac or 0.0))
    pcall(function() UI.FillSlot:SetSize({ Value = math.max(0.0001, frac), SizeRule = 1 }) end)
    pcall(function() UI.EmptySlot:SetSize({ Value = math.max(0.0001, 1.0 - frac), SizeRule = 1 }) end)
end

local function SetLook(state, title, titleColor, slabColor, showRow, barColor)
    if LastVisualState == state then return end
    LastVisualState = state
    LastText = title
    UITheme.SetText(UI.Title, title)
    UITheme.SetTextColor(UI.Title, titleColor)
    UITheme.SetFill(UI.Slab, slabColor)
    GameUI.Show(UI.Row, showRow)
    UITheme.SetFill(UI.Fill, barColor)
end

function JoinPrompt.Tick(now)
    now = now or os.clock()
    local show, p1, world = ShouldShow(now)
    if not show then
        HoldProgress = 0.0
        JoinPrompt.Hide()
        return
    end
    if not EnsureBuilt(p1, world) then return end

    if not UI.Visible then
        pcall(function() UI.Widget:SetVisibility(3) end)
        UI.Visible = true
        ShownAt = now
    end
    local intro = GameUI.EaseOutCubic((now - ShownAt) / 0.25)
    pcall(function()
        UI.Outer:SetRenderTranslation({ X = -24.0 * (1.0 - intro), Y = 0.0 })
    end)

    if now < ConnectedFlashUntil then
        SetLook("Connected", "PLAYER 2 IS IN", YELLOW, YELLOW, false, YELLOW)
        SetBar(1.0)
        local fade = math.min(1.0, (ConnectedFlashUntil - now) / 0.4)
        pcall(function() UI.Outer:SetRenderOpacity(fade) end)
    elseif IsConnecting then
        SetLook("Connecting", ConnectingStatus, CYAN, CYAN, false, CYAN)
        local text = ConnectingStatus .. string.rep(".", (math.floor(now * 4.0) % 3) + 1)
        if text ~= LastText then
            LastText = text
            UITheme.SetText(UI.Title, text)
        end
        SetBar(0.5 + 0.5 * math.sin(now * 5.0))
        pcall(function() UI.Outer:SetRenderOpacity(intro) end)
    elseif HoldProgress > 0.02 then
        SetLook("Hold", "KEEP HOLDING", CYAN, CYAN, true, CYAN)
        SetBar(HoldProgress)
        pcall(function() UI.Outer:SetRenderOpacity(1.0) end)
    else
        SetLook("Idle", "JOIN THE PARTY", YELLOW, PINK, true, CYAN)
        SetBar(0.0)
        pcall(function() UI.Outer:SetRenderOpacity(intro * (0.88 + 0.12 * (0.5 + 0.5 * math.sin(now * 3.0)))) end)
    end
end

return JoinPrompt
