-- Small widget kit built on the game's own UI art: controller glyphs, Cosmetics station tiles,
-- category and idol icons, and the UI sounds of the station menus. Every builder falls back to a
-- flat look when an asset is missing, so a game patch can never leave a blank widget.

local UObjectUtils = require("Utils.UObjectUtils")
local UITheme = require("UI.UITheme")

local GameUI = {}

local UI_ROOT = "/Game/Pagoda/UI/"
local GLYPH_ROOT = UI_ROOT .. "Foundation/Platform/Input/"

local function AssetPath(rel)
    local name = rel:match("([^/]+)$")
    return UI_ROOT .. rel .. "." .. name
end

local function GlyphPath(rel)
    local name = rel:match("([^/]+)$")
    return GLYPH_ROOT .. rel .. "." .. name
end

-- Registered into UITheme.NativeTextures so every module shares one cache.
local TEXTURES = {
    ItemBox         = AssetPath("Art/Cosmetics/itembox"),
    ItemBoxHover    = AssetPath("Art/Cosmetics/itembox_hover"),
    ItemBoxSelected = AssetPath("Art/Cosmetics/itembox_selected"),
    ItemBoxSpikes   = AssetPath("Art/Cosmetics/itembox_selectedSpikes"),
    CosCheck        = AssetPath("Art/Cosmetics/CheckMark"),
    IconJacket      = AssetPath("Art/Cosmetics/icon_jacket"),
    IconHair        = AssetPath("Art/Cosmetics/icon_hair"),
    IconShades      = AssetPath("Art/Cosmetics/icon_shades"),
    IconSticks      = AssetPath("Art/Cosmetics/icon_drumsticks"),
    IconBody        = AssetPath("Art/Cosmetics/icon_bodyType"),
    IconDance       = AssetPath("Art/Cosmetics/icon_danceMove"),
    IdolCharlie     = AssetPath("Art/SkillTree/icon_charlie"),
    IdolDancer      = AssetPath("Art/SkillTree/icon_dancer"),
    IdolDoll        = AssetPath("Art/SkillTree/icon_doll"),
    IdolProphet     = AssetPath("Art/SkillTree/icon_prophet"),
    IdolRebel       = AssetPath("Art/SkillTree/icon_rebel"),
    IdolShred       = AssetPath("Art/SkillTree/icon_shred"),
    LockIcon        = AssetPath("Art/General/T_UI_LockIcon_01"),
    ArrowLeft       = AssetPath("Art/General/icon_arrow_left"),
    ArrowRight      = AssetPath("Art/General/icon_arrow_right"),
    Swords          = AssetPath("Art/HUD/crossed-swords"),
    IconController  = AssetPath("Art/SettingMenu/icon_controller"),
    IconVideo       = AssetPath("Art/SettingMenu/icon_video"),
    OffscreenArrow  = AssetPath("Art/HUD/OffScreenIndicatorIcon"),
    OffscreenBg     = AssetPath("Art/HUD/OffScreenIndicatorIconBg"),
    HeartEmpty      = AssetPath("Art/HUD/Heart_empty"),
    HeartShatter    = AssetPath("Art/HUD/Heart_Shatter_1"),
    HalftoneBottom  = AssetPath("Art/Cosmetics/bg_halftoneBottom"),

    XB_A     = GlyphPath("GamepadXboxOne/Xbox_BtnA"),
    XB_B     = GlyphPath("GamepadXboxOne/Xbox_BtnB"),
    XB_X     = GlyphPath("GamepadXboxOne/Xbox_BtnX"),
    XB_Y     = GlyphPath("GamepadXboxOne/Xbox_BtnY"),
    XB_LB    = GlyphPath("GamepadXboxOne/xbox_LB"),
    XB_RB    = GlyphPath("GamepadXboxOne/xbox_RB"),
    XB_LT    = GlyphPath("GamepadXboxOne/xbox_LT"),
    XB_RT    = GlyphPath("GamepadXboxOne/xbox_RT"),
    XB_Menu  = GlyphPath("GamepadXboxOne/xbox_menu"),
    XB_View  = GlyphPath("GamepadXboxOne/Xbox_View"),
    XB_DPad  = GlyphPath("GamepadXboxOne/Xbox_Dpad"),
    XB_RS_LR = GlyphPath("GamepadXboxOne/Xbox_JoystickR_LeftRight"),
    XB_L3    = GlyphPath("GamepadXboxOne/Xbox_StickL_Press"),
    XB_R3    = GlyphPath("GamepadXboxOne/Xbox_StickR_Press"),
    PS_Cross    = GlyphPath("GamepadPlaystation/PS5_Cross"),
    PS_Circle   = GlyphPath("GamepadPlaystation/PS5_Circle"),
    PS_Square   = GlyphPath("GamepadPlaystation/PS5_Square"),
    PS_Triangle = GlyphPath("GamepadPlaystation/PS5_Triangle"),
    PS_L1       = GlyphPath("GamepadPlaystation/PS5_L1"),
    PS_R1       = GlyphPath("GamepadPlaystation/PS5_R1"),
    PS_L2       = GlyphPath("GamepadPlaystation/PS5_L2"),
    PS_R2       = GlyphPath("GamepadPlaystation/PS5_R2"),
    PS_Options  = GlyphPath("GamepadPlaystation/PS5_Options"),
    PS_Share    = GlyphPath("GamepadPlaystation/PS5_Share"),
    PS_L3       = GlyphPath("GamepadPlaystation/PS5_L3_Press"),
    PS_R3       = GlyphPath("GamepadPlaystation/PS5_R3_Press"),
    KB_E     = GlyphPath("KeyboardMouse/key_E_large"),
    KB_F     = GlyphPath("KeyboardMouse/key_f_large"),
    KB_1     = GlyphPath("KeyboardMouse/key_1_large"),
    KB_Space = GlyphPath("KeyboardMouse/key_spacebar_large"),
    KB_Esc   = GlyphPath("KeyboardMouse/PC_Esc"),
    KB_Enter = GlyphPath("KeyboardMouse/PC_Enter"),
}

for key, path in pairs(TEXTURES) do
    UITheme.NativeTextures[key] = UITheme.NativeTextures[key] or path
end

-- Logical actions to glyph keys per controller family. Text is the fallback when a glyph
-- texture is missing, in the face-button wording players already know.
local GLYPHS = {
    Xbox = {
        Confirm = { "XB_A", "A" },  Back = { "XB_B", "B" },  Alt = { "XB_X", "X" },  Context = { "XB_Y", "Y" },
        TabPrev = { "XB_LB", "LB" }, TabNext = { "XB_RB", "RB" },
        CatPrev = { "XB_LT", "LT" }, CatNext = { "XB_RT", "RT" },
        Menu = { "XB_Menu", "MENU" }, View = { "XB_View", "VIEW" },
        DPad = { "XB_DPad", "D-PAD" }, Rotate = { "XB_RS_LR", "RS" },
        L3 = { "XB_L3", "L3" }, R3 = { "XB_R3", "R3" },
    },
    PlayStation = {
        Confirm = { "PS_Cross", "X" }, Back = { "PS_Circle", "O" }, Alt = { "PS_Square", "[]" }, Context = { "PS_Triangle", "/\\" },
        TabPrev = { "PS_L1", "L1" }, TabNext = { "PS_R1", "R1" },
        CatPrev = { "PS_L2", "L2" }, CatNext = { "PS_R2", "R2" },
        Menu = { "PS_Options", "OPTIONS" }, View = { "PS_Share", "SHARE" },
        DPad = { "XB_DPad", "D-PAD" }, Rotate = { "XB_RS_LR", "RS" },
        L3 = { "PS_L3", "L3" }, R3 = { "PS_R3", "R3" },
    },
    Keyboard = {
        Confirm = { "KB_Enter", "ENTER" }, Back = { "KB_Esc", "ESC" }, Alt = { "KB_E", "E" }, Context = { "KB_F", "F" },
        Revive = { "KB_E", "E" }, Dance = { "KB_1", "1-4" }, Mash = { "KB_Space", "SPACE" },
    },
}
GLYPHS.Xbox.Dance = GLYPHS.Xbox.DPad
GLYPHS.PlayStation.Dance = GLYPHS.PlayStation.DPad
GLYPHS.Xbox.Mash = GLYPHS.Xbox.Confirm
GLYPHS.PlayStation.Mash = GLYPHS.PlayStation.Confirm

local Config = {}
local FamilyCache = {}

function GameUI.Init(config)
    Config = config or {}
end

function GameUI.GetTexture(key)
    if not key then return nil end
    return UITheme.GetNativeTexture(key)
end

-- Reads the pad family CommonInput reports for this player; Steam Input often presents every
-- pad as an Xbox pad, so "Xbox" is the default and the config can force a family.
function GameUI.GetPadFamily(pc)
    local forced = tostring(((Config.P2Menu or {}).ButtonPrompts) or "Auto")
    if forced == "Xbox" or forced == "PlayStation" then return forced end
    if not UObjectUtils.IsLive(pc) then return "Xbox" end

    local key = UObjectUtils.GetKey(pc) or "pc"
    local now = os.clock()
    local cached = FamilyCache[key]
    if cached and (now - cached.At) < 5.0 then return cached.Family end

    local family = "Xbox"
    pcall(function()
        local sbl = StaticFindObject("/Script/Engine.Default__SubsystemBlueprintLibrary")
        local cisCls = StaticFindObject("/Script/CommonInput.CommonInputSubsystem")
        if not (UObjectUtils.IsValid(sbl) and UObjectUtils.IsValid(cisCls)) then return end
        local sub = sbl:GetLocalPlayerSubsystem(pc, cisCls)
        if not UObjectUtils.IsValid(sub) then return end
        local name = sub:GetCurrentGamepadName():ToString():lower()
        if name:find("ps", 1, true) or name:find("play", 1, true) or name:find("dual", 1, true) then
            family = "PlayStation"
        end
    end)
    FamilyCache[key] = { At = now, Family = family }
    return family
end

function GameUI.GetGlyph(action, family)
    local set = GLYPHS[family or "Xbox"] or GLYPHS.Xbox
    local g = set[action] or GLYPHS.Xbox[action]
    if not g then return nil, tostring(action or "") end
    return g[1], g[2]
end

-- ============================================================================
-- BUILDERS
-- ============================================================================

function GameUI.Text(wt, cls, str, size, fontPath, color, justify)
    local t = StaticConstructObject(cls.Text, wt)
    UITheme.StyleText(t, size or 12, fontPath or UITheme.Fonts.Secondary, color or UITheme.Colors.TextPrimary, false, justify)
    UITheme.SetText(t, str or "")
    return t
end

-- Single-line text that ends in an ellipsis instead of spilling past its slot.
function GameUI.Ellipsize(txt)
    if not UObjectUtils.IsValid(txt) then return end
    pcall(function() txt:SetTextOverflowPolicy(1) end)
end

function GameUI.SetLetterSpacing(txt, spacing)
    if not UObjectUtils.IsValid(txt) then return end
    pcall(function()
        txt.Font.LetterSpacing = spacing or 0
        txt:SetFont(txt.Font)
    end)
end

function GameUI.Plate(wt, cls, color, shearX)
    local b = StaticConstructObject(cls.Border, wt)
    UITheme.SetFill(b, color or UITheme.Colors.SurfaceCard)
    b:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    if shearX and shearX ~= 0 then UITheme.ApplyNativeSkew(b, shearX) end
    return b
end

function GameUI.Image(wt, cls, texKey, w, h, tint)
    local box = StaticConstructObject(cls.SizeBox, wt)
    pcall(function()
        if w then box:SetWidthOverride(w) end
        if h then box:SetHeightOverride(h) end
    end)
    local img = StaticConstructObject(cls.Image, wt)
    box:AddChild(img)
    local ok = GameUI.SetImage(img, texKey, tint)
    if not ok then pcall(function() box:SetVisibility(1) end) end
    return box, img, ok
end

function GameUI.SetImage(img, texKey, tint)
    if not UObjectUtils.IsValid(img) then return false end
    local tex = GameUI.GetTexture(texKey)
    if not UObjectUtils.IsValid(tex) then return false end
    local ok = pcall(function() img:SetBrushFromTexture(tex, false) end)
    pcall(function() img:SetColorAndOpacity(tint or { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }) end)
    return ok == true
end

function GameUI.Tint(widget, color)
    if UObjectUtils.IsValid(widget) and color then
        pcall(function() widget:SetColorAndOpacity(color) end)
    end
end

function GameUI.Show(widget, visible, collapseWhenHidden)
    if not UObjectUtils.IsValid(widget) then return end
    local mode = visible and 3 or ((collapseWhenHidden == false) and 2 or 1)
    pcall(function() widget:SetVisibility(mode) end)
end

function GameUI.Spacer(wt, cls, box, weight, fixed)
    local sp = StaticConstructObject(cls.Border, wt)
    UITheme.SetFill(sp, UITheme.Colors.Transparent)
    sp:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    local s
    if box.AddChildToHorizontalBox then
        s = box:AddChildToHorizontalBox(sp)
    else
        s = box:AddChildToVerticalBox(sp)
    end
    pcall(function()
        if fixed then
            s:SetPadding({ Left = 0, Top = 0, Right = fixed, Bottom = 0 })
        else
            s:SetSize({ Value = weight or 1.0, SizeRule = 1 })
        end
    end)
    return sp
end

-- Glyph + label button prompt, as in the game's own action bars.
function GameUI.Prompt(wt, cls, size)
    local glyphPx = size or 26.0
    local h = StaticConstructObject(cls.HBox, wt)
    local gBox = StaticConstructObject(cls.SizeBox, wt)
    pcall(function() gBox:SetWidthOverride(glyphPx); gBox:SetHeightOverride(glyphPx) end)
    local gOv = StaticConstructObject(cls.Overlay, wt)
    gBox:AddChild(gOv)
    local gImg = StaticConstructObject(cls.Image, wt)
    local giS = gOv:AddChildToOverlay(gImg)
    pcall(function() giS:SetHorizontalAlignment(0); giS:SetVerticalAlignment(0) end)
    local gTxt = GameUI.Text(wt, cls, "", math.floor(glyphPx * 0.46), UITheme.Fonts.Secondary, UITheme.Colors.TextPrimary, 1)
    local gtS = gOv:AddChildToOverlay(gTxt)
    pcall(function() gtS:SetHorizontalAlignment(2); gtS:SetVerticalAlignment(2) end)
    local gs = h:AddChildToHorizontalBox(gBox)
    pcall(function() gs:SetVerticalAlignment(2); gs:SetPadding({ Left = 0, Top = 0, Right = 6, Bottom = 0 }) end)

    local label = GameUI.Text(wt, cls, "", math.floor(glyphPx * 0.54), UITheme.Fonts.Secondary, UITheme.Colors.TextPrimary)
    local ls = h:AddChildToHorizontalBox(label)
    pcall(function() ls:SetVerticalAlignment(2) end)
    return { Box = h, GlyphBox = gBox, Glyph = gImg, GlyphText = gTxt, Label = label, Key = nil }
end

function GameUI.SetPrompt(p, action, family, label, dim)
    if not p then return end
    if not action then
        GameUI.Show(p.Box, false)
        return
    end
    GameUI.Show(p.Box, true)
    local texKey, fallback = GameUI.GetGlyph(action, family)
    local glyphKey = tostring(texKey) .. "|" .. tostring(fallback)
    if p.Key ~= glyphKey then
        p.Key = glyphKey
        if GameUI.SetImage(p.Glyph, texKey) then
            GameUI.Show(p.Glyph, true)
            UITheme.SetText(p.GlyphText, "")
        else
            GameUI.Show(p.Glyph, false)
            UITheme.SetText(p.GlyphText, fallback)
        end
    end
    UITheme.SetText(p.Label, label or "")
    UITheme.SetTextColor(p.Label, dim and UITheme.Colors.TextMuted or UITheme.Colors.TextPrimary)
    pcall(function() p.Box:SetRenderOpacity(dim and 0.55 or 1.0) end)
end

-- ============================================================================
-- EASING
-- ============================================================================

function GameUI.EaseOutCubic(t)
    t = math.max(0.0, math.min(1.0, t))
    local u = 1.0 - t
    return 1.0 - u * u * u
end

function GameUI.EaseOutBack(t)
    t = math.max(0.0, math.min(1.0, t))
    local c1, c3 = 1.70158, 2.70158
    local u = t - 1.0
    return 1.0 + c3 * u * u * u + c1 * u * u
end

return GameUI
