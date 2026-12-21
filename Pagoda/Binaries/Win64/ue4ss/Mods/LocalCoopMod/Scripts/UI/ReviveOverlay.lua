-- Revive visuals: floor rings around the downed body, a progress marker for the rescuer and a
-- status banner for the downed player.

local UObjectUtils = require("Utils.UObjectUtils")
local Logger = require("Utils.Logger")
local SessionManager = require("Core.SessionManager")
local ViewportController = require("Camera.ViewportController")
local InputRouting = require("Input.InputRouting")
local UITheme = require("UI.UITheme")
local GameUI = require("UI.GameUI")

local ReviveOverlay = {}

local Config = {}
local IsP2MenuOpenFn = nil

local REVIVE_ASSETS = {
    RingMesh       = "/Game/Pagoda/Common/FX_C/FX_C_Meshes/FX_Meshes/SM_FX_Ring_Top_01.SM_FX_Ring_Top_01",
    FallbackDisc   = "/Game/Pagoda/Common/FX_C/FX_C_Meshes/FX_Meshes/SM_FX_Disc_01.SM_FX_Disc_01",
    OuterMat       = "/Game/Pagoda/Common/FX_C/Indicators/MI_Indicator_01.MI_Indicator_01",
    OuterMatAlt    = "/Game/Pagoda/Characters/Player/FX_C_Player/Boss_Abilities/BA_Dancer/MI_Blast_Ring_01.MI_Blast_Ring_01",
    InnerMat       = "/Game/Pagoda/Common/FX_C/Indicators/MI_Indicator_02.MI_Indicator_02",
    InnerMatAlt    = "/Game/Pagoda/Common/FX_C/FX_C_Materials/MI_Sprite_Circle_01.MI_Sprite_Circle_01",
    RadialMat      = "/Game/Pagoda/UI/PendingMoveMenuAssets/Generic_Elements/Materials/M_UI_InputHoldProgress_Circular.M_UI_InputHoldProgress_Circular",
    RadialMatAlt   = "/Game/Pagoda/UI/PendingMoveMenuAssets/Generic_Elements/Materials/M_UI_HollowCircularProgressBar_Base.M_UI_HollowCircularProgressBar_Base",
}

local CachedAssets = {}
local CachedWLL = nil
local CachedSMClass = nil
local CachedWCClass = nil

local RingWorld = {
    WorldKey = nil,
    OuterActor = nil,
    InnerActor = nil,
    OuterWC = nil,
    InnerWC = nil,
    OuterWidget = nil,
    InnerWidget = nil,
    OuterRingImg = nil,
    OuterGlowImg = nil,
    OuterPoolImg = nil,
    InnerRingImg = nil,
    InnerFillImg = nil,
    OuterMID = nil,
    InnerMID = nil,
    IsWidgetMode = false,
    MeshRadius = 50.0,
    LastColorMode = nil,
    OuterYaw = 0.0,
    InnerYaw = 0.0,
}

local ProjHUD = { Visible = false }

local ActiveState = {
    Active = false,
    DownedPid = nil,
    RescuerPid = nil,
    DownedPawn = nil,
    Progress = 0.0,
    InRange = false,
    Boosting = false,
    DistMeters = 0.0,
    Extra = {},
    Radius = 210.0,
    LastUiUpdateAt = 0.0,
}

local COLOR_WAITING     = { R = 1.00, G = 0.10, B = 0.58, A = 0.76 }
local COLOR_PROX        = { R = 0.00, G = 0.94, B = 1.00, A = 0.82 }
local COLOR_FASTHOLD    = { R = 1.00, G = 0.86, B = 0.14, A = 0.88 }
local COLOR_ACCENT_CYAN = { R = 0.00, G = 0.94, B = 1.00, A = 0.68 }
local SCALAR_PROGRESS_PARAMS = { "Progress", "Percent", "Fill", "Value", "Alpha", "Amount" }
local MAT_COLOR_PARAMS = { "Color", "Tint", "EmissiveColor", "BaseColor", "PrimaryColor" }
local CachedParamFNames = {}
local CachedPelvisFName = nil

local function GetCachedFName(str)
    local fn = CachedParamFNames[str]
    if not fn then
        fn = FName(str)
        CachedParamFNames[str] = fn
    end
    return fn
end

function ReviveOverlay.Init(config, callbacks)
    Config = config or {}
    if callbacks and type(callbacks.IsP2MenuOpen) == "function" then
        IsP2MenuOpenFn = callbacks.IsP2MenuOpen
    end
    ViewportController.RegisterModWidget("ReviveOverlay", function() return ProjHUD.Widget end)
end

local function LoadCachedAsset(key)
    local cached = CachedAssets[key]
    if cached == false then return nil end
    if cached ~= nil and UObjectUtils.IsValid(cached) then
        return cached
    end
    local path = REVIVE_ASSETS[key]
    if not path then return nil end
    local obj = nil
    pcall(function() obj = StaticFindObject(path) end)
    if not UObjectUtils.IsValid(obj) and type(LoadAsset) == "function" then
        local pkg = path:match("^([^%.]+)%.") or path
        pcall(function() LoadAsset(pkg) end)
        pcall(function() LoadAsset(path) end)
        pcall(function() obj = StaticFindObject(path) end)
    end
    CachedAssets[key] = UObjectUtils.IsValid(obj) and obj or false
    return UObjectUtils.IsValid(obj) and obj or nil
end

local function GetWidgetLayoutLibrary()
    if UObjectUtils.IsValid(CachedWLL) then return CachedWLL end
    pcall(function() CachedWLL = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end)
    return UObjectUtils.IsValid(CachedWLL) and CachedWLL or nil
end

local function ApplyColorToMID(mid, color)
    if not (UObjectUtils.IsValid(mid) and color) then return end
    for _, pname in ipairs(MAT_COLOR_PARAMS) do
        pcall(function() mid:SetVectorParameterValue(GetCachedFName(pname), color) end)
    end
end

-- ============================================================================
-- 1. 3D WORLD-SPACE DISCO SPOTLIGHT & TARGETER REVIVE RINGS
-- ============================================================================

local function GetStaticMeshActorClass()
    if UObjectUtils.IsValid(CachedSMClass) then return CachedSMClass end
    pcall(function() CachedSMClass = StaticFindObject("/Script/Engine.StaticMeshActor") end)
    return UObjectUtils.IsValid(CachedSMClass) and CachedSMClass or nil
end

local function GetWidgetComponentClass()
    if UObjectUtils.IsValid(CachedWCClass) then return CachedWCClass end
    pcall(function() CachedWCClass = StaticFindObject("/Script/UMG.WidgetComponent") end)
    return UObjectUtils.IsValid(CachedWCClass) and CachedWCClass or nil
end

local function SpawnRingWidgetActor(world, loc, rot, drawPx, initScale, initColor, isInner)
    local smCls = GetStaticMeshActorClass()
    local wcCls = GetWidgetComponentClass()
    local p1Ctrl = SessionManager.GetP1()
    local cls = UITheme.GetUMGClasses()
    -- Use pure circular ring textures (avoid TargeterMain crosshair).
    local ringTex = UITheme.GetNativeTexture("CounterRing")
        or UITheme.GetNativeTexture("CounterRingMMS")
    local accentRingTex = UITheme.GetNativeTexture("CounterRingMMS") or ringTex
    local poolTex = UITheme.GetNativeTexture("HalftoneCircle")
        or UITheme.GetNativeTexture("HalftoneRadial")

    if not (UObjectUtils.IsValid(smCls) and UObjectUtils.IsValid(wcCls) and p1Ctrl
        and cls and UObjectUtils.IsValid(cls.Overlay) and UObjectUtils.IsValid(cls.Image) and UObjectUtils.IsValid(ringTex)) then
        Logger.Warn("ReviveOverlay", "SpawnRingWidgetActor missing prerequisites (sm=%s wc=%s p1=%s ringTex=%s)",
            tostring(UObjectUtils.IsValid(smCls)), tostring(UObjectUtils.IsValid(wcCls)),
            tostring(p1Ctrl ~= nil), tostring(UObjectUtils.IsValid(ringTex)))
        return nil, nil, nil, nil, nil, nil
    end

    local actor = world:SpawnActor(smCls, loc, rot)
    if not UObjectUtils.IsLive(actor) then
        Logger.Warn("ReviveOverlay", "SpawnRingWidgetActor: world:SpawnActor(StaticMeshActor) returned nil")
        return nil, nil, nil, nil, nil, nil
    end

    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)

    local smComp = nil
    pcall(function() smComp = actor.StaticMeshComponent end)
    if UObjectUtils.IsValid(smComp) then
        pcall(function() smComp:SetMobility(2) end)
        pcall(function() smComp:SetCollisionEnabled(0) end)
        pcall(function() smComp:SetCastShadow(false) end)
    end

    local okWidget, built = pcall(function()
        local uw = cls.WBL:Create(world, cls.Widget, p1Ctrl)
        if not (UObjectUtils.IsValid(uw) and UObjectUtils.IsValid(uw.WidgetTree)) then return nil end
        local wt = uw.WidgetTree

        local box = StaticConstructObject(cls.SizeBox, wt)
        pcall(function() box:SetWidthOverride(drawPx); box:SetHeightOverride(drawPx) end)
        wt.RootWidget = box

        local ov = StaticConstructObject(cls.Overlay, wt)
        box:AddChild(ov)

        local baseA = initColor.A or 0.74

        -- Layer 0: Subtle dark contrast ring on outer circle so neon glow pops on bright floors
        if not isInner then
            local halo = StaticConstructObject(cls.Image, wt)
            pcall(function()
                halo:SetBrushFromTexture(ringTex, false)
                halo:SetColorAndOpacity({ R = 0.02, G = 0.01, B = 0.05, A = 0.46 })
            end)
            local hSlot = ov:AddChildToOverlay(halo)
            pcall(function()
                hSlot:SetHorizontalAlignment(0)
                hSlot:SetVerticalAlignment(0)
                hSlot:SetPadding({ Left = 4.0, Top = 4.0, Right = 4.0, Bottom = 4.0 })
            end)
        end

        -- Layer 1: Semi-transparent neon disco floor pool (soft halftone radial glow inside the circle)
        local poolImg = nil
        if UObjectUtils.IsValid(poolTex) then
            poolImg = StaticConstructObject(cls.Image, wt)
            pcall(function()
                poolImg:SetBrushFromTexture(poolTex, false)
                poolImg:SetColorAndOpacity({
                    R = initColor.R,
                    G = initColor.G,
                    B = initColor.B,
                    A = isInner and (baseA * 0.28) or (baseA * 0.24),
                })
            end)
            local pSlot = ov:AddChildToOverlay(poolImg)
            local poolPad = isInner and 18.0 or 14.0
            pcall(function()
                pSlot:SetHorizontalAlignment(0)
                pSlot:SetVerticalAlignment(0)
                pSlot:SetPadding({ Left = poolPad, Top = poolPad, Right = poolPad, Bottom = poolPad })
            end)
        end

        -- Layer 2: Soft outer neon bloom ring (wider semi-transparent halo around the primary circle)
        local glowImg = nil
        if not isInner then
            glowImg = StaticConstructObject(cls.Image, wt)
            pcall(function()
                glowImg:SetBrushFromTexture(accentRingTex, false)
                glowImg:SetColorAndOpacity({
                    R = initColor.R,
                    G = initColor.G,
                    B = initColor.B,
                    A = baseA * 0.52,
                })
            end)
            local gSlot = ov:AddChildToOverlay(glowImg)
            pcall(function()
                gSlot:SetHorizontalAlignment(0)
                gSlot:SetVerticalAlignment(0)
                gSlot:SetPadding({ Left = 2.0, Top = 2.0, Right = 2.0, Bottom = 2.0 })
            end)
        end

        -- Layer 3: Crisp semi-transparent neon primary circle
        local img = StaticConstructObject(cls.Image, wt)
        pcall(function()
            img:SetBrushFromTexture(isInner and accentRingTex or ringTex, false)
            img:SetColorAndOpacity({
                R = initColor.R,
                G = initColor.G,
                B = initColor.B,
                A = isInner and math.min(0.92, baseA * 1.12) or baseA,
            })
        end)
        local iSlot = ov:AddChildToOverlay(img)
        local pad = isInner and 6.0 or 8.0
        pcall(function()
            iSlot:SetHorizontalAlignment(0)
            iSlot:SetVerticalAlignment(0)
            iSlot:SetPadding({ Left = pad, Top = pad, Right = pad, Bottom = pad })
        end)

        local wComp = actor:AddComponentByClass(
            wcCls,
            false,
            { Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 }, Translation = { X = 0.0, Y = 0.0, Z = 0.0 }, Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } },
            false
        )
        if not UObjectUtils.IsValid(wComp) then return nil end

        local sf = math.max(0.25, tonumber(initScale) or 1.0)
        pcall(function() wComp:SetMobility(2) end)
        if UObjectUtils.IsValid(smComp) then
            pcall(function() wComp:K2_AttachToComponent(smComp, FName("None"), 2, 2, 2, false) end)
        end
        pcall(function() wComp:SetCollisionEnabled(0) end)
        pcall(function() wComp:SetCastShadow(false) end)
        pcall(function() wComp:SetCullDistance(0.0); wComp.bNeverDistanceCull = true; wComp.bAllowCullDistanceVolume = false end)
        pcall(function() wComp:SetWidgetSpace(0) end)        -- EWidgetSpace::World
        pcall(function() wComp:SetTwoSided(true) end)
        pcall(function() wComp:SetBlendMode(2) end)          -- EWidgetBlendMode::Transparent
        pcall(function() wComp:SetDrawAtDesiredSize(false) end)
        pcall(function() wComp:SetDrawSize({ X = drawPx, Y = drawPx }) end)
        pcall(function() wComp:SetPivot({ X = 0.5, Y = 0.5 }) end)
        pcall(function() wComp:SetBackgroundColor({ R = 0.0, G = 0.0, B = 0.0, A = 0.0 }) end)
        pcall(function() wComp:K2_SetRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, false) end)
        pcall(function() wComp:K2_SetRelativeRotation({ Pitch = 90.0, Yaw = 0.0, Roll = 0.0 }, false, {}, false) end)
        pcall(function() wComp:SetWorldScale3D({ X = sf, Y = sf, Z = sf }) end)
        pcall(function() wComp:SetWidget(uw) end)
        pcall(function() wComp:SetVisibility(true, true) end)
        return { wComp = wComp, uw = uw, img = img, poolImg = poolImg, glowImg = glowImg }
    end)

    if okWidget and built and UObjectUtils.IsValid(built.wComp) and UObjectUtils.IsValid(built.img) then
        return actor, built.wComp, built.uw, built.img, built.poolImg, built.glowImg
    end

    if not okWidget then
        Logger.Warn("ReviveOverlay", "SpawnRingWidgetActor build error: %s", tostring(built))
    end
    SessionManager.DestroyActorSafely(actor)
    return nil, nil, nil, nil, nil, nil
end

local function SpawnRingMeshActor(world, loc, rot, meshObj, matObj)
    local smCls = GetStaticMeshActorClass()
    if not UObjectUtils.IsValid(smCls) then return nil, nil end

    local actor = world:SpawnActor(smCls, loc, rot)
    if not UObjectUtils.IsLive(actor) then return nil, nil end

    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)

    local mid = nil
    local comp = nil
    pcall(function() comp = actor.StaticMeshComponent end)
    if UObjectUtils.IsValid(comp) then
        pcall(function() comp:SetMobility(2) end) -- Movable
        pcall(function() comp:SetCollisionEnabled(0) end)
        pcall(function() comp:SetCastShadow(false) end)
        pcall(function() comp:SetStaticMesh(meshObj) end)

        -- Estimate unscaled radius in UU
        pcall(function()
            local b = comp:GetLocalBounds()
            if b and b.BoxExtent then
                local r = math.max(b.BoxExtent.X or 0.0, b.BoxExtent.Y or 0.0)
                if r > 5.0 then RingWorld.MeshRadius = r end
            end
        end)

        if UObjectUtils.IsValid(matObj) then
            pcall(function() mid = comp:CreateDynamicMaterialInstance(0, matObj) end)
            if not UObjectUtils.IsValid(mid) then
                pcall(function() comp:SetMaterial(0, matObj) end)
            end
        end
    end

    return actor, mid
end

function ReviveOverlay.DestroyWorldRings()
    if UObjectUtils.IsLive(RingWorld.OuterActor) then
        SessionManager.DestroyActorSafely(RingWorld.OuterActor)
    end
    if UObjectUtils.IsLive(RingWorld.InnerActor) then
        SessionManager.DestroyActorSafely(RingWorld.InnerActor)
    end
    RingWorld.OuterActor = nil
    RingWorld.InnerActor = nil
    RingWorld.OuterWC = nil
    RingWorld.InnerWC = nil
    RingWorld.OuterWidget = nil
    RingWorld.InnerWidget = nil
    RingWorld.OuterRingImg = nil
    RingWorld.OuterGlowImg = nil
    RingWorld.OuterPoolImg = nil
    RingWorld.InnerRingImg = nil
    RingWorld.InnerFillImg = nil
    RingWorld.OuterMID = nil
    RingWorld.InnerMID = nil
    RingWorld.IsWidgetMode = false
    RingWorld.WorldKey = nil
    RingWorld.LastColorMode = nil
    RingWorld.LastLoc = nil
end

local function EnsureWorldRings(world, loc, initRadius)
    local revCfg = Config.Revive or {}
    if revCfg.ShowWorldReviveCircle == false then return false end
    if not UObjectUtils.IsValid(world) then return false end

    local wKey = UObjectUtils.GetKey(world)
    if UObjectUtils.IsLive(RingWorld.OuterActor) and UObjectUtils.IsLive(RingWorld.InnerActor) and RingWorld.WorldKey == wKey then
        return true
    end

    ReviveOverlay.DestroyWorldRings()
    local rot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    local drawPx = 256.0
    local visScale = tonumber(revCfg.ReviveCircleVisualScale) or 0.92
    local startScale = ((math.max(120.0, tonumber(initRadius) or 260.0) * visScale) * 2.0) / drawPx

    -- Primary: Flat World-Space UWidgetComponent semi-transparent neon disco rings (pure circles, zero X)
    local outerA, outerWC, outerUW, outerImg, outerPoolImg, outerGlowImg = SpawnRingWidgetActor(world, loc, rot, drawPx, startScale, COLOR_WAITING, false)
    if UObjectUtils.IsLive(outerA) then
        local innerA, innerWC, innerUW, innerImg, innerFillImg = SpawnRingWidgetActor(
            world, { X = loc.X, Y = loc.Y, Z = loc.Z + 2.0 }, rot, drawPx, startScale * 0.28, COLOR_ACCENT_CYAN, true
        )
        if UObjectUtils.IsLive(innerA) then
            RingWorld.WorldKey = wKey
            RingWorld.OuterActor = outerA
            RingWorld.InnerActor = innerA
            RingWorld.OuterWC = outerWC
            RingWorld.InnerWC = innerWC
            RingWorld.OuterWidget = outerUW
            RingWorld.InnerWidget = innerUW
            RingWorld.OuterRingImg = outerImg
            RingWorld.OuterGlowImg = outerGlowImg
            RingWorld.OuterPoolImg = outerPoolImg
            RingWorld.InnerRingImg = innerImg
            RingWorld.InnerFillImg = innerFillImg
            RingWorld.IsWidgetMode = true
            RingWorld.LastColorMode = nil
            Logger.Info("ReviveOverlay", "Spawned 3D Widget revive circle (radius=%.0f, scale=%.2f).",
                tonumber(initRadius) or 260.0, startScale)
            return true
        end
        SessionManager.DestroyActorSafely(outerA)
    end

    -- Fallback: StaticMeshActor FX ring
    local meshObj = LoadCachedAsset("RingMesh") or LoadCachedAsset("FallbackDisc")
    if not UObjectUtils.IsValid(meshObj) then
        Logger.Warn("ReviveOverlay", "Both Widget and Mesh revive ring spawns failed!")
        return false
    end

    local outerMat = LoadCachedAsset("OuterMat") or LoadCachedAsset("OuterMatAlt")
    local innerMat = LoadCachedAsset("InnerMat") or LoadCachedAsset("InnerMatAlt") or outerMat

    local mOuterA, outerMID = SpawnRingMeshActor(world, loc, rot, meshObj, outerMat)
    if not UObjectUtils.IsLive(mOuterA) then return false end

    local mInnerA, innerMID = SpawnRingMeshActor(world, { X = loc.X, Y = loc.Y, Z = loc.Z + 2.0 }, rot, meshObj, innerMat)
    if not UObjectUtils.IsLive(mInnerA) then
        SessionManager.DestroyActorSafely(mOuterA)
        return false
    end

    RingWorld.WorldKey = wKey
    RingWorld.OuterActor = mOuterA
    RingWorld.InnerActor = mInnerA
    RingWorld.OuterMID = outerMID
    RingWorld.InnerMID = innerMID
    RingWorld.IsWidgetMode = false
    RingWorld.LastColorMode = nil
    Logger.Info("ReviveOverlay", "Spawned 3D Fallback Mesh revive circle.")
    return true
end

local function GetDownedBodyFloorLocation(pawn)
    local loc = nil
    pcall(function() loc = pawn:K2_GetActorLocation() end)
    if not loc then return nil end

    local halfH = 88.0
    pcall(function()
        if UObjectUtils.IsValid(pawn.CapsuleComponent) then
            local ch = pawn.CapsuleComponent:GetScaledCapsuleHalfHeight()
            if type(ch) == "number" and ch > 15.0 then halfH = ch end
        end
    end)

    local cx, cy = loc.X, loc.Y
    pcall(function()
        if UObjectUtils.IsValid(pawn.Mesh) then
            if not CachedPelvisFName then CachedPelvisFName = FName("pelvis") end
            local pel = pawn.Mesh:GetSocketLocation(CachedPelvisFName)
            if pel and (pel.X ~= 0.0 or pel.Y ~= 0.0) then
                local dx, dy = pel.X - loc.X, pel.Y - loc.Y
                if (dx * dx + dy * dy) <= (180.0 * 180.0) then
                    cx, cy = pel.X, pel.Y
                end
            end
        end
    end)

    return { X = cx, Y = cy, Z = loc.Z - halfH + 4.5 }
end

local function UpdateWorldRings(dt, burst)
    local pawn = ActiveState.DownedPawn
    local inGameplay, world = UObjectUtils.IsGameplayWorld()
    if not (inGameplay and UObjectUtils.IsValid(world) and UObjectUtils.IsLive(pawn)) then
        ReviveOverlay.DestroyWorldRings()
        return
    end

    local floorLoc = burst and RingWorld.LastLoc or GetDownedBodyFloorLocation(pawn)
    if not floorLoc then return end
    RingWorld.LastLoc = floorLoc

    if burst and not UObjectUtils.IsLive(RingWorld.OuterActor) then return end
    if not EnsureWorldRings(world, floorLoc, ActiveState.Radius or 260.0) then return end

    local revCfg = Config.Revive or {}
    local visScale = tonumber(revCfg.ReviveCircleVisualScale) or 0.92
    local opacityMul = math.max(0.35, math.min(0.92, tonumber(revCfg.ReviveCircleOpacity) or 0.72))
    local radius = (ActiveState.Radius or 260.0) * visScale
    local stepDt = (type(dt) == "number" and dt > 0.0) and math.min(0.10, dt) or 0.016
    local outerSpeed = ActiveState.InRange and 42.0 or 20.0
    local innerSpeed = (ActiveState.InRange and ActiveState.Boosting) and 175.0 or (ActiveState.InRange and 92.0 or 32.0)
    RingWorld.OuterYaw = (RingWorld.OuterYaw + outerSpeed * stepDt) % 360.0
    RingWorld.InnerYaw = (RingWorld.InnerYaw - innerSpeed * stepDt) % 360.0

    -- Smooth 128 BPM disco beat pulse + dynamic inner ring expansion (0.24 -> 1.00 as progress charges)
    local now = os.clock()
    local beatSin = math.sin(now * 6.7)
    local beatPulse = 1.0 + 0.032 * beatSin
    local p = burst and 1.0 or math.max(0.0, math.min(1.0, ActiveState.Progress or 0.0))
    local grow = burst and (1.0 + 0.45 * GameUI.EaseOutCubic(burst)) or 1.0
    radius = radius * grow

    pcall(function()
        RingWorld.OuterActor:K2_SetActorLocationAndRotation(floorLoc, { Pitch = 0.0, Yaw = RingWorld.OuterYaw, Roll = 0.0 }, false, {}, false)
        RingWorld.InnerActor:K2_SetActorLocationAndRotation({ X = floorLoc.X, Y = floorLoc.Y, Z = floorLoc.Z + 2.0 }, { Pitch = 0.0, Yaw = RingWorld.InnerYaw, Roll = 0.0 }, false, {}, false)
    end)

    if RingWorld.IsWidgetMode then
        local outerWScale = ((radius * 2.0) / 256.0) * (1.0 + 0.018 * beatSin)
        local innerFrac = ActiveState.InRange and (0.26 + 0.74 * p) or (0.22 + 0.70 * p + 0.04 * (0.5 + 0.5 * beatSin))
        local innerWScale = outerWScale * innerFrac * beatPulse
        pcall(function()
            if UObjectUtils.IsValid(RingWorld.OuterWC) then
                RingWorld.OuterWC:SetWorldScale3D({ X = outerWScale, Y = outerWScale, Z = outerWScale })
            end
            if UObjectUtils.IsValid(RingWorld.InnerWC) then
                RingWorld.InnerWC:SetWorldScale3D({ X = innerWScale, Y = innerWScale, Z = innerWScale })
            end
        end)
    else
        local meshR = math.max(10.0, RingWorld.MeshRadius or 50.0)
        local outerScale = radius / meshR
        local innerScale = outerScale * (0.24 + 0.76 * p) * beatPulse
        pcall(function()
            RingWorld.OuterActor:SetActorScale3D({ X = outerScale, Y = outerScale, Z = 1.0 })
            RingWorld.InnerActor:SetActorScale3D({ X = innerScale, Y = innerScale, Z = 1.15 })
        end)
    end

    local colorMode = burst and "Burst"
        or ((ActiveState.InRange and ActiveState.Boosting) and "Hold" or (ActiveState.InRange and "Prox" or "Wait"))
    if burst then opacityMul = opacityMul * (1.0 - burst) end
    if colorMode ~= RingWorld.LastColorMode or burst then
        RingWorld.LastColorMode = colorMode
        local base = (colorMode == "Hold" or colorMode == "Burst") and COLOR_FASTHOLD or ((colorMode == "Prox") and COLOR_PROX or COLOR_WAITING)
        local c = { R = base.R, G = base.G, B = base.B, A = math.min(0.90, opacityMul * 1.08) }
        local glowCol = { R = base.R, G = base.G, B = base.B, A = opacityMul * 0.55 }
        local poolCol = { R = base.R, G = base.G, B = base.B, A = opacityMul * 0.26 }
        local ic = (colorMode == "Wait")
            and { R = 0.00, G = 0.94, B = 1.00, A = math.min(0.86, opacityMul * 1.10) }
            or  { R = base.R, G = base.G, B = base.B, A = math.min(0.94, opacityMul * 1.22) }
        local iFill = { R = ic.R, G = ic.G, B = ic.B, A = opacityMul * (colorMode == "Wait" and 0.20 or 0.30) }
        if RingWorld.IsWidgetMode then
            if UObjectUtils.IsValid(RingWorld.OuterRingImg) then pcall(function() RingWorld.OuterRingImg:SetColorAndOpacity(c) end) end
            if UObjectUtils.IsValid(RingWorld.OuterGlowImg) then pcall(function() RingWorld.OuterGlowImg:SetColorAndOpacity(glowCol) end) end
            if UObjectUtils.IsValid(RingWorld.OuterPoolImg) then pcall(function() RingWorld.OuterPoolImg:SetColorAndOpacity(poolCol) end) end
            if UObjectUtils.IsValid(RingWorld.InnerRingImg) then pcall(function() RingWorld.InnerRingImg:SetColorAndOpacity(ic) end) end
            if UObjectUtils.IsValid(RingWorld.InnerFillImg) then pcall(function() RingWorld.InnerFillImg:SetColorAndOpacity(iFill) end) end
        else
            ApplyColorToMID(RingWorld.OuterMID, c)
            ApplyColorToMID(RingWorld.InnerMID, ic)
        end
    end
end

-- ============================================================================
-- 2. SCREEN HUD
-- Body marker in the rescuer's view (progress dial over the body, edge arrow when off screen)
-- and a banner in the downed player's own view (status, get-up prompt, progress).
-- ============================================================================

local INK      = { R = 0.016, G = 0.008, B = 0.030, A = 0.92 }
local WHITE    = UITheme.Colors.TextPrimary
local MUTED    = { R = 0.80, G = 0.76, B = 0.88, A = 0.78 }
local PINK     = UITheme.Colors.Magenta
local YELLOW   = UITheme.Colors.Gold
local CYAN     = UITheme.Colors.Cyan

local MARKER_AREA = 84.0
local MARKER_DISC = 54.0
local INTRO_TIME  = 0.28
local BURST_TIME  = 0.40
local OUTRO_TIME  = 1.70

local Outro = { Active = false, StartAt = 0.0, BySelf = false, Pid = nil }
local IntroAt = 0.0
local TextCache = {}

local function SetTextCached(widget, key, str)
    if TextCache[key] == str then return end
    TextCache[key] = str
    UITheme.SetText(widget, str)
end

local function SetColorCached(widget, key, color, isText)
    if TextCache[key] == color then return end
    TextCache[key] = color
    if isText then UITheme.SetTextColor(widget, color) else UITheme.SetFill(widget, color) end
end

local function UsesKeyboard(pid)
    return pid == 0 and InputRouting.OffsetGamepad == true
end

local function FamilyFor(pid)
    if UsesKeyboard(pid) then return "Keyboard" end
    return GameUI.GetPadFamily(SessionManager.GetController(pid))
end

local function PlayerTag(pid)
    return (pid == 1) and "P2" or "P1"
end

function ReviveOverlay.DestroyHUD()
    if UObjectUtils.IsValid(ProjHUD.Widget) then
        pcall(function() ProjHUD.Widget:RemoveFromParent() end)
    end
    for k in pairs(ProjHUD) do ProjHUD[k] = nil end
    ProjHUD.Visible = false
    TextCache = {}
end

function ReviveOverlay.HideHUDOnly()
    if UObjectUtils.IsValid(ProjHUD.Widget) and ProjHUD.Visible then
        pcall(function() ProjHUD.Widget:SetVisibility(2) end)
        ProjHUD.Visible = false
    end
    ProjHUD.SmoothedPosX = nil
    ProjHUD.SmoothedPosY = nil
end

function ReviveOverlay.Hide()
    ActiveState.Active = false
    if Outro.Active then return end -- let the success burst finish on its own
    ReviveOverlay.DestroyWorldRings()
    ReviveOverlay.HideHUDOnly()
end

function ReviveOverlay.Destroy()
    ActiveState.Active = false
    ActiveState.DownedPawn = nil
    Outro.Active = false
    ReviveOverlay.DestroyWorldRings()
    ReviveOverlay.DestroyHUD()
end

local function AddCentered(ov, child)
    local s = ov:AddChildToOverlay(child)
    pcall(function() s:SetHorizontalAlignment(2); s:SetVerticalAlignment(2) end)
    return s
end

local function AddFilled(ov, child, pad)
    local s = ov:AddChildToOverlay(child)
    pcall(function()
        s:SetHorizontalAlignment(0); s:SetVerticalAlignment(0)
        if pad then s:SetPadding({ Left = pad, Top = pad, Right = pad, Bottom = pad }) end
    end)
    return s
end

local function BuildBar(wt, cls, parentV, width, height)
    local box = StaticConstructObject(cls.SizeBox, wt)
    pcall(function() box:SetWidthOverride(width); box:SetHeightOverride(height) end)
    local s = parentV:AddChildToVerticalBox(box)
    pcall(function() s:SetHorizontalAlignment(2); s:SetPadding({ Left = 0, Top = 6, Right = 0, Bottom = 0 }) end)
    local track = StaticConstructObject(cls.Border, wt)
    UITheme.StyleDiscoFrame(track, UITheme.Colors.TrackDark, nil, 0.0, 1.5)
    track:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    box:AddChild(track)
    local h = StaticConstructObject(cls.HBox, wt)
    track:SetContent(h)
    local fill = StaticConstructObject(cls.Border, wt)
    UITheme.StyleDiscoFrame(fill, PINK, nil, 0.0, 1.5)
    fill:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    local fillSlot = h:AddChildToHorizontalBox(fill)
    local empty = StaticConstructObject(cls.Border, wt)
    UITheme.SetFill(empty, UITheme.Colors.Transparent)
    empty:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    local emptySlot = h:AddChildToHorizontalBox(empty)
    return { Fill = fill, FillSlot = fillSlot, EmptySlot = emptySlot }
end

local function SetBar(bar, frac)
    if not bar then return end
    frac = math.max(0.0, math.min(1.0, frac or 0.0))
    pcall(function() bar.FillSlot:SetSize({ Value = math.max(0.0001, frac), SizeRule = 1 }) end)
    pcall(function() bar.EmptySlot:SetSize({ Value = math.max(0.0001, 1.0 - frac), SizeRule = 1 }) end)
end

local function EnsureHUDBuilt(ownerPC)
    local inGameplay, world = UObjectUtils.IsGameplayWorld()
    if not (inGameplay and UObjectUtils.IsValid(world) and UObjectUtils.IsLive(ownerPC)) then return false end

    if UObjectUtils.IsValid(ProjHUD.Widget)
        and UObjectUtils.Same(ProjHUD.OwnerPC, ownerPC)
        and UObjectUtils.Same(ProjHUD.World, world) then
        return true
    end

    ReviveOverlay.DestroyHUD()
    local cls = UITheme.GetUMGClasses()
    if not (cls and UObjectUtils.IsValid(cls.Canvas) and UObjectUtils.IsValid(cls.Image)) then
        Logger.Warn("ReviveOverlay", "UMG classes unavailable; revive HUD skipped.")
        return false
    end

    local ok, built = pcall(function()
        local uw = cls.WBL:Create(world, cls.Widget, ownerPC)
        if not (UObjectUtils.IsValid(uw) and UObjectUtils.IsValid(uw.WidgetTree)) then return false end
        local wt = uw.WidgetTree
        local root = StaticConstructObject(cls.Canvas, wt)
        wt.RootWidget = root
        local revCfg = Config.Revive or {}

        -- Body marker -------------------------------------------------------
        local mV = StaticConstructObject(cls.VBox, wt)
        local mSlot = root:AddChildToCanvas(mV)
        mSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
        pcall(function() mSlot:SetAlignment({ X = 0.5, Y = 0.35 }) end)
        pcall(function() mSlot:SetAutoSize(true) end)
        pcall(function() mV:SetRenderTransformPivot({ X = 0.5, Y = 0.35 }) end)

        local area = StaticConstructObject(cls.SizeBox, wt)
        pcall(function() area:SetWidthOverride(MARKER_AREA); area:SetHeightOverride(MARKER_AREA) end)
        local aS = mV:AddChildToVerticalBox(area)
        pcall(function() aS:SetHorizontalAlignment(2) end)
        local aOv = StaticConstructObject(cls.Overlay, wt)
        area:AddChild(aOv)

        -- Edge arrow orbits the dial and points at the body when it is off screen.
        local arrowLayer = StaticConstructObject(cls.Overlay, wt)
        AddFilled(aOv, arrowLayer)
        pcall(function() arrowLayer:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
        local arrowBox, arrowImg, arrowOk = GameUI.Image(wt, cls, "ArrowRight", 16, 16, WHITE)
        if not arrowOk then
            local t = GameUI.Text(wt, cls, ">", 16, UITheme.Fonts.Primary, WHITE)
            arrowBox = t
        end
        local arS = arrowLayer:AddChildToOverlay(arrowBox)
        pcall(function() arS:SetHorizontalAlignment(3); arS:SetVerticalAlignment(2) end)

        local disc = StaticConstructObject(cls.SizeBox, wt)
        pcall(function() disc:SetWidthOverride(MARKER_DISC); disc:SetHeightOverride(MARKER_DISC) end)
        AddCentered(aOv, disc)
        local dOv = StaticConstructObject(cls.Overlay, wt)
        disc:AddChild(dOv)

        local back = StaticConstructObject(cls.Border, wt)
        UITheme.StyleDiscoFrame(back, INK, PINK, 2.0, MARKER_DISC * 0.5)
        AddFilled(dOv, back)

        local spinImg = nil
        local ringTex = UITheme.GetNativeTexture("CounterRing") or UITheme.GetNativeTexture("CounterRingMMS")
        if UObjectUtils.IsValid(ringTex) then
            spinImg = StaticConstructObject(cls.Image, wt)
            pcall(function()
                spinImg:SetBrushFromTexture(ringTex, false)
                spinImg:SetColorAndOpacity({ R = PINK.R, G = PINK.G, B = PINK.B, A = 0.55 })
                spinImg:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
            end)
            AddFilled(dOv, spinImg, 1)
        end

        local radialImg, radialMID = nil, nil
        local radialMat = LoadCachedAsset("RadialMat") or LoadCachedAsset("RadialMatAlt")
        if UObjectUtils.IsValid(radialMat) then
            radialImg = StaticConstructObject(cls.Image, wt)
            pcall(function()
                radialImg:SetBrushFromMaterial(radialMat)
                radialMID = radialImg:GetDynamicMaterial()
            end)
            AddFilled(dOv, radialImg, 4)
        end

        local heartBox, heartImg, heartOk = GameUI.Image(wt, cls, "HeartFull", 22, 22, PINK)
        if heartOk then
            pcall(function() heartImg:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
            AddCentered(dOv, heartBox)
        end
        local pctTxt = GameUI.Text(wt, cls, "", 12, UITheme.Fonts.Primary, WHITE, 1)
        AddCentered(dOv, pctTxt)
        GameUI.Show(pctTxt, not heartOk)

        -- Tag under the dial: [P2] 12m  /  [D-pad] DANCE TO SPEED UP
        local tag = StaticConstructObject(cls.Border, wt)
        UITheme.StyleDiscoFrame(tag, INK, nil, 0.0, 2.0)
        tag:SetPadding({ Left = 0, Top = 0, Right = 8, Bottom = 0 })
        UITheme.ApplyNativeSkew(tag, -8.0)
        local tS = mV:AddChildToVerticalBox(tag)
        pcall(function() tS:SetHorizontalAlignment(2); tS:SetPadding({ Left = 0, Top = -6, Right = 0, Bottom = 0 }) end)
        local tagH = StaticConstructObject(cls.HBox, wt)
        tag:SetContent(tagH)
        local badge = StaticConstructObject(cls.Border, wt)
        UITheme.SetFill(badge, PINK)
        badge:SetPadding({ Left = 6, Top = 1, Right = 6, Bottom = 1 })
        local badgeTxt = GameUI.Text(wt, cls, "P2", 12, UITheme.Fonts.Primary, INK)
        badge:SetContent(badgeTxt)
        local bS = tagH:AddChildToHorizontalBox(badge)
        pcall(function() bS:SetVerticalAlignment(0); bS:SetPadding({ Left = 0, Top = 0, Right = 7, Bottom = 0 }) end)
        local tagTxt = GameUI.Text(wt, cls, "", 12, UITheme.Fonts.Secondary, WHITE)
        local ttS = tagH:AddChildToHorizontalBox(tagTxt)
        pcall(function() ttS:SetVerticalAlignment(2) end)
        local tagPrompt = GameUI.Prompt(wt, cls, 20)
        local tpS = tagH:AddChildToHorizontalBox(tagPrompt.Box)
        pcall(function() tpS:SetVerticalAlignment(2); tpS:SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 2 }) end)

        -- Downed banner -----------------------------------------------------
        local bV = StaticConstructObject(cls.VBox, wt)
        local bSlot = root:AddChildToCanvas(bV)
        bSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
        pcall(function() bSlot:SetAlignment({ X = 0.5, Y = 0.5 }) end)
        pcall(function() bSlot:SetAutoSize(true) end)
        pcall(function() bV:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)

        local plate = StaticConstructObject(cls.Border, wt)
        UITheme.StyleDiscoFrame(plate, INK, PINK, 2.0, 3.0)
        plate:SetPadding({ Left = 26, Top = 8, Right = 26, Bottom = 10 })
        UITheme.ApplyNativeSkew(plate, -8.0)
        local pS = bV:AddChildToVerticalBox(plate)
        pcall(function() pS:SetHorizontalAlignment(2) end)
        local pv = StaticConstructObject(cls.VBox, wt)
        plate:SetContent(pv)

        local title = GameUI.Text(wt, cls, "", 24, UITheme.Fonts.Primary, PINK, 1)
        GameUI.SetLetterSpacing(title, 60)
        local tiS = pv:AddChildToVerticalBox(title)
        pcall(function() tiS:SetHorizontalAlignment(2) end)
        local status = GameUI.Text(wt, cls, "", 13, UITheme.Fonts.Secondary, MUTED, 1)
        local stS = pv:AddChildToVerticalBox(status)
        pcall(function() stS:SetHorizontalAlignment(2); stS:SetPadding({ Left = 0, Top = 1, Right = 0, Bottom = 0 }) end)
        local prompt = GameUI.Prompt(wt, cls, 24)
        local prS = pv:AddChildToVerticalBox(prompt.Box)
        pcall(function() prS:SetHorizontalAlignment(2); prS:SetPadding({ Left = 0, Top = 5, Right = 0, Bottom = 0 }) end)
        pcall(function() prompt.Box:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
        local bar = BuildBar(wt, cls, pv, 236.0, 5.0)

        ViewportController.RehostingGuard = true
        uw:AddToViewport(9940)
        ViewportController.RehostingGuard = false
        pcall(function() uw:SetVisibility(2) end)

        ProjHUD.Widget = uw
        ProjHUD.OwnerPC = ownerPC
        ProjHUD.World = world
        ProjHUD.MarkerSlot = mSlot
        ProjHUD.Marker = mV
        ProjHUD.ArrowLayer = arrowLayer
        ProjHUD.Back = back
        ProjHUD.SpinImg = spinImg
        ProjHUD.RadialImg = radialImg
        ProjHUD.RadialMID = radialMID
        ProjHUD.HeartImg = heartOk and heartImg or nil
        ProjHUD.PctText = pctTxt
        ProjHUD.Badge = badge
        ProjHUD.BadgeText = badgeTxt
        ProjHUD.TagText = tagTxt
        ProjHUD.TagPrompt = tagPrompt
        ProjHUD.BannerSlot = bSlot
        ProjHUD.Banner = bV
        ProjHUD.Plate = plate
        ProjHUD.Title = title
        ProjHUD.Status = status
        ProjHUD.Prompt = prompt
        ProjHUD.Bar = bar
        ProjHUD.Visible = false
        ProjHUD.ShowRadial = revCfg.ShowProjectedReviveRing ~= false
        return true
    end)

    ViewportController.RehostingGuard = false
    if not ok then
        Logger.Warn("ReviveOverlay", "Revive HUD build error: %s", tostring(built))
        return false
    end
    return built == true
end

-- Viewport size in widget units plus the DPI scale.
local function GetViewport(pc)
    local wll = GetWidgetLayoutLibrary()
    local vp, scale = { X = 1920.0, Y = 1080.0 }, 1.0
    if UObjectUtils.IsValid(wll) then
        pcall(function()
            local s = wll:GetViewportScale(pc)
            if type(s) == "number" and s > 0.05 then scale = s end
        end)
        pcall(function()
            local sz = wll:GetViewportSize(pc)
            if sz and type(sz.X) == "number" and sz.X > 100.0 then vp = { X = sz.X / scale, Y = sz.Y / scale } end
        end)
    end
    return vp, scale, wll
end

-- The screen rectangle a player sees (their half in split screen).
local function ViewRect(pid, vp, isSplit)
    if isSplit then
        local eff = ViewportController.GetEffectiveScreenMode()
        if eff == 0 then
            local h = vp.Y * 0.5
            if pid == 1 then return 0.0, h, vp.X, vp.Y end
            return 0.0, 0.0, vp.X, h
        elseif eff == 1 then
            local w = vp.X * 0.5
            if pid == 1 then return w, 0.0, vp.X, vp.Y end
            return 0.0, 0.0, w, vp.Y
        end
    end
    return 0.0, 0.0, vp.X, vp.Y
end

local function Project(viewerPC, loc, scale, wll)
    if UObjectUtils.IsValid(wll) then
        local out = { X = 0.0, Y = 0.0 }
        local ok, onScr, ret = pcall(function()
            return wll:ProjectWorldLocationToWidgetPosition(viewerPC, loc, out, false)
        end)
        local pos = (type(ret) == "table" and type(ret.X) == "number") and ret or out
        if ok and onScr == true and type(pos.X) == "number" and (math.abs(pos.X) > 1.0 or math.abs(pos.Y) > 1.0) then
            return pos.X, pos.Y, true
        end
    end
    local out = { X = 0.0, Y = 0.0 }
    local ok, onScr, ret = pcall(function() return viewerPC:ProjectWorldLocationToScreen(loc, out, false) end)
    local scr = (type(ret) == "table" and type(ret.X) == "number") and ret or out
    if ok and onScr == true and type(scr.X) == "number" and (math.abs(scr.X) > 1.0 or math.abs(scr.Y) > 1.0) then
        return scr.X / scale, scr.Y / scale, true
    end
    return nil, nil, false
end

-- Direction to a world point in screen terms, from the camera's yaw (used when the point is behind).
local function CameraRelativeDir(viewerPC, loc)
    local dx, dy = 0.0, 1.0
    pcall(function()
        local pcm = viewerPC.PlayerCameraManager
        local cam = pcm:GetCameraLocation()
        local rot = pcm:GetCameraRotation()
        local yaw = math.rad(rot.Yaw or 0.0)
        local wx, wy = loc.X - cam.X, loc.Y - cam.Y
        local fwd = wx * math.cos(yaw) + wy * math.sin(yaw)
        local right = -wx * math.sin(yaw) + wy * math.cos(yaw)
        local len = math.sqrt(fwd * fwd + right * right)
        if len > 1.0 then dx, dy = right / len, -fwd / len end
    end)
    return dx, dy
end

-- Marker position in the rescuer's view: above the body, or pinned to the edge with an angle.
local function PlaceMarker(viewerPC, pawn, rescuerPid, isSplit)
    local vp, scale, wll = GetViewport(viewerPC)
    local x0, y0, x1, y1 = ViewRect(rescuerPid, vp, isSplit)
    local mx, myTop, myBot = 52.0, 46.0, 70.0
    local cx, cy = (x0 + x1) * 0.5, (y0 + y1) * 0.5

    local floorLoc = GetDownedBodyFloorLocation(pawn)
    if not floorLoc then return cx, cy, false, 0.0 end
    local target = { X = floorLoc.X, Y = floorLoc.Y, Z = floorLoc.Z + 120.0 }
    local px, py, inFront = Project(viewerPC, target, scale, wll)

    if inFront and px >= x0 + mx and px <= x1 - mx and py >= y0 + myTop and py <= y1 - myBot then
        return px, py, true, 0.0
    end

    local dx, dy
    if inFront then
        dx, dy = px - cx, py - cy
        local len = math.sqrt(dx * dx + dy * dy)
        if len < 1.0 then dx, dy = 0.0, 1.0 else dx, dy = dx / len, dy / len end
    else
        dx, dy = CameraRelativeDir(viewerPC, target)
    end
    local hx = math.max(10.0, (x1 - x0) * 0.5 - mx)
    local hyUp = math.max(10.0, (y1 - y0) * 0.5 - myTop)
    local hyDown = math.max(10.0, (y1 - y0) * 0.5 - myBot)
    local tx = (math.abs(dx) > 0.0001) and (hx / math.abs(dx)) or math.huge
    local ty = (math.abs(dy) > 0.0001) and (((dy < 0) and hyUp or hyDown) / math.abs(dy)) or math.huge
    local t = math.min(tx, ty)
    return cx + dx * t, cy + dy * t, false, math.deg(math.atan(dy, dx))
end

local function BannerPosition(downedPid, viewerPC, isSplit)
    local vp = GetViewport(viewerPC)
    local x0, y0, x1, y1 = ViewRect(downedPid, vp, isSplit)
    return (x0 + x1) * 0.5, y0 + (y1 - y0) * 0.22
end

local function ShowHUD()
    if not ProjHUD.Visible then
        pcall(function() ProjHUD.Widget:SetVisibility(3) end)
        ProjHUD.Visible = true
    end
end

local function ApplyMarkerAccent(accent, now, spinSpeed, frac)
    if UObjectUtils.IsValid(ProjHUD.SpinImg) then
        pcall(function()
            ProjHUD.SpinImg:SetRenderTransformAngle((now * spinSpeed) % 360.0)
            ProjHUD.SpinImg:SetColorAndOpacity({ R = accent.R, G = accent.G, B = accent.B, A = 0.55 })
        end)
    end
    if UObjectUtils.IsValid(ProjHUD.RadialMID) then
        for _, sp in ipairs(SCALAR_PROGRESS_PARAMS) do
            pcall(function() ProjHUD.RadialMID:SetScalarParameterValue(GetCachedFName(sp), frac) end)
        end
        ApplyColorToMID(ProjHUD.RadialMID, accent)
    end
    if TextCache.MarkerAccent ~= accent then
        TextCache.MarkerAccent = accent
        UITheme.SetOutlineColor(ProjHUD.Back, accent, 2.0)
        UITheme.SetFill(ProjHUD.Badge, accent)
        if UObjectUtils.IsValid(ProjHUD.HeartImg) then GameUI.Tint(ProjHUD.HeartImg, accent) end
    end
end

local function UpdateHUD(now, dt)
    local revCfg = Config.Revive or {}
    if revCfg.ShowReviveUI == false then
        ReviveOverlay.HideHUDOnly()
        return
    end
    local p1Ctrl = SessionManager.GetP1()
    if not (p1Ctrl and EnsureHUDBuilt(p1Ctrl)) then return end
    ShowHUD()

    local isSplit = ViewportController.IsSplitScreenActive()
    local downedPid = ActiveState.DownedPid or 1
    local rescuerPid = ActiveState.RescuerPid or ((downedPid == 0) and 1 or 0)
    local viewerPC = isSplit and SessionManager.GetController(rescuerPid) or p1Ctrl
    if not UObjectUtils.IsLive(viewerPC) then viewerPC = p1Ctrl end
    local x = ActiveState.Extra or {}
    local frac = math.max(0.0, math.min(1.0, ActiveState.Progress or 0.0))
    local boosting = ActiveState.InRange and ActiveState.Boosting
    local mashing = x.Mashing == true
    local accent = (boosting or mashing) and YELLOW or (ActiveState.InRange and CYAN or PINK)
    local intro = GameUI.EaseOutBack((now - IntroAt) / INTRO_TIME)

    -- Marker
    local tx, ty, onScreen, angle = PlaceMarker(viewerPC, ActiveState.DownedPawn, rescuerPid, isSplit)
    if ProjHUD.SmoothedPosX == nil then
        ProjHUD.SmoothedPosX, ProjHUD.SmoothedPosY = tx, ty
    else
        local ddx, ddy = tx - ProjHUD.SmoothedPosX, ty - ProjHUD.SmoothedPosY
        if (ddx * ddx + ddy * ddy) > (420.0 * 420.0) then
            ProjHUD.SmoothedPosX, ProjHUD.SmoothedPosY = tx, ty
        else
            local a = 1.0 - math.exp(-18.0 * math.min(0.10, math.max(0.001, dt or 0.016)))
            ProjHUD.SmoothedPosX = ProjHUD.SmoothedPosX + ddx * a
            ProjHUD.SmoothedPosY = ProjHUD.SmoothedPosY + ddy * a
        end
    end
    pcall(function() ProjHUD.MarkerSlot:SetPosition({ X = ProjHUD.SmoothedPosX, Y = ProjHUD.SmoothedPosY }) end)
    local beat = 1.0 + (boosting and 0.06 or 0.025) * math.abs(math.sin(now * (boosting and 9.0 or 4.2)))
    local mScale = (0.6 + 0.4 * intro) * beat
    pcall(function()
        ProjHUD.Marker:SetRenderScale({ X = mScale, Y = mScale })
        ProjHUD.Marker:SetRenderOpacity(math.min(1.0, (now - IntroAt) / INTRO_TIME))
    end)
    GameUI.Show(ProjHUD.ArrowLayer, not onScreen, false)
    if not onScreen then
        pcall(function() ProjHUD.ArrowLayer:SetRenderTransformAngle(angle) end)
    end
    ApplyMarkerAccent(accent, now, ActiveState.InRange and (boosting and 260.0 or 120.0) or 40.0,
        ProjHUD.ShowRadial and frac or 0.0)
    if UObjectUtils.IsValid(ProjHUD.HeartImg) then
        local hs = 1.0 + 0.16 * math.abs(math.sin(now * (ActiveState.InRange and 8.0 or 3.6)))
        pcall(function() ProjHUD.HeartImg:SetRenderScale({ X = hs, Y = hs }) end)
    end

    -- Banner placement in the downed player's view, animated every frame.
    local bx, by = BannerPosition(downedPid, SessionManager.GetController(downedPid) or p1Ctrl, isSplit)
    local bScale = 0.85 + 0.15 * intro
    pcall(function()
        ProjHUD.BannerSlot:SetPosition({ X = bx, Y = by })
        ProjHUD.Banner:SetRenderScale({ X = bScale, Y = bScale })
        ProjHUD.Banner:SetRenderOpacity(math.min(1.0, (now - IntroAt) / INTRO_TIME))
    end)

    -- Text at ~20 Hz
    if (now - (ActiveState.LastUiUpdateAt or 0.0)) < 0.05 then return end
    ActiveState.LastUiUpdateAt = now

    local dTag, rTag = PlayerTag(downedPid), PlayerTag(rescuerPid)
    local dist = ActiveState.DistMeters or 0.0
    SetTextCached(ProjHUD.BadgeText, "Badge", dTag)
    SetTextCached(ProjHUD.PctText, "Pct", string.format("%d", math.floor(frac * 100 + 0.5)))

    local danceOn = revCfg.DanceBoost ~= false
    local rFamily = FamilyFor(rescuerPid)
    if boosting then
        GameUI.SetPrompt(ProjHUD.TagPrompt, nil)
        GameUI.Show(ProjHUD.TagText, true)
        SetTextCached(ProjHUD.TagText, "Tag", "GROOVE BOOST")
        SetColorCached(ProjHUD.TagText, "TagCol", YELLOW, true)
    elseif ActiveState.InRange and danceOn and rFamily ~= "Keyboard" then
        GameUI.Show(ProjHUD.TagText, false)
        GameUI.SetPrompt(ProjHUD.TagPrompt, "Dance", rFamily, "DANCE TO SPEED UP")
    elseif ActiveState.InRange and danceOn then
        GameUI.SetPrompt(ProjHUD.TagPrompt, nil)
        GameUI.Show(ProjHUD.TagText, true)
        SetTextCached(ProjHUD.TagText, "Tag", "DANCE TO SPEED UP")
        SetColorCached(ProjHUD.TagText, "TagCol", WHITE, true)
    else
        GameUI.SetPrompt(ProjHUD.TagPrompt, nil)
        GameUI.Show(ProjHUD.TagText, true)
        SetTextCached(ProjHUD.TagText, "Tag", ActiveState.InRange and "REVIVING" or string.format("%.0fm", dist))
        SetColorCached(ProjHUD.TagText, "TagCol", WHITE, true)
    end

    SetTextCached(ProjHUD.Title, "Title", isSplit and "YOU'RE DOWN" or (dTag .. " DOWN"))
    SetColorCached(ProjHUD.Title, "TitleCol", PINK, true)
    local you = isSplit and "YOU" or dTag
    local statusStr
    if boosting then
        statusStr = string.format("%s IS DANCING %s BACK", rTag, you)
    elseif ActiveState.InRange then
        statusStr = string.format("%s IS REVIVING %s", rTag, you)
    else
        statusStr = string.format("%s IS %.0fm AWAY", rTag, dist)
    end
    SetTextCached(ProjHUD.Status, "Status", statusStr)

    if x.SelfEnabled then
        local dFamily = FamilyFor(downedPid)
        local mashIn = tonumber(x.MashIn) or 0.0
        if mashIn > 0.0 then
            GameUI.SetPrompt(ProjHUD.Prompt, "Mash", dFamily, string.format("GET UP IN %d", math.ceil(mashIn)), true)
        else
            GameUI.SetPrompt(ProjHUD.Prompt, "Mash", dFamily, "MASH TO GET UP")
        end
        local ps = mashing and (1.0 + 0.10 * math.abs(math.sin(now * 22.0))) or 1.0
        pcall(function() ProjHUD.Prompt.Box:SetRenderScale({ X = ps, Y = ps }) end)
    else
        GameUI.SetPrompt(ProjHUD.Prompt, nil)
    end

    if TextCache.PlateAccent ~= accent then
        TextCache.PlateAccent = accent
        UITheme.SetOutlineColor(ProjHUD.Plate, accent, 2.0)
        UITheme.SetFill(ProjHUD.Bar.Fill, accent)
    end
    SetBar(ProjHUD.Bar, frac)
end

-- Success: banner flips to the comeback line, marker and floor rings burst out.
local function UpdateOutro(now)
    local t = now - Outro.StartAt
    if t >= OUTRO_TIME then
        Outro.Active = false
        ReviveOverlay.DestroyWorldRings()
        ReviveOverlay.HideHUDOnly()
        return
    end
    local burst = math.min(1.0, t / BURST_TIME)
    if UObjectUtils.IsValid(RingWorld.OuterActor) then
        if burst >= 1.0 then ReviveOverlay.DestroyWorldRings() else UpdateWorldRings(0.016, burst) end
    end
    if not UObjectUtils.IsValid(ProjHUD.Widget) then return end

    local e = GameUI.EaseOutCubic(burst)
    local ms = 1.0 + 0.6 * e
    pcall(function()
        ProjHUD.Marker:SetRenderScale({ X = ms, Y = ms })
        ProjHUD.Marker:SetRenderOpacity(1.0 - e)
    end)
    ApplyMarkerAccent(YELLOW, now, 0.0, 1.0)

    local pop = GameUI.EaseOutBack(math.min(1.0, t / 0.26))
    local bs = 1.18 - 0.18 * pop
    local fade = (t > OUTRO_TIME - 0.45) and math.max(0.0, (OUTRO_TIME - t) / 0.45) or 1.0
    pcall(function()
        ProjHUD.Banner:SetRenderScale({ X = bs, Y = bs })
        ProjHUD.Banner:SetRenderOpacity(fade)
    end)
end

function ReviveOverlay.SetState(downedPid, rescuerPid, downedPawn, progress, inRange, distMeters, boosting, radius, extra)
    if Outro.Active then return end
    ActiveState.Active = UObjectUtils.IsLive(downedPawn)
    ActiveState.DownedPid = downedPid
    ActiveState.RescuerPid = rescuerPid
    ActiveState.DownedPawn = downedPawn
    ActiveState.Progress = progress or 0.0
    ActiveState.InRange = (inRange == true)
    ActiveState.DistMeters = distMeters or 0.0
    ActiveState.Boosting = (boosting == true)
    ActiveState.Radius = radius or 210.0
    ActiveState.Extra = extra or {}
end

function ReviveOverlay.OnDowned(pid)
    Outro.Active = false
    IntroAt = os.clock()
    TextCache = {}
    ProjHUD.SmoothedPosX = nil
    ProjHUD.SmoothedPosY = nil
end

function ReviveOverlay.OnRevived(pid, pawn, bySelf, invulnDur)
    local revCfg = Config.Revive or {}
    if revCfg.ShowReviveUI == false or not UObjectUtils.IsValid(ProjHUD.Widget) then
        ReviveOverlay.Destroy()
        return
    end
    Outro.Active = true
    Outro.StartAt = os.clock()
    Outro.BySelf = bySelf == true
    Outro.Pid = pid
    ActiveState.Active = false

    local isSplit = ViewportController.IsSplitScreenActive()
    local other = PlayerTag((pid == 0) and 1 or 0)
    UITheme.SetText(ProjHUD.Title, "BACK IN THE GROOVE")
    UITheme.SetTextColor(ProjHUD.Title, YELLOW)
    if bySelf then
        UITheme.SetText(ProjHUD.Status, isSplit and "YOU GOT UP ON YOUR OWN" or (PlayerTag(pid) .. " GOT UP ON THEIR OWN"))
    else
        UITheme.SetText(ProjHUD.Status, "REVIVED BY " .. other)
    end
    GameUI.SetPrompt(ProjHUD.Prompt, nil)
    UITheme.SetOutlineColor(ProjHUD.Plate, YELLOW, 2.4)
    UITheme.SetFill(ProjHUD.Bar.Fill, YELLOW)
    SetBar(ProjHUD.Bar, 1.0)
    TextCache = {}
end

function ReviveOverlay.OnTeamWipe()
    ReviveOverlay.Destroy()
end

-- Test hooks
ReviveOverlay._HUD = function() return ProjHUD, ActiveState, Outro end

function ReviveOverlay.TickFrame(dt)
    local now = os.clock()
    if Outro.Active then
        if not SessionManager.IsSafeForGameplayHooks() or InputRouting.IsGamePaused()
            or SessionManager.State.IsInCutscene or SessionManager.IsLevelEndActive() then
            Outro.Active = false
            ReviveOverlay.Hide()
            return
        end
        UpdateOutro(now)
        return
    end
    if not ActiveState.Active then return end
    if not SessionManager.IsSafeForGameplayHooks() or not UObjectUtils.IsLive(ActiveState.DownedPawn) then
        ReviveOverlay.Hide()
        return
    end
    if InputRouting.IsGamePaused()
        or SessionManager.State.IsInCutscene
        or SessionManager.IsLevelEndActive()
        or (IsP2MenuOpenFn and IsP2MenuOpenFn()) then
        ReviveOverlay.HideHUDOnly()
        return
    end
    UpdateWorldRings(dt)
    UpdateHUD(now, dt)
end

return ReviveOverlay
