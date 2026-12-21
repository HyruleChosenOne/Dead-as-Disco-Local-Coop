-- Player 2's own menu, laid out like the game's Cosmetics station: tabs across the top, an icon
-- strip of categories, a paged grid (or a short paged list) and a details panel. Nothing scrolls;
-- long categories split into pages. Only Player 2's controller drives it, and P2's gameplay input
-- stays locked while it is open so P1 is never interrupted.

local UObjectUtils = require("Utils.UObjectUtils")
local Logger = require("Utils.Logger")
local Scheduler = require("Core.Scheduler")
local SessionManager = require("Core.SessionManager")
local CatalogService = require("State.CatalogService")
local ProfileStore = require("State.ProfileStore")
local PlayerStateIsolation = require("State.PlayerStateIsolation")
local CharacterApplier = require("Characters.CharacterApplier")
local ViewportController = require("Camera.ViewportController")
local VanillaHUD = require("UI.VanillaHUD")
local InputRouting = require("Input.InputRouting")
local UITheme = require("UI.UITheme")
local GameUI = require("UI.GameUI")

local P2Menu = {}

local Config = {}
local Callbacks = {}

local C = UITheme.Colors
local F = UITheme.Fonts

-- 960x540 maps 1:1 onto a split-screen half at 1080p and scales up in the shared view.
local DESIGN_W, DESIGN_H = 960.0, 540.0
local GRID_COLS, GRID_ROWS = 5, 3
local GRID_PAGE = GRID_COLS * GRID_ROWS
local LIST_ROWS = 7
local LIST_ROWS_TALL = 10
local MAX_STRIP = 7

local INK        = { R = 0.016, G = 0.008, B = 0.030, A = 0.95 }
local INK_BAND   = { R = 0.040, G = 0.020, B = 0.068, A = 0.98 }
local PLATE      = { R = 0.085, G = 0.044, B = 0.130, A = 0.96 }
local PLATE_SOFT = { R = 0.060, G = 0.030, B = 0.095, A = 0.90 }
local PINK       = C.Magenta
local YELLOW     = C.Gold
local WHITE      = C.TextPrimary
local MUTED      = { R = 0.78, G = 0.74, B = 0.86, A = 0.62 }
local ICON_DIM   = { R = 1.0, G = 1.0, B = 1.0, A = 0.55 }
local ICON_FULL  = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }

local TABS = {
    { Id = "style",    Label = "STYLE" },
    { Id = "skills",   Label = "SKILLS" },
    { Id = "dances",   Label = "DANCES" },
    { Id = "upgrades", Label = "UPGRADES" },
    { Id = "options",  Label = "OPTIONS" },
}
-- Mid-match the menu pauses the game and offers what is safe to change in a fight.
local MATCH_TABS = { style = true, skills = true, options = true }
local LEGACY_TAB_IDS = { "style", "skills", "dances", "upgrades", "options" }

local COSMETIC_CATS = {
    { Id = "jacket", Label = "JACKETS",    Short = "JACKET", Icon = "IconJacket", Slot = 2 },
    { Id = "hair",   Label = "HAIR",       Short = "HAIR",   Icon = "IconHair",   Slot = 5 },
    { Id = "shades", Label = "SHADES",     Short = "SHADES", Icon = "IconShades", Slot = 3 },
    { Id = "sticks", Label = "DRUMSTICKS", Short = "STICKS", Icon = "IconSticks", Slot = 4 },
    { Id = "body",   Label = "BODY TYPE",  Short = "BODY",   Icon = "IconBody",   Slot = 1 },
}

local IDOL_ICONS = {
    Charlie = "IdolCharlie", Dancer = "IdolDancer", Doll = "IdolDoll",
    Prophet = "IdolProphet", Rebel = "IdolRebel", Shred = "IdolShred",
}

local DANCE_DIRS = { "UP", "RIGHT", "DOWN", "LEFT" }

local State = {
    IsOpen = false,
    IsClosing = false,
    MatchMode = false,
    PausedGameForMenu = false,
    PausedSongComps = {},
    OpenedAt = 0.0,
    LastActivateAt = 0.0,
    TabId = "style",
    CatIndex = { style = 3, skills = 1, dances = 1, upgrades = 1, options = 1 },
    Strip = {},
    Category = nil,
    Items = {},
    Cursor = 1,
    Context = nil,
    ConfirmIndex = nil,
    ConfirmUntil = 0.0,
    Family = "Xbox",
    -- animation clocks
    OpenAnim = 0.0,
    ContentAnimAt = -10.0,
    ContentDir = 1,
    PopAt = -10.0,
    PopKey = nil,
    FlashAt = -10.0,
    FlashIndex = nil,
}

local UI = {}

local PrevInputs = {}
local HoldNextRepeat = {}
local CachedKeyStructs = {}
local IconWarmupQueued = false

local function GetKeyStruct(kn)
    local ks = CachedKeyStructs[kn]
    if not ks then
        ks = { KeyName = FName(kn) }
        CachedKeyStructs[kn] = ks
    end
    return ks
end

local function MenuCfg() return Config.P2Menu or {} end
local function AudioOn() return MenuCfg().EnableMenuAudio ~= false end
local function Sound(kind) UITheme.PlayUISound(kind, AudioOn()) end

local function Pretty(token)
    local s = tostring(token or ""):gsub("_", " ")
    return s
end

function P2Menu.Init(config, callbacks)
    Config = config or {}
    Callbacks = callbacks or {}
    GameUI.Init(Config)
    ViewportController.RegisterModWidget("P2Menu", function() return UI.Widget end)
end

function P2Menu.IsOpen()
    return State.IsOpen == true
end

function P2Menu.IsPausedByP2Menu()
    return State.IsOpen == true and State.PausedGameForMenu == true
end

-- ============================================================================
-- DATA MODEL
-- ============================================================================

local function TabAllowed(tabId)
    return (not State.MatchMode) or MATCH_TABS[tabId] == true
end

local function TabIndexOf(tabId)
    for i, t in ipairs(TABS) do
        if t.Id == tabId then return i end
    end
    return 1
end

local function BuildStrip(tabId)
    local p2 = ProfileStore.GetP2()
    local strip = {}
    if tabId == "style" then
        strip[#strip + 1] = { Id = "character", Label = "CHARACTER", Short = "CHARACTER", Icon = "IdolCharlie", Layout = "list" }
        if not State.MatchMode then
            strip[#strip + 1] = { Id = "outfits", Label = "OUTFITS", Short = "OUTFITS", Text = "SETS", Layout = "list" }
            for _, cat in ipairs(COSMETIC_CATS) do
                strip[#strip + 1] = { Id = cat.Id, Label = cat.Label, Short = cat.Short, Icon = cat.Icon, Layout = "grid", Slot = cat.Slot }
            end
        end
    elseif tabId == "skills" then
        for s = 0, 3 do
            strip[#strip + 1] = {
                Id = "atk" .. (s + 1), Label = "ATTACK SLOT " .. (s + 1), Short = "SLOT " .. (s + 1),
                IconDef = p2.BossAbilitySlots and p2.BossAbilitySlots[s] or nil, Text = tostring(s + 1),
                Layout = "grid", Slot = s,
            }
        end
        strip[#strip + 1] = { Id = "builds", Label = "BUILDS", Short = "BUILDS", Icon = "Swords", Layout = "list" }
    elseif tabId == "dances" then
        for s = 0, 3 do
            strip[#strip + 1] = {
                Id = "dance" .. (s + 1), Label = "D-PAD " .. DANCE_DIRS[s + 1], Short = DANCE_DIRS[s + 1],
                IconDef = p2.DanceSlots and p2.DanceSlots[s] or nil, Text = DANCE_DIRS[s + 1]:sub(1, 1),
                Layout = "grid", Slot = s,
            }
        end
    elseif tabId == "upgrades" then
        local ordered = CatalogService.Ordered or {}
        local order = (ordered.IdolOrder and #ordered.IdolOrder > 0) and ordered.IdolOrder
            or { "Charlie", "Dancer", "Shred", "Rebel", "Prophet", "Doll" }
        for _, idol in ipairs(order) do
            if #strip >= MAX_STRIP then break end
            local style = UITheme.GetIdolStyle(idol)
            strip[#strip + 1] = {
                Id = "idol:" .. idol, Label = (style.Label or idol):upper(), Short = (style.Label or idol):upper(),
                Icon = IDOL_ICONS[idol], Text = (style.Label or idol):sub(1, 2):upper(),
                Accent = style.Color, Layout = "grid", Idol = idol,
            }
        end
    else
        strip[#strip + 1] = { Id = "options", Label = "OPTIONS", Short = "OPTIONS", Layout = "list", Tall = true }
    end
    return strip
end

local function NotifyLater()
    Scheduler.ReplaceDelay(80, "P2Menu.AsyncRefresh", function()
        if State.IsOpen then P2Menu.Refresh() end
    end, true)
end

local function CharacterItems(items)
    if #CharacterApplier.List == 0 then CharacterApplier.ScanAll() end
    local p2 = ProfileStore.GetP2()
    local curKey = tostring(p2.CharacterKey or "Default")
    local expOn = CharacterApplier.IsExperimentalEnabled()
    for _, entry in ipairs(CharacterApplier.List) do
        if (not entry.IsExperimental) or expOn then
            local isCur = (tostring(entry.Key) == curKey)
            local isCSM = (entry.Source == "CSM")
            local badge = isCSM and "MOD" or (entry.IsExperimental and tostring(entry.Badge or "EXP"):upper() or nil)
            items[#items + 1] = {
                Name = entry.Name,
                Equipped = isCur,
                Badge = badge,
                BadgeColor = isCSM and PINK or C.Amber,
                Kicker = isCSM and "CHARACTER MOD" or "CHARACTER",
                Desc = (entry.Description and entry.Description ~= "") and entry.Description
                    or ("From " .. tostring(entry.Container or "the base game") .. "."),
                Status = isCur and "PLAYING AS THIS CHARACTER" or nil,
                ActionLabel = isCur and "SELECTED" or "SELECT",
                Sound = "Equip",
                OnActivate = (not isCur) and function()
                    if Callbacks.ApplyCharacter then Callbacks.ApplyCharacter(entry.Key) end
                end or nil,
            }
        end
    end
    State.Context = {
        Label = "RESCAN MODS",
        Fn = function()
            local list = CharacterApplier.ScanAll()
            if Callbacks.Notify then
                Callbacks.Notify(string.format("Found %d characters", #list), "Info")
            end
        end,
    }
end

local function OutfitItems(items)
    local p2 = ProfileStore.GetP2()
    local isModChar = (p2.CharacterKey ~= nil and p2.CharacterKey ~= "Default")
    local presets = (Config.Loadouts and Config.Loadouts.OutfitPresets) or {}
    for idx, pr in ipairs(presets) do
        local active = (not isModChar) and (not p2.CustomPieceOverride) and (idx == p2.OutfitPresetIndex)
        items[#items + 1] = {
            Name = pr.Name or ("Outfit " .. idx),
            Equipped = active,
            Kicker = "OUTFIT",
            Desc = string.format("Jacket  %s\nHair  %s\nShades  %s\nSticks  %s",
                Pretty(pr.Jacket), Pretty(pr.Hair), Pretty(pr.Glasses), Pretty(pr.Drumsticks)),
            Status = active and "WEARING THIS OUTFIT" or (isModChar and "SWITCHES BACK TO CHARLIE" or nil),
            StatusColor = (not active and isModChar) and C.Amber or nil,
            ActionLabel = active and "WEARING" or "WEAR",
            Sound = "Equip",
            OnActivate = (not active) and function()
                if Callbacks.ApplyOutfitPreset then Callbacks.ApplyOutfitPreset(idx) end
            end or nil,
        }
    end
end

local function CosmeticItems(items, cat)
    local p2 = ProfileStore.GetP2()
    local ordered = CatalogService.Ordered or {}
    local isModChar = (p2.CharacterKey ~= nil and p2.CharacterKey ~= "Default")
    local eqDef = p2.CosmeticSlots and p2.CosmeticSlots[cat.Slot] or nil
    for _, entry in ipairs((ordered.CosmeticsBySlot and ordered.CosmeticsBySlot[cat.Slot]) or {}) do
        local isEq = UObjectUtils.IsValid(eqDef) and UObjectUtils.Same(eqDef, entry.Def)
        local switches = isModChar and cat.Slot ~= 4
        items[#items + 1] = {
            Name = entry.Name,
            IconDef = entry.Def,
            Equipped = isEq,
            Kicker = cat.Short,
            Desc = UITheme.CleanRichText(entry.Description),
            Status = isEq and "EQUIPPED" or (switches and "SWITCHES BACK TO CHARLIE" or nil),
            StatusColor = (not isEq and switches) and C.Amber or nil,
            ActionLabel = isEq and "EQUIPPED" or "EQUIP",
            Sound = "Equip",
            OnActivate = (not isEq) and function()
                if Callbacks.EquipCosmetic then Callbacks.EquipCosmetic(cat.Slot, entry.Def) end
            end or nil,
        }
    end
end

local function SkillItems(items, cat)
    local ordered = CatalogService.Ordered or {}
    local slot = cat.Slot
    for _, entry in ipairs(ordered.BossAbilities or {}) do
        local eqSlot = ProfileStore.FindP2BossSlot(entry.Def)
        local here = (eqSlot == slot)
        local elsewhere = (eqSlot ~= nil and not here)
        local style = UITheme.GetIdolStyle(entry.Idol)
        items[#items + 1] = {
            Name = entry.Name,
            IconDef = entry.Def,
            Equipped = here,
            Badge = elsewhere and tostring(eqSlot + 1) or nil,
            BadgeColor = PINK,
            Kicker = (style.Label or "BOSS"):upper() .. " SKILL",
            KickerColor = style.Color,
            Desc = UITheme.CleanRichText(entry.Description),
            Status = here and ("IN SLOT " .. (slot + 1)) or (elsewhere and ("SWAPS WITH SLOT " .. (eqSlot + 1)) or nil),
            ActionLabel = here and "EQUIPPED" or (elsewhere and "SWAP" or "EQUIP"),
            Sound = "PlaceSkill",
            OnActivate = (not here) and function()
                if Callbacks.EquipBossSkill then Callbacks.EquipBossSkill(slot, entry.Def) end
            end or nil,
        }
    end
end

local function BuildItems(items)
    local p2 = ProfileStore.GetP2()
    local presets = (Config.Loadouts and Config.Loadouts.LoadoutPresets) or {}
    for idx, lp in ipairs(presets) do
        local active = (idx == p2.LoadoutPresetIndex) and not p2.CustomSkillsOverride
        local skills = lp.MirrorPlayer1Skills and "Same as Player 1"
            or (lp.BossAbilities and table.concat(lp.BossAbilities, ", ") or "-")
        local firstDef = (lp.BossAbilities and lp.BossAbilities[1]) and CatalogService.FindBossAbility(lp.BossAbilities[1]) or nil
        items[#items + 1] = {
            Name = lp.Name or ("Build " .. idx),
            IconDef = firstDef,
            Equipped = active,
            Kicker = "BUILD",
            Desc = "Skills  " .. skills .. "\nDances  " .. (lp.Dances and table.concat(lp.Dances, ", ") or "-"),
            Status = active and "USING THIS BUILD" or nil,
            ActionLabel = active and "IN USE" or "USE BUILD",
            Sound = "PlaceSkill",
            OnActivate = (not active) and function()
                if Callbacks.ApplySkillPreset then Callbacks.ApplySkillPreset(idx) end
            end or nil,
        }
    end
end

local function DanceItems(items, cat)
    local ordered = CatalogService.Ordered or {}
    local slot = cat.Slot
    for _, entry in ipairs(ordered.Dances or {}) do
        local eqSlot = ProfileStore.FindP2DanceSlot(entry.Def)
        local here = (eqSlot == slot)
        local elsewhere = (eqSlot ~= nil and not here)
        items[#items + 1] = {
            Name = entry.Name,
            IconDef = entry.Def,
            Equipped = here,
            Badge = elsewhere and DANCE_DIRS[eqSlot + 1]:sub(1, 1) or nil,
            BadgeColor = PINK,
            Kicker = "DANCE",
            Desc = UITheme.CleanRichText(entry.Description),
            Status = here and ("ON D-PAD " .. DANCE_DIRS[slot + 1]) or (elsewhere and ("SWAPS WITH D-PAD " .. DANCE_DIRS[eqSlot + 1]) or nil),
            ActionLabel = here and "EQUIPPED" or (elsewhere and "SWAP" or "EQUIP"),
            Sound = "PlaceDance",
            OnActivate = (not here) and function()
                if Callbacks.EquipDance then Callbacks.EquipDance(slot, entry.Def) end
            end or nil,
        }
    end
end

local function UpgradeItems(items, cat)
    local ordered = CatalogService.Ordered or {}
    local p1, p2Ctrl = SessionManager.GetP1(), SessionManager.GetP2()
    local style = UITheme.GetIdolStyle(cat.Idol)
    for _, entry in ipairs((ordered.UpgradesByIdol and ordered.UpgradesByIdol[cat.Idol]) or {}) do
        local on = PlayerStateIsolation.IsUpgradeEquippedOnP2(p1, p2Ctrl, entry.Def)
        items[#items + 1] = {
            Name = entry.Name,
            IconDef = entry.Def,
            Equipped = on,
            Kicker = (style.Label or cat.Idol):upper() .. " UPGRADE",
            KickerColor = style.Color,
            Desc = UITheme.CleanRichText(entry.Description),
            Status = on and "ACTIVE" or "INACTIVE",
            StatusColor = on and YELLOW or MUTED,
            ActionLabel = on and "TURN OFF" or "TURN ON",
            Sound = on and "UpgradeOff" or "UpgradeOn",
            OnActivate = function()
                if Callbacks.ToggleUpgrade then Callbacks.ToggleUpgrade(entry.Def) end
            end,
        }
    end
    local allOn = PlayerStateIsolation.AreAllUpgradesEnabledOnP2()
    State.Context = {
        Label = allOn and "RESET ALL" or "UNLOCK ALL",
        Fn = function()
            if Callbacks.ToggleUnlockAllUpgrades then Callbacks.ToggleUnlockAllUpgrades(not allOn) end
        end,
    }
end

local function OptionItems(items)
    local function Toggle(name, on, desc, fn)
        items[#items + 1] = {
            Name = name, Kind = "toggle", On = on, Value = on and "ON" or "OFF",
            Kicker = "OPTION", Desc = desc, ActionLabel = "CHANGE", Sound = "Option",
            OnStep = function() fn() end,
        }
    end
    local function Cycle(name, value, desc, fn)
        items[#items + 1] = {
            Name = name, Kind = "cycle", Value = value,
            Kicker = "OPTION", Desc = desc, ActionLabel = "CHANGE", Sound = "Option",
            OnStep = fn,
        }
    end

    local mode = ViewportController.CurrentScreenMode or 0
    local inBar = not State.MatchMode
    local modeNames = { [0] = "Split  (top / bottom)", [1] = "Split  (side by side)",
        [2] = inBar and "Shared  (in stages)" or "Shared camera" }
    Cycle("Screen", modeNames[mode] or ViewportController.GetScreenModeLabel(),
        "How the screen is shared. The Dive Bar always stays split; the shared camera takes over in stages.",
        function(d) ViewportController.StepScreenMode(d) end)

    Cycle("Field of view", ViewportController.GetFOVModeLabel(),
        "Widen both players' cameras.",
        function(d) ViewportController.StepFOVPreset(d) end)

    Toggle("Shared camera framing", ViewportController.DynamicSharedCameraEnabled ~= false,
        "In the shared camera, frame both players from above instead of following Player 1.",
        function() ViewportController.ToggleDynamicSharedCamera() end)

    local hudPct = math.floor(VanillaHUD.GetSharedScale() * 100 + 0.5)
    Cycle("Player 2 HUD size", hudPct .. "%",
        "Size of Player 2's health and fever in the shared camera.",
        function(d)
            VanillaHUD.StepSharedScale((d or 1) >= 0 and 0.08 or -0.08)
            if Callbacks.SaveProfile then UObjectUtils.SafeCall("Menu.SaveHUDScale", Callbacks.SaveProfile) end
        end)

    local hudCfg = Config.HUD or {}
    Toggle("Player rings", hudCfg.ShowSharedPlayerCircles ~= false,
        "Cyan and pink rings under Player 1 and Player 2 in the shared camera.",
        function()
            if Config.HUD then
                Config.HUD.ShowSharedPlayerCircles = not (Config.HUD.ShowSharedPlayerCircles ~= false)
            end
            if Callbacks.SaveProfile then UObjectUtils.SafeCall("Menu.SaveCircles", Callbacks.SaveProfile) end
        end)

    local revCfg = Config.Revive or {}
    Toggle("Get up alone", revCfg.SelfReviveEnabled ~= false,
        "A downed player can mash to get back up without help after a few seconds, with less health.",
        function() if Config.Revive then Config.Revive.SelfReviveEnabled = not (Config.Revive.SelfReviveEnabled ~= false) end end)
    Toggle("Dance to revive faster", revCfg.DanceBoost ~= false,
        "Dancing next to a downed partner speeds up the revive.",
        function() if Config.Revive then Config.Revive.DanceBoost = not (Config.Revive.DanceBoost ~= false) end end)

    if not State.MatchMode then
        Toggle("Keep Player 2 close", SessionManager.State.AutoLeashEnabled == true,
            "Bring Player 2 back to Player 1 after falling far off screen in the shared camera.",
            function() SessionManager.ToggleAutoLeash() end)

        Cycle("Controllers", InputRouting.OffsetGamepad and "Keyboard + pad" or "Two pads",
            "Keyboard + pad: Player 1 on keyboard and mouse, Player 2 on the first pad. Two pads: one each.",
            function() InputRouting.ToggleGamepadOffset() end)

        local expOn = CharacterApplier.IsExperimentalEnabled()
        Toggle("Experimental", expOn,
            "Unlocks boss and enemy characters and Player 2 highlight colours. They can look rough.",
            function() if Callbacks.ToggleExperimental then Callbacks.ToggleExperimental() end end)

        if expOn then
            local tint = tostring(CharacterApplier.CurrentTintMode or "Off")
            local tintNames = { Off = "Off", AccentOnly = "Accents", FullBody = "Full body" }
            Cycle("Player 2 highlight", tintNames[tint] or tint,
                "Outline Player 2 so the two players are easy to tell apart.",
                function() if Callbacks.CycleTintMode then Callbacks.CycleTintMode() end end)
            items[#items].RefreshDelay = true

            local palettes = (Config.Characters and Config.Characters.TintColorPalettes) or {}
            if #palettes > 0 then
                local cur = tonumber(CharacterApplier.CurrentTintPaletteIdx) or 1
                local pal = palettes[cur] or palettes[1]
                Cycle("Highlight colour", tostring(pal and pal.Name or "-"),
                    "Colour of Player 2's highlight.",
                    function(d)
                        local n = #palettes
                        local nextIdx = ((cur - 1 + ((d or 1) >= 0 and 1 or -1)) % n) + 1
                        if Callbacks.SetTintPalette then Callbacks.SetTintPalette(nextIdx) end
                    end)
            end
        end
    end

    items[#items + 1] = {
        Name = "Regroup with Player 1", Kind = "action", Kicker = "SESSION",
        Desc = "Move Player 2 next to Player 1.", ActionLabel = "REGROUP", Sound = "Confirm",
        OnActivate = function()
            SessionManager.TeleportP2ToP1()
            P2Menu.Close()
        end,
    }
    items[#items + 1] = {
        Name = "Leave co-op", Kind = "danger", Kicker = "SESSION",
        Desc = "Disconnect Player 2 and go back to solo play. Player 2's look and loadout are saved.",
        ActionLabel = "LEAVE", Sound = "Back",
        OnActivate = function()
            P2Menu.Close(true)
            SessionManager.DespawnP2()
        end,
    }
end

local function PageSize()
    local cat = State.Category
    if not cat then return GRID_PAGE end
    if cat.Layout == "grid" then return GRID_PAGE end
    return cat.Tall and LIST_ROWS_TALL or LIST_ROWS
end

local function PageCount()
    return math.max(1, math.ceil(#State.Items / PageSize()))
end

local function CurrentPage()
    return math.max(1, math.ceil(math.max(1, State.Cursor) / PageSize()))
end

local function RebuildModel(selectEquipped)
    if State.NeedCatalog ~= false then
        CatalogService.Refresh()
        State.NeedCatalog = false
    end
    if not TabAllowed(State.TabId) then State.TabId = "style" end

    State.Strip = BuildStrip(State.TabId)
    local ci = State.CatIndex[State.TabId] or 1
    if ci < 1 or ci > #State.Strip then
        ci = 1
        if not State.MatchMode then State.CatIndex[State.TabId] = ci end
    end
    local cat = State.Strip[ci]
    State.Category = cat
    State.Context = nil

    local items = {}
    if cat then
        if cat.Id == "character" then CharacterItems(items)
        elseif cat.Id == "outfits" then OutfitItems(items)
        elseif cat.Slot and State.TabId == "style" then CosmeticItems(items, cat)
        elseif cat.Id == "builds" then BuildItems(items)
        elseif State.TabId == "skills" then SkillItems(items, cat)
        elseif State.TabId == "dances" then DanceItems(items, cat)
        elseif cat.Idol then UpgradeItems(items, cat)
        elseif cat.Id == "options" then OptionItems(items)
        end
    end
    State.Items = items

    if selectEquipped then
        State.Cursor = 1
        if cat and cat.Id ~= "options" then
            for i, it in ipairs(items) do
                if it.Equipped then State.Cursor = i; break end
            end
        end
    end
    if State.Cursor > #items then State.Cursor = #items end
    if State.Cursor < 1 then State.Cursor = 1 end
end

-- ============================================================================
-- WIDGET TREE
-- ============================================================================

local function ResetUI()
    UI = {
        Tabs = {}, StripSlots = {}, Tiles = {}, Rows = {}, Prompts = {},
    }
end
ResetUI()

function P2Menu.DestroyWidget()
    if UObjectUtils.IsValid(UI.Widget) then
        pcall(function() UI.Widget:RemoveFromParent() end)
    end
    ResetUI()
end

local function UpdatePanelAnchors()
    if not UObjectUtils.IsValid(UI.PanelSlot) then return end
    local minX, minY, maxX, maxY
    local dimA
    if State.MatchMode then
        minX, minY, maxX, maxY = 0.10, 0.08, 0.90, 0.92
        dimA = 0.55
    elseif ViewportController.IsSplitScreenActive() then
        minX, minY, maxX, maxY = 0.02, 0.04, 0.98, 0.96
        dimA = 0.30
    else
        -- Shared camera in the Dive Bar: keep the right side clear so Player 2 can see the outfit.
        minX, minY, maxX, maxY = 0.02, 0.06, 0.64, 0.94
        dimA = 0.0
    end
    pcall(function()
        UI.PanelSlot:SetAnchors({ Minimum = { X = minX, Y = minY }, Maximum = { X = maxX, Y = maxY } })
        UI.PanelSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
    if UObjectUtils.IsValid(UI.Dim) then
        UITheme.SetFill(UI.Dim, { R = 0.0, G = 0.0, B = 0.0, A = dimA })
    end
end

local function EnsureBuilt(ownerPC)
    local inGameplay, world = UObjectUtils.IsGameplayWorld()
    if not (inGameplay and UObjectUtils.IsValid(world) and UObjectUtils.IsLive(ownerPC)) then return false end
    if UObjectUtils.IsValid(UI.Widget) and UObjectUtils.Same(UI.OwnerPC, ownerPC) and UObjectUtils.Same(UI.World, world) then
        UpdatePanelAnchors()
        return true
    end

    P2Menu.DestroyWidget()
    local cls = UITheme.GetUMGClasses()
    if not (cls and UObjectUtils.IsValid(cls.Overlay) and UObjectUtils.IsValid(cls.Image)) then return false end

    local ok, err = pcall(function()
        local uw = cls.WBL:Create(world, cls.Widget, ownerPC)
        if not (UObjectUtils.IsValid(uw) and UObjectUtils.IsValid(uw.WidgetTree)) then error("widget create failed") end
        local wt = uw.WidgetTree

        local function New(c) return StaticConstructObject(c, wt) end
        local function Setup(slot, o)
            if not (slot and o) then return slot end
            if o.Fill then pcall(function() slot:SetSize({ Value = o.Fill, SizeRule = 1 }) end) end
            if o.Pad then pcall(function() slot:SetPadding(o.Pad) end) end
            if o.H then pcall(function() slot:SetHorizontalAlignment(o.H) end) end
            if o.V then pcall(function() slot:SetVerticalAlignment(o.V) end) end
            return slot
        end
        local function AddH(h, c, o) return Setup(h:AddChildToHorizontalBox(c), o) end
        local function AddV(v, c, o) return Setup(v:AddChildToVerticalBox(c), o) end
        local function AddO(ov, c, o) return Setup(ov:AddChildToOverlay(c), o or { H = 0, V = 0 }) end
        local function P(l, t, r, b) return { Left = l, Top = t or l, Right = r or l, Bottom = b or t or l } end
        local function Box(w, h)
            local b = New(cls.SizeBox)
            pcall(function()
                if w then b:SetWidthOverride(w) end
                if h then b:SetHeightOverride(h) end
            end)
            return b
        end
        local function Txt(str, size, font, color, justify)
            return GameUI.Text(wt, cls, str, size, font, color, justify)
        end

        local root = New(cls.Canvas)
        wt.RootWidget = root

        local dim = GameUI.Plate(wt, cls, { R = 0, G = 0, B = 0, A = 0 })
        local dimSlot = root:AddChildToCanvas(dim)
        pcall(function()
            dimSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            dimSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        UI.Dim = dim

        local scaleBox = New(cls.ScaleBox)
        pcall(function() scaleBox:SetStretch(2); scaleBox:SetStretchDirection(0) end)
        local design = Box(DESIGN_W, DESIGN_H)
        scaleBox:AddChild(design)
        local panelSlot = root:AddChildToCanvas(scaleBox)
        pcall(function() panelSlot:SetZOrder(60) end)
        UI.PanelSlot = panelSlot

        -- Panel: ink card, halftone wash, then content.
        local panel = New(cls.Overlay)
        design:AddChild(panel)
        UI.Panel = panel

        local card = GameUI.Plate(wt, cls, INK)
        UITheme.StyleRoundedCard(card, INK, 2.0, { R = 1.0, G = 0.12, B = 0.56, A = 0.55 }, 1.5)
        AddO(panel, card)

        local htBox, htImg, htOk = GameUI.Image(wt, cls, "HalftoneBL", nil, nil, { R = 1.0, G = 0.16, B = 0.62, A = 0.09 })
        if htOk then AddO(panel, htBox, { H = 1, V = 3 }) end
        pcall(function() htBox:SetWidthOverride(520); htBox:SetHeightOverride(360) end)

        local main = New(cls.VBox)
        AddO(panel, main)

        -- Top bar: P2 badge, tabs between bumper glyphs, pause tag.
        local topBox = Box(nil, 54)
        AddV(main, topBox)
        local topOv = New(cls.Overlay)
        topBox:AddChild(topOv)
        AddO(topOv, GameUI.Plate(wt, cls, INK_BAND))
        local topLine = Box(nil, 3)
        topLine:AddChild(GameUI.Plate(wt, cls, PINK))
        AddO(topOv, topLine, { H = 0, V = 3 })

        local topH = New(cls.HBox)
        AddO(topOv, topH, { H = 0, V = 2, Pad = P(18, 0, 18, 3) })

        local badgeBox = Box(48, 32)
        local badgeOv = New(cls.Overlay)
        badgeBox:AddChild(badgeOv)
        AddO(badgeOv, GameUI.Plate(wt, cls, PINK, -12.0))
        local badgeTxt = Txt("P2", 18, F.Primary, WHITE, 1)
        AddO(badgeOv, badgeTxt, { H = 2, V = 2 })
        AddH(topH, badgeBox, { V = 2, Pad = P(0, 0, 18, 0) })

        UI.TabPrev = GameUI.Prompt(wt, cls, 26)
        AddH(topH, UI.TabPrev.Box, { V = 2, Pad = P(0, 0, 6, 0) })

        for i, tab in ipairs(TABS) do
            local tBox = Box(nil, 34)
            local tOv = New(cls.Overlay)
            tBox:AddChild(tOv)
            local plate = GameUI.Plate(wt, cls, C.Transparent, -12.0)
            AddO(tOv, plate)
            local label = Txt(tab.Label, 17, F.Primary, MUTED, 1)
            GameUI.SetLetterSpacing(label, 60)
            AddO(tOv, label, { H = 2, V = 2, Pad = P(14, 0, 14, 0) })
            AddH(topH, tBox, { V = 2, Pad = P(2, 0, 2, 0) })
            UI.Tabs[i] = { Box = tBox, Plate = plate, Label = label }
        end

        UI.TabNext = GameUI.Prompt(wt, cls, 26)
        AddH(topH, UI.TabNext.Box, { V = 2, Pad = P(6, 0, 0, 0) })
        GameUI.Spacer(wt, cls, topH, 1.0)
        UI.PauseTag = Txt("GAME PAUSED", 13, F.Secondary, YELLOW, 2)
        GameUI.SetLetterSpacing(UI.PauseTag, 80)
        AddH(topH, UI.PauseTag, { V = 2 })

        -- Category strip.
        local stripBox = Box(nil, 84)
        AddV(main, stripBox)
        UI.StripBox = stripBox
        local stripH = New(cls.HBox)
        stripBox:AddChild(stripH)

        UI.CatPrev = GameUI.Prompt(wt, cls, 26)
        AddH(stripH, UI.CatPrev.Box, { V = 2, Pad = P(20, 0, 10, 14) })
        for s = 1, MAX_STRIP do
            local col = New(cls.VBox)
            local sBox = Box(58, 50)
            local sOv = New(cls.Overlay)
            sBox:AddChild(sOv)
            local plate = GameUI.Plate(wt, cls, PLATE, -10.0)
            AddO(sOv, plate)
            local iconBox, icon = GameUI.Image(wt, cls, nil, 32, 32)
            AddO(sOv, iconBox, { H = 2, V = 2 })
            local text = Txt("", 15, F.Primary, WHITE, 1)
            AddO(sOv, text, { H = 2, V = 2 })
            AddV(col, sBox, { H = 2 })
            local cap = Txt("", 11, F.Secondary, MUTED, 1)
            GameUI.SetLetterSpacing(cap, 40)
            AddV(col, cap, { H = 2, Pad = P(0, 4, 0, 0) })
            AddH(stripH, col, { V = 2, Pad = P(4, 0, 4, 0) })
            UI.StripSlots[s] = { Col = col, Box = sBox, Plate = plate, IconBox = iconBox, Icon = icon, Text = text, Caption = cap }
        end
        UI.CatNext = GameUI.Prompt(wt, cls, 26)
        AddH(stripH, UI.CatNext.Box, { V = 2, Pad = P(10, 0, 0, 14) })

        -- Body: list/grid on the left, details on the right.
        local bodyH = New(cls.HBox)
        AddV(main, bodyH, { Fill = 1.0, Pad = P(20, 4, 20, 6) })
        UI.Body = bodyH

        local leftV = New(cls.VBox)
        AddH(bodyH, leftV, { Fill = 1.0 })

        local hdrH = New(cls.HBox)
        AddV(leftV, hdrH, { Pad = P(0, 0, 0, 8) })
        UI.Title = Txt("", 24, F.Primary, WHITE)
        GameUI.SetLetterSpacing(UI.Title, 30)
        AddH(hdrH, UI.Title, { Fill = 1.0, V = 2 })
        local pgPrevBox, pgPrev = GameUI.Image(wt, cls, "ArrowLeft", 16, 16)
        AddH(hdrH, pgPrevBox, { V = 2, Pad = P(0, 0, 6, 0) })
        UI.PageText = Txt("", 14, F.Secondary, MUTED, 1)
        AddH(hdrH, UI.PageText, { V = 2 })
        local pgNextBox, pgNext = GameUI.Image(wt, cls, "ArrowRight", 16, 16)
        AddH(hdrH, pgNextBox, { V = 2, Pad = P(6, 0, 0, 0) })
        UI.PagePrev, UI.PageNext = pgPrev, pgNext
        UI.PagePrevBox, UI.PageNextBox = pgPrevBox, pgNextBox

        local contentOv = New(cls.Overlay)
        AddV(leftV, contentOv, { Fill = 1.0 })
        UI.Content = contentOv

        -- Grid (5x3 tiles).
        local gridV = New(cls.VBox)
        AddO(contentOv, gridV, { H = 1, V = 1 })
        UI.Grid = gridV
        for r = 1, GRID_ROWS do
            local rowH = New(cls.HBox)
            AddV(gridV, rowH, { Pad = P(0, 0, 0, (r < GRID_ROWS) and 10 or 0) })
            for c = 1, GRID_COLS do
                local idx = (r - 1) * GRID_COLS + c
                local tBox = Box(108, 94)
                local tOv = New(cls.Overlay)
                tBox:AddChild(tOv)

                local bgPlate = GameUI.Plate(wt, cls, PLATE)
                AddO(tOv, bgPlate)
                local bgBox, bgImg, bgOk = GameUI.Image(wt, cls, "ItemBox")
                AddO(tOv, bgBox)
                if bgOk then GameUI.Show(bgPlate, false) end

                local spikesBox, spikes = GameUI.Image(wt, cls, "ItemBoxSpikes")
                AddO(tOv, spikesBox)
                GameUI.Show(spikesBox, false)

                local iconBox, icon = GameUI.Image(wt, cls, nil, 62, 62)
                AddO(tOv, iconBox, { H = 2, V = 2 })
                local name = Txt("", 13, F.Secondary, WHITE, 1)
                pcall(function() name:SetAutoWrapText(true) end)
                AddO(tOv, name, { H = 0, V = 2, Pad = P(8, 4, 8, 4) })

                local checkBox, check = GameUI.Image(wt, cls, "CosCheck", 24, 24)
                AddO(tOv, checkBox, { H = 3, V = 1, Pad = P(0, 4, 4, 0) })

                local badgeB = Box(22, 22)
                local badgeO = New(cls.Overlay)
                badgeB:AddChild(badgeO)
                local badgePlate = GameUI.Plate(wt, cls, PINK, -10.0)
                AddO(badgeO, badgePlate)
                local badgeT = Txt("", 12, F.Primary, WHITE, 1)
                AddO(badgeO, badgeT, { H = 2, V = 2 })
                AddO(tOv, badgeB, { H = 1, V = 3, Pad = P(5, 0, 0, 5) })

                local outline = New(cls.Border)
                UITheme.StyleRoundedCard(outline, C.Transparent, 2.0, WHITE, 2.0)
                AddO(tOv, outline)

                local flash = GameUI.Plate(wt, cls, { R = 1, G = 1, B = 1, A = 0.0 })
                AddO(tOv, flash)

                AddH(rowH, tBox, { Pad = P(0, 0, (c < GRID_COLS) and 10 or 0, 0) })
                UI.Tiles[idx] = {
                    Box = tBox, BgPlate = bgPlate, BgBox = bgBox, BgImg = bgImg, BgOk = bgOk,
                    SpikesBox = spikesBox, Spikes = spikes, IconBox = iconBox, Icon = icon, Name = name,
                    CheckBox = checkBox, Check = check, BadgeBox = badgeB, BadgePlate = badgePlate, BadgeText = badgeT,
                    Outline = outline, Flash = flash,
                }
            end
        end

        -- List rows.
        local listV = New(cls.VBox)
        AddO(contentOv, listV, { H = 0, V = 1 })
        UI.List = listV
        for r = 1, LIST_ROWS_TALL do
            local rBox = Box(nil, 34)
            local rOv = New(cls.Overlay)
            rBox:AddChild(rOv)
            local plate = GameUI.Plate(wt, cls, PLATE_SOFT)
            AddO(rOv, plate)
            local rH = New(cls.HBox)
            AddO(rOv, rH, { H = 0, V = 2 })

            local barBox = Box(5, nil)
            local bar = GameUI.Plate(wt, cls, C.Transparent)
            barBox:AddChild(bar)
            AddH(rH, barBox, { V = 0, Pad = P(0, 0, 12, 0) })

            local iconBox, icon = GameUI.Image(wt, cls, nil, 26, 26)
            AddH(rH, iconBox, { V = 2, Pad = P(0, 0, 10, 0) })

            local name = Txt("", 16, F.Secondary, WHITE)
            GameUI.Ellipsize(name)
            AddH(rH, name, { Fill = 1.0, V = 2 })

            local badgeB = Box(nil, 20)
            local badgeO = New(cls.Overlay)
            badgeB:AddChild(badgeO)
            local badgePlate = GameUI.Plate(wt, cls, PINK, -10.0)
            AddO(badgeO, badgePlate)
            local badgeT = Txt("", 11, F.Primary, WHITE, 1)
            AddO(badgeO, badgeT, { H = 2, V = 2, Pad = P(7, 0, 7, 0) })
            AddH(rH, badgeB, { V = 2, Pad = P(8, 0, 4, 0) })

            local leftBox, left = GameUI.Image(wt, cls, "ArrowLeft", 14, 14)
            AddH(rH, leftBox, { V = 2, Pad = P(8, 0, 8, 0) })
            local value = Txt("", 16, F.Secondary, YELLOW, 1)
            AddH(rH, value, { V = 2 })
            local rightBox, right = GameUI.Image(wt, cls, "ArrowRight", 14, 14)
            AddH(rH, rightBox, { V = 2, Pad = P(8, 0, 0, 0) })

            local checkBox, check = GameUI.Image(wt, cls, "CosCheck", 22, 22)
            AddH(rH, checkBox, { V = 2, Pad = P(10, 0, 12, 0) })

            AddV(listV, rBox, { Pad = P(0, 0, 0, 4) })
            UI.Rows[r] = {
                Box = rBox, Plate = plate, Bar = bar, IconBox = iconBox, Icon = icon, Name = name,
                BadgeBox = badgeB, BadgePlate = badgePlate, BadgeText = badgeT,
                LeftBox = leftBox, Value = value, RightBox = rightBox, CheckBox = checkBox,
            }
        end

        local emptyTxt = Txt("", 15, F.Body, MUTED, 1)
        AddO(contentOv, emptyTxt, { H = 2, V = 2 })
        UI.Empty = emptyTxt

        -- Details panel.
        local detBox = Box(300, nil)
        AddH(bodyH, detBox, { V = 0, Pad = P(18, 0, 0, 0) })
        UI.DetailsBox = detBox
        local detOv = New(cls.Overlay)
        detBox:AddChild(detOv)
        pcall(function() detOv:SetClipping(1) end)
        local detCard = GameUI.Plate(wt, cls, PLATE_SOFT)
        AddO(detOv, detCard)
        local edgeBox = Box(4, nil)
        edgeBox:AddChild(GameUI.Plate(wt, cls, PINK))
        AddO(detOv, edgeBox, { H = 1, V = 0 })

        local detV = New(cls.VBox)
        AddO(detOv, detV, { H = 0, V = 0, Pad = P(18, 14, 14, 12) })
        UI.Kicker = Txt("", 12, F.Secondary, PINK)
        GameUI.SetLetterSpacing(UI.Kicker, 90)
        AddV(detV, UI.Kicker, { Pad = P(0, 0, 0, 4) })
        UI.DName = Txt("", 21, F.Primary, WHITE)
        pcall(function() UI.DName:SetAutoWrapText(true) end)
        AddV(detV, UI.DName, { Pad = P(0, 0, 0, 10) })
        local dIconBox, dIcon = GameUI.Image(wt, cls, nil, 88, 88)
        AddV(detV, dIconBox, { H = 1, Pad = P(0, 0, 0, 10) })
        UI.DIconBox, UI.DIcon = dIconBox, dIcon
        UI.DDesc = Txt("", 13, F.Body, { R = 0.92, G = 0.90, B = 0.96, A = 0.88 })
        pcall(function() UI.DDesc:SetAutoWrapText(true) end)
        AddV(detV, UI.DDesc, { Fill = 1.0 })
        local stH = New(cls.HBox)
        AddV(detV, stH, { Pad = P(0, 10, 0, 0) })
        local stCheckBox = GameUI.Image(wt, cls, "CosCheck", 18, 18)
        AddH(stH, stCheckBox, { V = 2, Pad = P(0, 0, 6, 0) })
        UI.DStatusCheck = stCheckBox
        UI.DStatus = Txt("", 13, F.Secondary, YELLOW)
        GameUI.SetLetterSpacing(UI.DStatus, 50)
        AddH(stH, UI.DStatus, { V = 2, Fill = 1.0 })

        -- Footer prompts.
        local footBox = Box(nil, 46)
        AddV(main, footBox)
        local footOv = New(cls.Overlay)
        footBox:AddChild(footOv)
        AddO(footOv, GameUI.Plate(wt, cls, INK_BAND))
        local footH = New(cls.HBox)
        AddO(footOv, footH, { H = 0, V = 2, Pad = P(20, 0, 20, 0) })
        for _, id in ipairs({ "Confirm", "Context", "Rotate" }) do
            local p = GameUI.Prompt(wt, cls, 26)
            AddH(footH, p.Box, { V = 2, Pad = P(0, 0, 26, 0) })
            UI.Prompts[id] = p
        end
        GameUI.Spacer(wt, cls, footH, 1.0)
        local back = GameUI.Prompt(wt, cls, 26)
        AddH(footH, back.Box, { V = 2 })
        UI.Prompts.Back = back

        UI.Widget = uw
        UI.OwnerPC = ownerPC
        UI.World = world
    end)

    if not ok then
        Logger.Warn("P2Menu", "Menu build failed: %s", tostring(err))
        P2Menu.DestroyWidget()
        return false
    end
    UpdatePanelAnchors()
    return UObjectUtils.IsValid(UI.Widget)
end

-- ============================================================================
-- VISUAL REFRESH
-- ============================================================================

local function ApplyIcon(imgBox, img, item)
    if not (UObjectUtils.IsValid(imgBox) and UObjectUtils.IsValid(img)) then return false, false end
    if item.IconKey then
        local okKey = GameUI.SetImage(img, item.IconKey)
        GameUI.Show(imgBox, okKey)
        return okKey, false
    end
    if item.IconDef then
        local info, deferred = UITheme.ResolveDefinitionIcon(item.IconDef)
        if info and UITheme.ApplyIconToImage(img, info) then
            GameUI.Show(imgBox, true)
            return true, deferred
        end
        GameUI.Show(imgBox, false)
        return false, deferred
    end
    GameUI.Show(imgBox, false)
    return false, false
end

local function SetPlateColor(plate, color)
    UITheme.SetFill(plate, color)
end

local function RefreshTabs()
    for i, tab in ipairs(TABS) do
        local w = UI.Tabs[i]
        if w then
            local allowed = TabAllowed(tab.Id)
            GameUI.Show(w.Box, allowed)
            local active = (tab.Id == State.TabId)
            SetPlateColor(w.Plate, active and PINK or C.Transparent)
            UITheme.SetTextColor(w.Label, active and WHITE or MUTED)
        end
    end
    GameUI.SetPrompt(UI.TabPrev, "TabPrev", State.Family, "")
    GameUI.SetPrompt(UI.TabNext, "TabNext", State.Family, "")
    GameUI.Show(UI.PauseTag, State.MatchMode)
end

local function RefreshStrip()
    local strip = State.Strip
    local showStrip = (#strip > 1)
    GameUI.Show(UI.StripBox, showStrip)
    if not showStrip then return false end

    local needsWarmup = false
    local ci = State.CatIndex[State.TabId] or 1
    for s = 1, MAX_STRIP do
        local w = UI.StripSlots[s]
        local entry = strip[s]
        if w then
            if entry then
                GameUI.Show(w.Col, true)
                local active = (s == ci)
                SetPlateColor(w.Plate, active and (entry.Accent or PINK) or PLATE)
                local hasIcon, deferred = ApplyIcon(w.IconBox, w.Icon, { IconKey = entry.Icon, IconDef = entry.IconDef })
                needsWarmup = needsWarmup or deferred
                GameUI.Tint(w.Icon, active and ICON_FULL or ICON_DIM)
                UITheme.SetText(w.Text, hasIcon and "" or (entry.Text or ""))
                UITheme.SetTextColor(w.Text, active and WHITE or MUTED)
                UITheme.SetText(w.Caption, entry.Short or "")
                UITheme.SetTextColor(w.Caption, active and WHITE or MUTED)
                pcall(function()
                    w.Box:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
                    if not active then w.Box:SetRenderScale({ X = 1.0, Y = 1.0 }) end
                end)
            else
                GameUI.Show(w.Col, false)
            end
        end
    end
    GameUI.SetPrompt(UI.CatPrev, "CatPrev", State.Family, "")
    GameUI.SetPrompt(UI.CatNext, "CatNext", State.Family, "")
    return needsWarmup
end

local function RefreshGrid(pageStart)
    local needsWarmup = false
    for i = 1, GRID_PAGE do
        local t = UI.Tiles[i]
        local idx = pageStart + i - 1
        local item = State.Items[idx]
        if t then
            if item then
                GameUI.Show(t.Box, true, false)
                local sel = (idx == State.Cursor)
                local hasIcon, deferred = ApplyIcon(t.IconBox, t.Icon, item)
                needsWarmup = needsWarmup or deferred
                UITheme.SetText(t.Name, hasIcon and "" or UITheme.Truncate(item.Name, 30))
                GameUI.Show(t.Name, not hasIcon)

                if t.BgOk then
                    local key = sel and "ItemBoxHover" or (item.Equipped and "ItemBoxSelected" or "ItemBox")
                    if not GameUI.SetImage(t.BgImg, key) then GameUI.SetImage(t.BgImg, "ItemBox") end
                else
                    SetPlateColor(t.BgPlate, sel and { R = 0.22, G = 0.05, B = 0.26, A = 0.98 } or PLATE)
                end
                GameUI.Show(t.SpikesBox, sel)
                GameUI.Show(t.Outline, sel)
                GameUI.Show(t.CheckBox, item.Equipped == true)
                GameUI.Show(t.BadgeBox, item.Badge ~= nil)
                if item.Badge then
                    UITheme.SetText(t.BadgeText, item.Badge)
                    SetPlateColor(t.BadgePlate, item.BadgeColor or PINK)
                end
                pcall(function()
                    t.Box:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
                    if not sel then t.Box:SetRenderScale({ X = 1.0, Y = 1.0 }) end
                    t.Box:SetRenderOpacity(item.Dim and 0.5 or 1.0)
                end)
                if State.FlashIndex ~= idx then
                    UITheme.SetFill(t.Flash, { R = 1, G = 1, B = 1, A = 0.0 })
                end
            else
                GameUI.Show(t.Box, false, false)
            end
        end
    end
    return needsWarmup
end

local function RefreshList(pageStart, rows)
    local needsWarmup = false
    for r = 1, LIST_ROWS_TALL do
        local w = UI.Rows[r]
        local idx = pageStart + r - 1
        local item = (r <= rows) and State.Items[idx] or nil
        if w then
            if item then
                GameUI.Show(w.Box, true)
                local sel = (idx == State.Cursor)
                local danger = (item.Kind == "danger")
                local confirming = danger and State.ConfirmIndex == idx and os.clock() < State.ConfirmUntil
                SetPlateColor(w.Plate, sel and (danger and { R = 0.30, G = 0.04, B = 0.08, A = 0.98 } or { R = 0.20, G = 0.05, B = 0.24, A = 0.98 }) or PLATE_SOFT)
                SetPlateColor(w.Bar, sel and (danger and C.Crimson or PINK) or C.Transparent)
                local name = item.Name or ""
                if confirming then name = "Press again to leave" end
                UITheme.SetText(w.Name, name)
                UITheme.SetTextColor(w.Name, danger and C.Crimson or (sel and WHITE or { R = 0.90, G = 0.88, B = 0.95, A = 0.86 }))

                local _, deferred = ApplyIcon(w.IconBox, w.Icon, item)
                needsWarmup = needsWarmup or deferred

                GameUI.Show(w.BadgeBox, item.Badge ~= nil)
                if item.Badge then
                    UITheme.SetText(w.BadgeText, item.Badge)
                    SetPlateColor(w.BadgePlate, item.BadgeColor or PINK)
                end

                local hasValue = (item.Value ~= nil)
                GameUI.Show(w.Value, hasValue)
                if hasValue then
                    UITheme.SetText(w.Value, item.Value)
                    local valueColor = YELLOW
                    if item.Kind == "toggle" and not item.On then valueColor = MUTED end
                    UITheme.SetTextColor(w.Value, valueColor)
                end
                -- Arrows only on the selected option; other rows keep the space so values line up.
                local arrows = hasValue and sel
                GameUI.Show(w.LeftBox, arrows, not hasValue)
                GameUI.Show(w.RightBox, arrows, not hasValue)
                GameUI.Show(w.CheckBox, item.Equipped == true)
            else
                GameUI.Show(w.Box, false)
            end
        end
    end
    return needsWarmup
end

local function RefreshDetails(item)
    local cat = State.Category
    if not item then
        UITheme.SetText(UI.Kicker, cat and cat.Label or "")
        UITheme.SetText(UI.DName, "Nothing here yet")
        UITheme.SetText(UI.DDesc, "This list fills in once the game has loaded its catalogue. Try again in a moment.")
        UITheme.SetText(UI.DStatus, "")
        GameUI.Show(UI.DStatusCheck, false)
        GameUI.Show(UI.DIconBox, false)
        return false
    end
    UITheme.SetText(UI.Kicker, item.Kicker or (cat and cat.Label) or "")
    UITheme.SetTextColor(UI.Kicker, item.KickerColor or PINK)
    UITheme.SetText(UI.DName, item.Name or "")
    local _, deferred = ApplyIcon(UI.DIconBox, UI.DIcon, item)
    local desc = item.Desc
    if desc == nil or desc == "" then desc = (cat and cat.Layout == "grid") and "No description." or "" end
    UITheme.SetText(UI.DDesc, UITheme.Truncate(desc, 260))
    local status = item.Status
    if item.Kind == "toggle" or item.Kind == "cycle" then
        status = "NOW  " .. tostring(item.Value or ""):upper()
    end
    UITheme.SetText(UI.DStatus, status or "")
    UITheme.SetTextColor(UI.DStatus, item.StatusColor or (item.Equipped and YELLOW or PINK))
    GameUI.Show(UI.DStatusCheck, item.Equipped == true)
    return deferred
end

local function RefreshFooter(item)
    local fam = State.Family
    if item and item.OnStep then
        GameUI.SetPrompt(UI.Prompts.Confirm, "Confirm", fam, "CHANGE")
    elseif item and item.OnActivate then
        GameUI.SetPrompt(UI.Prompts.Confirm, "Confirm", fam, item.ActionLabel or "SELECT")
    elseif item then
        GameUI.SetPrompt(UI.Prompts.Confirm, "Confirm", fam, item.ActionLabel or "SELECTED", true)
    else
        GameUI.SetPrompt(UI.Prompts.Confirm, nil)
    end
    if State.Context then
        GameUI.SetPrompt(UI.Prompts.Context, "Context", fam, State.Context.Label)
    else
        GameUI.SetPrompt(UI.Prompts.Context, nil)
    end
    if State.TabId == "style" or State.TabId == "dances" then
        GameUI.SetPrompt(UI.Prompts.Rotate, "Rotate", fam, "TURN")
    else
        GameUI.SetPrompt(UI.Prompts.Rotate, nil)
    end
    GameUI.SetPrompt(UI.Prompts.Back, "Back", fam, State.MatchMode and "RESUME" or "CLOSE")
end

-- keepModel: a pure cursor move, where the items have not changed.
local function RefreshUI(keepModel)
    if not (State.IsOpen and UObjectUtils.IsValid(UI.Widget)) then return end
    UpdatePanelAnchors()
    if not keepModel then RebuildModel(false) end
    State.Family = GameUI.GetPadFamily(SessionManager.GetP2())

    local needsWarmup = false
    RefreshTabs()
    needsWarmup = RefreshStrip() or needsWarmup

    local cat = State.Category
    local isGrid = (cat and cat.Layout == "grid")
    local size = PageSize()
    local page, pages = CurrentPage(), PageCount()
    local pageStart = (page - 1) * size + 1

    UITheme.SetText(UI.Title, cat and cat.Label or "")
    UITheme.SetText(UI.PageText, pages > 1 and string.format("%d / %d", page, pages) or "")
    GameUI.Show(UI.PagePrevBox, pages > 1, false)
    GameUI.Show(UI.PageNextBox, pages > 1, false)
    GameUI.Tint(UI.PagePrev, page > 1 and ICON_FULL or ICON_DIM)
    GameUI.Tint(UI.PageNext, page < pages and ICON_FULL or ICON_DIM)

    GameUI.Show(UI.Grid, isGrid)
    GameUI.Show(UI.List, not isGrid)
    if isGrid then
        needsWarmup = RefreshGrid(pageStart) or needsWarmup
    else
        needsWarmup = RefreshList(pageStart, size) or needsWarmup
    end
    UITheme.SetText(UI.Empty, (#State.Items == 0) and "Nothing to show here yet." or "")

    local item = State.Items[State.Cursor]
    needsWarmup = RefreshDetails(item) or needsWarmup
    RefreshFooter(item)

    if needsWarmup and not IconWarmupQueued then
        IconWarmupQueued = true
        Scheduler.Defer("P2Menu.IconWarmup", function()
            IconWarmupQueued = false
            if State.IsOpen then RefreshUI(true) end
        end, true)
    end
end

function P2Menu.Refresh()
    if State.IsOpen then RefreshUI() end
end

-- ============================================================================
-- ANIMATION (one cheap pass per frame while the menu is open)
-- ============================================================================

local function ApplyOpenVisuals(a)
    if not UObjectUtils.IsValid(UI.Panel) then return end
    local e = GameUI.EaseOutCubic(a)
    pcall(function()
        UI.Panel:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
        UI.Panel:SetRenderOpacity(e)
        UI.Panel:SetRenderTranslation({ X = 0.0, Y = 22.0 * (1.0 - e) })
        local sc = 0.97 + 0.03 * e
        UI.Panel:SetRenderScale({ X = sc, Y = sc })
    end)
    if UObjectUtils.IsValid(UI.Dim) then
        pcall(function() UI.Dim:SetRenderOpacity(e) end)
    end
end

local function FinishCloseCleanup()
    State.IsClosing = false
    State.OpenAnim = 0.0
    if UObjectUtils.IsValid(UI.Widget) then
        pcall(function() UI.Widget:SetVisibility(1) end)
        pcall(function() UI.Widget:RemoveFromParent() end)
    end
end

local function SelectedWidget()
    local cat = State.Category
    if not cat then return nil end
    local size = PageSize()
    local local_ = ((State.Cursor - 1) % size) + 1
    if cat.Layout == "grid" then
        local t = UI.Tiles[local_]
        return t and t.Box, t
    end
    local r = UI.Rows[local_]
    return r and r.Box, nil
end

function P2Menu.TickTransition(dt)
    if not (State.IsOpen or State.IsClosing) then return end
    local step = ((dt and dt > 0) and math.min(dt, 0.1) or 0.016)
    local dur = math.max(0.05, tonumber(MenuCfg().OpenTransitionDuration) or 0.20)

    if State.IsClosing then
        State.OpenAnim = math.max(0.0, State.OpenAnim - step / (dur * 0.7))
        ApplyOpenVisuals(State.OpenAnim)
        if State.OpenAnim <= 0.0 then FinishCloseCleanup() end
        return
    end
    if State.OpenAnim < 1.0 then
        State.OpenAnim = math.min(1.0, State.OpenAnim + step / dur)
        ApplyOpenVisuals(State.OpenAnim)
    end

    local now = os.clock()

    -- Content slide after a tab, category or page change.
    local ct = (now - State.ContentAnimAt) / 0.16
    if ct <= 1.05 and UObjectUtils.IsValid(UI.Body) then
        local e = GameUI.EaseOutCubic(ct)
        pcall(function()
            UI.Body:SetRenderTranslation({ X = 18.0 * State.ContentDir * (1.0 - e), Y = 0.0 })
            UI.Body:SetRenderOpacity(0.35 + 0.65 * e)
        end)
    end

    -- Selection pop and a soft pulse on the highlight.
    local box, tile = SelectedWidget()
    if UObjectUtils.IsValid(box) then
        local pt = (now - State.PopAt) / 0.14
        local sc = 1.0
        if State.Category and State.Category.Layout == "grid" then
            sc = (pt < 1.0) and (1.0 + 0.07 * GameUI.EaseOutBack(pt)) or 1.07
        end
        pcall(function() box:SetRenderScale({ X = sc, Y = sc }) end)
        if tile and UObjectUtils.IsValid(tile.Spikes) then
            local pulse = 0.78 + 0.22 * (0.5 + 0.5 * math.sin(now * 7.0))
            pcall(function() tile.Spikes:SetRenderOpacity(pulse) end)
        end
    end

    -- Strip slot pop.
    local ci = State.CatIndex[State.TabId] or 1
    local sw = UI.StripSlots[ci]
    if sw and UObjectUtils.IsValid(sw.Box) then
        local pt = (now - State.ContentAnimAt) / 0.14
        local sc = (pt < 1.0) and (1.0 + 0.08 * GameUI.EaseOutBack(pt)) or 1.08
        pcall(function() sw.Box:SetRenderScale({ X = sc, Y = sc }) end)
    end

    -- Equip flash on the activated tile.
    if State.FlashIndex then
        local ft = (now - State.FlashAt) / 0.32
        local size = PageSize()
        local local_ = ((State.FlashIndex - 1) % size) + 1
        local t = UI.Tiles[local_]
        if ft >= 1.0 then
            if t then UITheme.SetFill(t.Flash, { R = 1, G = 1, B = 1, A = 0.0 }) end
            State.FlashIndex = nil
        elseif t and State.Category and State.Category.Layout == "grid" then
            UITheme.SetFill(t.Flash, { R = 1, G = 1, B = 1, A = 0.55 * (1.0 - ft) })
            local cs = 1.0 + 0.6 * (1.0 - GameUI.EaseOutCubic(ft))
            pcall(function()
                t.CheckBox:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
                t.CheckBox:SetRenderScale({ X = cs, Y = cs })
            end)
        end
    end
end

local function MarkContentChange(dir)
    State.ContentAnimAt = os.clock()
    State.ContentDir = (dir or 1) >= 0 and 1 or -1
    State.PopAt = os.clock()
end

-- ============================================================================
-- OPEN / CLOSE / SCREEN MODE
-- ============================================================================

local function AttachWidget(p1, p2)
    local shared = State.MatchMode or (not ViewportController.IsSplitScreenActive())
    local owner = shared and (UObjectUtils.IsLive(p1) and p1 or p2) or p2
    if not EnsureBuilt(owner) then return false end

    local wantedHost = shared and "Viewport" or "PlayerScreen"
    local inVP = false
    pcall(function() inVP = UI.Widget:IsInViewport() end)
    if inVP and UI.AttachedHost ~= wantedHost then
        ViewportController.RehostingGuard = true
        pcall(function() UI.Widget:RemoveFromParent() end)
        ViewportController.RehostingGuard = false
        inVP = false
    end
    if not inVP then
        ViewportController.RehostingGuard = true
        if shared then
            pcall(function() UI.Widget:AddToViewport(9940) end)
        else
            local okAdd, added = pcall(function() return UI.Widget:AddToPlayerScreen(60) end)
            if not (okAdd and added) then pcall(function() UI.Widget:AddToViewport(9940) end) end
        end
        ViewportController.RehostingGuard = false
        UI.AttachedHost = wantedHost
    end
    UpdatePanelAnchors()
    pcall(function() UI.Widget:SetVisibility(3) end)
    return true
end

function P2Menu.OnScreenModeChanged()
    if not State.IsOpen then return end
    SessionManager.RefreshControllers()
    local p1, p2 = SessionManager.GetP1(), SessionManager.GetP2()
    if p2 then
        AttachWidget(p1, p2)
        RefreshUI()
    end
end

local function SetPauseAndMusicForMenu(shouldPause)
    if shouldPause then
        State.PausedGameForMenu = true
        State.PausedSongComps = {}
        pcall(function()
            local songComps = UObjectUtils.FindAllOf("PagodaSongPlayerComponent")
            if songComps then
                for _, sc in pairs(songComps) do
                    if UObjectUtils.IsValid(sc) then
                        local okP, playing = pcall(function() return sc:IsSongPlaying() end)
                        if okP and playing == true then
                            if pcall(function() sc:PauseSong() end) then
                                State.PausedSongComps[#State.PausedSongComps + 1] = sc
                            end
                        end
                    end
                end
            end
        end)
        local pausedOk = false
        pcall(function()
            local sub = FindFirstOf("PagodaGamePauseSubsystem")
            if UObjectUtils.IsValid(sub) then
                sub:SetIsPaused(true)
                pausedOk = true
            end
        end)
        if not pausedOk then
            local gs, world = UObjectUtils.GetGameplayStatics(), UObjectUtils.GetWorld()
            if gs and world then pcall(function() gs:SetGamePaused(world, true) end) end
        end
        return
    end

    local wasPaused = State.PausedGameForMenu
    State.PausedGameForMenu = false
    if not wasPaused then return end

    local pausedList = State.PausedSongComps or {}
    State.PausedSongComps = {}
    for _, sc in ipairs(pausedList) do
        if UObjectUtils.IsValid(sc) then pcall(function() sc:ResumeSong() end) end
    end
    pcall(function()
        local sub = FindFirstOf("PagodaGamePauseSubsystem")
        if UObjectUtils.IsValid(sub) and sub:IsPaused() then sub:SetIsPaused(false) end
    end)
    local gs, world = UObjectUtils.GetGameplayStatics(), UObjectUtils.GetWorld()
    if gs and world then
        pcall(function()
            if gs:IsGamePaused(world) then gs:SetGamePaused(world, false) end
        end)
    end

    Scheduler.Delay(90, "P2Menu.PostUnpauseSync", function()
        if not SessionManager.IsSafeForGameplayHooks() then return end
        SessionManager.RefreshControllers()
        local p2Pawn = SessionManager.GetP2Pawn()
        if p2Pawn then CharacterApplier.ReassertMeshOnly(p2Pawn) end
        if not InputRouting.IsAnyNativeMenuOpen() then
            InputRouting.RestoreInputForAllPlayers()
        end
        if Callbacks.SyncHUD then UObjectUtils.SafeCall("P2Menu.PostResumeHUD", Callbacks.SyncHUD) end
    end, true)
end

-- Accepts tab ids ("style", "skills", ...) or the old tab numbers, and a category id or number.
local function ResolveOpenTarget(tab, sub)
    local tabId = nil
    if type(tab) == "number" then tabId = LEGACY_TAB_IDS[tab] end
    if type(tab) == "string" then tabId = tab end
    if not tabId then return end
    State.TabId = tabId
    if type(sub) == "string" then
        local strip = BuildStrip(tabId)
        for i, e in ipairs(strip) do
            if e.Id == sub then State.CatIndex[tabId] = i; break end
        end
    elseif type(sub) == "number" and sub >= 1 then
        State.CatIndex[tabId] = sub
    end
end

local function SeedInputEdges()
    PrevInputs, HoldNextRepeat = {}, {}
    for _, k in ipairs({
        "Gamepad_Special_Left", "Gamepad_Special_Right", "Gamepad_FaceButton_Bottom", "Gamepad_FaceButton_Right",
        "Gamepad_FaceButton_Top", "Gamepad_LeftShoulder", "Gamepad_RightShoulder",
        "Gamepad_LeftTrigger", "Gamepad_RightTrigger",
        "Gamepad_DPad_Up", "Gamepad_DPad_Down", "Gamepad_DPad_Left", "Gamepad_DPad_Right",
        "StickUp", "StickDown", "StickLeft", "StickRight",
        "Enter", "BackSpace", "Escape",
    }) do
        PrevInputs["P2:" .. k] = true
        PrevInputs["KB:" .. k] = true
    end
end

function P2Menu.Open(initialTab, initialSub)
    local menuCfg = MenuCfg()
    if menuCfg.Enabled == false then return false end
    if InputRouting.IsAnyNativeMenuOpen() then return false end

    SessionManager.RefreshControllers()
    local p1, p2, p2Pawn = SessionManager.GetP1(), SessionManager.GetP2(), SessionManager.GetP2Pawn()
    if not (p2 and p2Pawn) then
        if Callbacks.Notify then Callbacks.Notify("Connect Player 2 first (F6, or L3 + R3 on a pad)", "Warning") end
        return false
    end

    local inDiveBar = UObjectUtils.IsInDiveBar(p1)
    if menuCfg.RestrictToDiveBar == true and not inDiveBar then
        if Callbacks.Notify then Callbacks.Notify("Player 2's menu only opens in the Dive Bar (see config).", "Warning") end
        return false
    end

    ProfileStore.EnsureP2Initialized(function() return PlayerStateIsolation.CaptureP1Snapshot(p1) end)
    if #CharacterApplier.List == 0 then CharacterApplier.ScanAll() end

    State.MatchMode = (not inDiveBar)
    ResolveOpenTarget(initialTab, initialSub)
    if not TabAllowed(State.TabId) then State.TabId = "style" end

    if not AttachWidget(p1, p2) then return false end

    State.IsOpen = true
    State.IsClosing = false
    State.OpenAnim = 0.0
    State.OpenedAt = os.clock()
    State.ConfirmIndex = nil
    if State.MatchMode then SetPauseAndMusicForMenu(true) end

    ApplyOpenVisuals(0.0)
    SeedInputEdges()
    InputRouting.SetPlayerInputLock(p2, "LocalCoop.P2MenuOpen", true)
    if Callbacks.SyncHUD then UObjectUtils.SafeCall("P2Menu.OpenHUD", Callbacks.SyncHUD) end

    State.NeedCatalog = true
    RebuildModel(true)
    MarkContentChange(1)
    RefreshUI(true)
    Sound("Open")
    return true
end

function P2Menu.Close(immediate)
    if not State.IsOpen and not State.IsClosing then return end
    State.IsOpen = false
    State.MatchMode = false
    State.ConfirmIndex = nil
    IconWarmupQueued = false
    Sound("Close")

    local p2 = SessionManager.GetP2()
    if p2 then InputRouting.SetPlayerInputLock(p2, "LocalCoop.P2MenuOpen", false) end
    SetPauseAndMusicForMenu(false)
    if Callbacks.SaveProfile then UObjectUtils.SafeCall("P2Menu.Save", Callbacks.SaveProfile) end
    if Callbacks.SyncHUD then UObjectUtils.SafeCall("P2Menu.CloseHUD", Callbacks.SyncHUD) end

    if immediate then
        FinishCloseCleanup()
    else
        State.IsClosing = true
    end
end

function P2Menu.Toggle(tab)
    if State.IsOpen then
        local tabId = (type(tab) == "number") and LEGACY_TAB_IDS[tab] or tab
        if tabId and tabId ~= State.TabId then
            P2Menu.SelectTab(tabId)
            return true
        end
        P2Menu.Close(false)
        return false
    end
    return P2Menu.Open(tab)
end

-- ============================================================================
-- NAVIGATION
-- ============================================================================

function P2Menu.SelectTab(tab)
    local tabId = (type(tab) == "number") and LEGACY_TAB_IDS[tab] or tab
    if not (tabId and TabAllowed(tabId)) then return end
    if tabId == State.TabId then return end
    local dir = (TabIndexOf(tabId) >= TabIndexOf(State.TabId)) and 1 or -1
    State.TabId = tabId
    State.ConfirmIndex = nil
    State.NeedCatalog = true
    RebuildModel(true)
    MarkContentChange(dir)
    Sound("Tab")
    RefreshUI(true)
end

function P2Menu.StepTab(delta)
    local n = #TABS
    local idx = TabIndexOf(State.TabId)
    for _ = 1, n do
        idx = ((idx - 1 + delta) % n) + 1
        if TabAllowed(TABS[idx].Id) then break end
    end
    P2Menu.SelectTab(TABS[idx].Id)
end

function P2Menu.SelectSub(subIdx)
    local n = #State.Strip
    if n <= 1 then return end
    subIdx = math.max(1, math.min(n, subIdx))
    local cur = State.CatIndex[State.TabId] or 1
    if subIdx == cur then return end
    State.CatIndex[State.TabId] = subIdx
    State.ConfirmIndex = nil
    RebuildModel(true)
    MarkContentChange(subIdx > cur and 1 or -1)
    Sound("Category")
    RefreshUI(true)
end

function P2Menu.ChangeSub(delta)
    local n = #State.Strip
    if n <= 1 then return end
    local cur = State.CatIndex[State.TabId] or 1
    P2Menu.SelectSub(((cur - 1 + delta) % n) + 1)
end

local function SetCursor(idx, pageChanged, dir)
    local n = #State.Items
    if n == 0 then return end
    idx = math.max(1, math.min(n, idx))
    if idx == State.Cursor then return end
    State.Cursor = idx
    State.ConfirmIndex = nil
    State.PopAt = os.clock()
    if pageChanged then
        MarkContentChange(dir)
        Sound("Category")
    else
        Sound((State.Category and State.Category.Layout == "grid") and "Hover" or "ListHover")
    end
    RefreshUI(true)
end

-- dx/dy in grid cells; lists move vertically and use left/right for values or pages.
function P2Menu.Navigate(dx, dy)
    local n = #State.Items
    if n == 0 then return end
    local cat = State.Category
    local size = PageSize()
    local cur = State.Cursor
    local page = CurrentPage()
    local pages = PageCount()

    if cat and cat.Layout == "grid" then
        local li = (cur - 1) % size
        local col, row = li % GRID_COLS, math.floor(li / GRID_COLS)
        if dx ~= 0 then
            if dx > 0 then
                if col < GRID_COLS - 1 and cur + 1 <= n then
                    SetCursor(cur + 1)
                elseif page < pages then
                    SetCursor(page * size + row * GRID_COLS + 1, true, 1)
                end
            else
                if col > 0 then
                    SetCursor(cur - 1)
                elseif page > 1 then
                    SetCursor((page - 2) * size + row * GRID_COLS + GRID_COLS, true, -1)
                end
            end
        elseif dy ~= 0 then
            if dy > 0 then
                if row < GRID_ROWS - 1 then
                    local target = cur + GRID_COLS
                    local rowStart = (page - 1) * size + (row + 1) * GRID_COLS + 1
                    if target <= n then SetCursor(target)
                    elseif rowStart <= n then SetCursor(n) end
                end
            elseif row > 0 then
                SetCursor(cur - GRID_COLS)
            end
        end
        return
    end

    if dy ~= 0 then
        local target = cur + (dy > 0 and 1 or -1)
        if target > n then target = 1 elseif target < 1 then target = n end
        local newPage = math.ceil(target / size)
        SetCursor(target, newPage ~= page, (target > cur) and 1 or -1)
        return
    end
    if dx ~= 0 then
        local item = State.Items[cur]
        if item and item.OnStep then
            UObjectUtils.SafeCall("P2Menu.Step", item.OnStep, dx > 0 and 1 or -1)
            Sound(item.Sound or "Option")
            if Callbacks.SaveProfile then UObjectUtils.SafeCall("P2Menu.Save", Callbacks.SaveProfile) end
            RefreshUI()
            if item.RefreshDelay then NotifyLater() end
        elseif pages > 1 then
            local newPage = page + (dx > 0 and 1 or -1)
            if newPage >= 1 and newPage <= pages then
                local li = (cur - 1) % size
                SetCursor((newPage - 1) * size + li + 1, true, dx)
            end
        end
    end
end

function P2Menu.MoveCursor(delta)
    P2Menu.Navigate(0, delta)
end

function P2Menu.ActivateSelected()
    local now = os.clock()
    if (now - State.LastActivateAt) < 0.18 then return false end
    State.LastActivateAt = now
    local item = State.Items[State.Cursor]
    if not item then return false end

    if item.OnStep then
        UObjectUtils.SafeCall("P2Menu.Step", item.OnStep, 1)
        Sound(item.Sound or "Option")
    elseif item.OnActivate then
        if item.Kind == "danger" and not (State.ConfirmIndex == State.Cursor and now < State.ConfirmUntil) then
            State.ConfirmIndex = State.Cursor
            State.ConfirmUntil = now + 2.5
            Sound("Denied")
            RefreshUI()
            return true
        end
        State.ConfirmIndex = nil
        Sound(item.Sound or "Confirm")
        UObjectUtils.SafeCall("P2Menu.Activate", item.OnActivate)
        State.FlashIndex = State.Cursor
        State.FlashAt = now
    else
        Sound("Denied")
        return false
    end
    if Callbacks.SaveProfile then UObjectUtils.SafeCall("P2Menu.Save", Callbacks.SaveProfile) end
    if State.IsOpen then
        RefreshUI()
        if item.RefreshDelay then NotifyLater() end
    end
    return true
end

function P2Menu.RunContextAction()
    local ctx = State.Context
    if not (ctx and ctx.Fn) then return false end
    Sound("Confirm")
    UObjectUtils.SafeCall("P2Menu.Context", ctx.Fn)
    if Callbacks.SaveProfile then UObjectUtils.SafeCall("P2Menu.Save", Callbacks.SaveProfile) end
    if State.IsOpen then RefreshUI() end
    return true
end

function P2Menu.OnWorldChanged()
    if State.IsOpen or State.IsClosing then P2Menu.Close(true) end
    State.IsClosing = false
    State.PausedGameForMenu = false
    State.PausedSongComps = {}
    IconWarmupQueued = false
    P2Menu.DestroyWidget()
end

-- ============================================================================
-- INPUT (Player 2's controller only)
-- ============================================================================

local function EvalDigitalEdge(keyId, isDown, now, allowRepeat)
    local was = (PrevInputs[keyId] == true)
    PrevInputs[keyId] = (isDown == true)
    if isDown and not was then
        if allowRepeat then HoldNextRepeat[keyId] = now + 0.34 end
        return true
    elseif isDown and was and allowRepeat then
        if now >= (HoldNextRepeat[keyId] or (now + 0.34)) then
            HoldNextRepeat[keyId] = now + 0.09
            return true
        end
    elseif not isDown then
        HoldNextRepeat[keyId] = nil
    end
    return false
end

local function KeyEdge(pc, prefix, keyName, now, allowRepeat)
    if not UObjectUtils.IsLive(pc) then return false end
    local down = false
    pcall(function() down = (pc:IsInputKeyDown(GetKeyStruct(keyName)) == true) end)
    return EvalDigitalEdge(prefix .. ":" .. keyName, down, now, allowRepeat)
end

local function ReadAxis(pc, key)
    local v = 0.0
    pcall(function() v = tonumber(pc:GetInputAnalogKeyState(GetKeyStruct(key))) or 0.0 end)
    return v
end

local function SpinPreview(p2)
    if not (State.TabId == "style" or State.TabId == "dances") then return end
    local rx = ReadAxis(p2, "Gamepad_RightX")
    if math.abs(rx) < 0.30 then return end
    pcall(function()
        local pawn = SessionManager.GetP2Pawn()
        if not pawn then return end
        local r = pawn:K2_GetActorRotation()
        r.Yaw = r.Yaw + rx * 4.0
        pawn:K2_SetActorRotation(r, false)
    end)
end

function P2Menu.TickInput(now)
    if not State.IsOpen then return end
    local p1, p2 = SessionManager.GetP1(), SessionManager.GetP2()
    local menuCfg = MenuCfg()
    local inCfg = Config.Input or {}

    if not UObjectUtils.IsGameplayWorld()
        or (InputRouting.IsGamePaused() and not State.PausedGameForMenu)
        or InputRouting.HasAnyActiveMenuOnStack()
        or SessionManager.State.IsInCutscene
        or not p2
        or (menuCfg.RestrictToDiveBar == true and not UObjectUtils.IsInDiveBar(p1)) then
        P2Menu.Close(true)
        return
    end
    if (now - State.OpenedAt) < 0.15 then return end

    if State.PausedGameForMenu and p1 and KeyEdge(p1, "KB", "Escape", now, false) then
        P2Menu.Close(false)
        return
    end

    SpinPreview(p2)

    local toggleKey = inCfg.GamepadMenuToggleKey or "Gamepad_Special_Left"
    if KeyEdge(p2, "P2", "Gamepad_FaceButton_Right", now, false) or KeyEdge(p2, "P2", toggleKey, now, false) then
        P2Menu.Close(false)
        return
    end
    if KeyEdge(p2, "P2", "Gamepad_LeftShoulder", now, false) then P2Menu.StepTab(-1); return end
    if KeyEdge(p2, "P2", "Gamepad_RightShoulder", now, false) then P2Menu.StepTab(1); return end
    if KeyEdge(p2, "P2", "Gamepad_LeftTrigger", now, false) then P2Menu.ChangeSub(-1); return end
    if KeyEdge(p2, "P2", "Gamepad_RightTrigger", now, false) then P2Menu.ChangeSub(1); return end

    local lx, ly = ReadAxis(p2, "Gamepad_LeftX"), ReadAxis(p2, "Gamepad_LeftY")
    local stickUp = (ly > 0.55) and (math.abs(ly) > math.abs(lx) * 1.4)
    local stickDown = (ly < -0.55) and (math.abs(ly) > math.abs(lx) * 1.4)
    local stickLeft = (lx < -0.55) and (math.abs(lx) > math.abs(ly) * 1.4)
    local stickRight = (lx > 0.55) and (math.abs(lx) > math.abs(ly) * 1.4)

    local up = KeyEdge(p2, "P2", "Gamepad_DPad_Up", now, true)
    local upS = EvalDigitalEdge("P2:StickUp", stickUp, now, true)
    local down = KeyEdge(p2, "P2", "Gamepad_DPad_Down", now, true)
    local downS = EvalDigitalEdge("P2:StickDown", stickDown, now, true)
    local left = KeyEdge(p2, "P2", "Gamepad_DPad_Left", now, true)
    local leftS = EvalDigitalEdge("P2:StickLeft", stickLeft, now, true)
    local right = KeyEdge(p2, "P2", "Gamepad_DPad_Right", now, true)
    local rightS = EvalDigitalEdge("P2:StickRight", stickRight, now, true)

    if up or upS then P2Menu.Navigate(0, -1); return end
    if down or downS then P2Menu.Navigate(0, 1); return end
    if left or leftS then P2Menu.Navigate(-1, 0); return end
    if right or rightS then P2Menu.Navigate(1, 0); return end

    if KeyEdge(p2, "P2", "Gamepad_FaceButton_Bottom", now, false) then P2Menu.ActivateSelected(); return end
    if KeyEdge(p2, "P2", "Gamepad_FaceButton_Top", now, false) then P2Menu.RunContextAction(); return end

    -- Keyboard fallback, off by default so P1's keyboard never drives P2's menu.
    if menuCfg.AllowKeyboardNavigation == true and p1 then
        if KeyEdge(p1, "KB", "BackSpace", now, false) then P2Menu.Close(false); return end
        if KeyEdge(p1, "KB", "PageUp", now, false) then P2Menu.StepTab(-1); return end
        if KeyEdge(p1, "KB", "PageDown", now, false) then P2Menu.StepTab(1); return end
        if KeyEdge(p1, "KB", "Home", now, false) then P2Menu.ChangeSub(-1); return end
        if KeyEdge(p1, "KB", "End", now, false) then P2Menu.ChangeSub(1); return end
        if KeyEdge(p1, "KB", "Up", now, true) then P2Menu.Navigate(0, -1); return end
        if KeyEdge(p1, "KB", "Down", now, true) then P2Menu.Navigate(0, 1); return end
        if KeyEdge(p1, "KB", "Left", now, true) then P2Menu.Navigate(-1, 0); return end
        if KeyEdge(p1, "KB", "Right", now, true) then P2Menu.Navigate(1, 0); return end
        if KeyEdge(p1, "KB", "Enter", now, false) then P2Menu.ActivateSelected(); return end
        if KeyEdge(p1, "KB", "Delete", now, false) then P2Menu.RunContextAction(); return end
    end
end

-- Test hooks for the offline suite.
P2Menu._State = State
P2Menu._RebuildModel = RebuildModel

return P2Menu
