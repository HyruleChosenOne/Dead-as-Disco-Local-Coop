-- Top-center toast for co-op status changes, styled like the game's own announcement bands.

local UObjectUtils = require("Utils.UObjectUtils")
local Logger = require("Utils.Logger")
local SessionManager = require("Core.SessionManager")
local ViewportController = require("Camera.ViewportController")
local InputRouting = require("Input.InputRouting")
local UITheme = require("UI.UITheme")
local GameUI = require("UI.GameUI")

local Notifications = {}

local INK   = { R = 0.016, G = 0.008, B = 0.030, A = 0.92 }
local WHITE = UITheme.Colors.TextPrimary
local IN_TIME, OUT_TIME = 0.20, 0.28

local Config = {}
local IsP2MenuOpenFn = nil
local UI = { Visible = false }
local ShowAt, HideAt = 0.0, 0.0

local SEVERITY = {
    Success = { Label = "CO-OP",  Accent = UITheme.Colors.Gold },
    Info    = { Label = "CO-OP",  Accent = UITheme.Colors.Cyan },
    Warning = { Label = "NOTICE", Accent = UITheme.Colors.Amber },
    Error   = { Label = "ALERT",  Accent = UITheme.Colors.Crimson },
}

function Notifications.Init(config, callbacks)
    Config = config or {}
    if callbacks and type(callbacks.IsP2MenuOpen) == "function" then
        IsP2MenuOpenFn = callbacks.IsP2MenuOpen
    end
    ViewportController.RegisterModWidget("Notifications", function() return UI.Widget end)
end

function Notifications.Destroy()
    if UObjectUtils.IsValid(UI.Widget) then
        pcall(function() UI.Widget:RemoveFromParent() end)
    end
    UI = { Visible = false }
end

local function EnsureBuilt(ownerPC)
    local inGameplay, world = UObjectUtils.IsGameplayWorld()
    if not (inGameplay and UObjectUtils.IsValid(world) and UObjectUtils.IsLive(ownerPC)) then return false end
    if UObjectUtils.IsValid(UI.Widget) and UObjectUtils.Same(UI.OwnerPC, ownerPC) and UObjectUtils.Same(UI.World, world) then
        return true
    end

    Notifications.Destroy()
    local cls = UITheme.GetUMGClasses()
    if not cls then return false end

    local ok, built = pcall(function()
        local uw = cls.WBL:Create(world, cls.Widget, ownerPC)
        if not (UObjectUtils.IsValid(uw) and UObjectUtils.IsValid(uw.WidgetTree)) then return false end
        local wt = uw.WidgetTree
        local root = StaticConstructObject(cls.Canvas, wt)
        wt.RootWidget = root

        local band = StaticConstructObject(cls.HBox, wt)
        local slot = root:AddChildToCanvas(band)
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.04 }, Maximum = { X = 0.5, Y = 0.04 } })
        pcall(function() slot:SetAlignment({ X = 0.5, Y = 0.0 }) end)
        pcall(function() slot:SetAutoSize(true) end)

        local tag = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(tag, UITheme.Colors.Cyan)
        tag:SetPadding({ Left = 10, Top = 5, Right = 10, Bottom = 5 })
        UITheme.ApplyNativeSkew(tag, -8.0)
        local tagTxt = GameUI.Text(wt, cls, "CO-OP", 13, UITheme.Fonts.Primary, INK, 1)
        GameUI.SetLetterSpacing(tagTxt, 50)
        tag:SetContent(tagTxt)
        local tS = band:AddChildToHorizontalBox(tag)
        pcall(function() tS:SetVerticalAlignment(0) end)

        local body = StaticConstructObject(cls.Border, wt)
        UITheme.StyleDiscoFrame(body, INK, nil, 0.0, 2.0)
        body:SetPadding({ Left = 14, Top = 5, Right = 18, Bottom = 5 })
        UITheme.ApplyNativeSkew(body, -8.0)
        local msg = GameUI.Text(wt, cls, "", 14, UITheme.Fonts.Secondary, WHITE)
        body:SetContent(msg)
        local bS = band:AddChildToHorizontalBox(body)
        pcall(function() bS:SetVerticalAlignment(0) end)

        ViewportController.RehostingGuard = true
        uw:AddToViewport(9960)
        ViewportController.RehostingGuard = false
        pcall(function() uw:SetVisibility(2) end)

        UI = { Widget = uw, OwnerPC = ownerPC, World = world, Band = band, Tag = tag, TagText = tagTxt, Msg = msg, Visible = false }
        return true
    end)
    ViewportController.RehostingGuard = false
    return ok and built
end

function Notifications.Show(message, severity)
    local msg = tostring(message or "")
    Logger.Info("Toast", "%s", msg)
    local nCfg = Config.Notifications or {}
    if nCfg.Enabled == false then return end

    local p1 = SessionManager.GetP1()
    if not p1 or SessionManager.State.IsInCutscene then return end

    if nCfg.SuppressDuringCombat ~= false then
        local inDiveBar = UObjectUtils.IsInDiveBar(p1)
        local inP2Menu = IsP2MenuOpenFn and IsP2MenuOpenFn() or false
        local inNativeMenu = InputRouting.IsAnyNativeMenuOpen()
        if not inDiveBar and not inP2Menu and not inNativeMenu and severity ~= "Error" then
            return
        end
    end
    if not EnsureBuilt(p1) then return end

    local st = SEVERITY[severity] or SEVERITY.Info
    UITheme.SetFill(UI.Tag, st.Accent)
    UITheme.SetText(UI.TagText, st.Label)
    UITheme.SetText(UI.Msg, UITheme.Truncate(msg:upper(), 64))

    local now = os.clock()
    if not UI.Visible then ShowAt = now end
    pcall(function() UI.Widget:SetVisibility(3) end)
    UI.Visible = true
    HideAt = now + (tonumber(nCfg.Duration) or 2.6)
    Notifications.TickFrame()
end

function Notifications.Hide()
    if UObjectUtils.IsValid(UI.Widget) and UI.Visible then
        pcall(function() UI.Widget:SetVisibility(2) end)
    end
    UI.Visible = false
end

-- Slide down and fade in, hold, then fade out.
function Notifications.TickFrame()
    if not UI.Visible then return end
    local now = os.clock()
    if not UObjectUtils.IsValid(UI.Widget) or SessionManager.State.IsInCutscene or now >= HideAt then
        Notifications.Hide()
        return
    end
    local a = GameUI.EaseOutCubic((now - ShowAt) / IN_TIME)
    local out = math.min(1.0, math.max(0.0, (HideAt - now) / OUT_TIME))
    pcall(function()
        UI.Band:SetRenderTranslation({ X = 0.0, Y = -16.0 * (1.0 - a) })
        UI.Band:SetRenderOpacity(math.min(a, out))
    end)
end

function Notifications.Tick(now)
    if UI.Visible and (now or os.clock()) >= HideAt then Notifications.Hide() end
end

return Notifications
