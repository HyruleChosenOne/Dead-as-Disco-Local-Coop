-- Offline test harness for LocalCoopMod (runs under stock Lua 5.4, no game required).
-- Usage (from the repository root):  lua5.4 tools/tests/run_tests.lua
-- Stubs the UE4SS globals so module wiring, hook dispatch, JSON persistence and catalog lookups
-- can be checked before testing in-game.

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local root = here .. "/../../Pagoda/Binaries/Win64/ue4ss/Mods/LocalCoopMod/Scripts/"
package.path = here .. "/stub/?.lua;" .. root .. "?.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("PASS  " .. name)
    else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err)) end
end

-- Minimal UE4SS surface
local registered, tickFn = {}, nil
function RegisterHook(path, a, b) registered[path] = { a, b }; return 1, 2 end
function NotifyOnNewObject() end
function RegisterKeyBind(_, fn) registered[#registered + 1] = fn end
Key = setmetatable({}, { __index = function(_, k) return k end })
function FindFirstOf() return nil end
function FindAllOf() return nil end
function StaticFindObject() return nil end
function FName(s) return s end
function LoopInGameThreadAfterFrames(_, fn) tickFn = fn; return 1 end
function IsInGameThread() return true end
ModRef = {}

test("Json round-trip, crash-safe write and backup recovery", function()
    local Json = require("Utils.Json")
    local p = os.tmpname()
    assert(Json.WriteFile(p, { A = 1, B = { 1, 2, 3 }, C = 'x"y' }))
    local d = Json.ReadFile(p)
    assert(d.A == 1 and d.B[3] == 3 and d.C == 'x"y')
    assert(Json.WriteFile(p, { A = 2 }))
    local f = io.open(p, "w"); f:write("{broken"); f:close()
    local r = Json.ReadFile(p)
    assert(r and r.A == 1, "expected recovery from .bak")
    os.remove(p); os.remove(p .. ".bak"); os.remove(p .. ".tmp")
end)

test("HasFunction treats UFunction userdata as callable, Lua values otherwise", function()
    local U = require("Utils.UObjectUtils")
    assert(U.HasFunction({ Fn = function() end }, "Fn"))
    assert(not U.HasFunction({ Fn = 5 }, "Fn"))
    assert(not U.HasFunction({}, "Missing"))
    assert(not U.HasFunction(nil, "Fn"))
end)

test("Mod boots and the scheduler ticks with no world loaded", function()
    dofile(root .. "main.lua")
    assert(type(tickFn) == "function", "scheduler loop not registered")
    for _ = 1, 30 do tickFn() end
    for i = 1, #registered do registered[i]() end -- F6 / F2 / F9 with no world
    for _ = 1, 10 do tickFn() end
    ModRef.OnUnload()
end)

test("HookRegistry: native pre+post, Blueprint chained, callbacks return nil", function()
    local U = require("Utils.UObjectUtils")
    local realIsValid, realSFO = U.IsValid, StaticFindObject
    U.IsValid = function(o) return o ~= nil end
    StaticFindObject = function(path)
        -- FUNC_Native (0x400) set only on the native function; the /Script/ event is BP-implemented.
        local flags = path:find(":Event", 1, true) and 0x08000800 or 0x04000400
        return { GetFunctionFlags = function() return flags end }
    end
    local HR = require("Core.HookRegistry")
    local log = {}
    HR.RegisterNative("/Script/T.T:Native", function() log[#log + 1] = "pre" end, function() log[#log + 1] = "post" end)
    HR.RegisterScript("/Game/T.T_C:Bp", function() log[#log + 1] = "bpre" end, function() log[#log + 1] = "bpost" end)
    HR.RegisterNative("/Script/T.T:Event", function() log[#log + 1] = "epre" end, function() log[#log + 1] = "epost" end)
    local n, b, e = registered["/Script/T.T:Native"], registered["/Game/T.T_C:Bp"], registered["/Script/T.T:Event"]
    assert(n and n[1] and n[2], "native hook must receive a real post callback")
    assert(b and b[1] and not b[2], "blueprint hook must use a single callback")
    assert(e and e[1] and not e[2], "BP-implemented /Script/ event must be chained like a script hook")
    assert(n[1]() == nil and n[2]() == nil and b[1]() == nil and e[1]() == nil, "callbacks must not override return values")
    assert(table.concat(log, ",") == "pre,post,bpre,bpost,epre,epost", table.concat(log, ","))
    U.IsValid, StaticFindObject = realIsValid, realSFO
end)

test("CatalogService fuzzy cosmetic lookup", function()
    local U = require("Utils.UObjectUtils")
    local realIsValid = U.IsValid
    U.IsValid = function(o) return o ~= nil end
    local C = require("State.CatalogService")
    local m = { default = "D", winterdownhilldiscofit = "W", winterdownhilldisco = "W2", rocker = "R" }
    assert(C.FuzzyLookup(m, "Downhill") == "W2")
    assert(C.FuzzyLookup(m, "Rocker") == "R")
    assert(C.FuzzyLookup(m, "zz") == nil)
    U.IsValid = realIsValid
end)

test("FindAllOf results are shared within their TTL and refreshed on demand", function()
    local U = require("Utils.UObjectUtils")
    local scans, realFAO = 0, FindAllOf
    FindAllOf = function() scans = scans + 1; return { scans } end
    U.InvalidateWorldCache()
    local a = U.FindAllOf("X")
    local b = U.FindAllOf("X")
    assert(scans == 1 and a == b, "second call within TTL must reuse the scan")
    U.FindAllOf("X", 0)
    assert(scans == 2, "maxAge 0 must force a fresh scan")
    U.FindAllOf("Y")
    assert(scans == 3, "classes are cached separately")
    FindAllOf = realFAO
end)

test("Perf books task time and summarises the heaviest entries", function()
    local Perf = require("Utils.Perf")
    local ok = Perf.Run("Test:Ok", function() local x = 0; for i = 1, 1e5 do x = x + i end end)
    local bad = Perf.Run("Test:Err", function() error("boom") end)
    assert(ok == true and bad == false)
    Perf.Report(os.clock() + 31.0)
    assert(Perf.GetSummary():find("Test:Ok", 1, true), Perf.GetSummary())
end)

test("CSM crash guard blocks a character that died mid-load on the next boot", function()
    local U = require("Utils.UObjectUtils")
    local dir = os.tmpname(); os.remove(dir); os.execute('mkdir -p "' .. dir .. '"')
    local realRoot = U.GetModRootDir
    U.GetModRootDir = function() return dir .. "/" end
    package.loaded["Characters.PakScanner"] = nil
    local PS = require("Characters.PakScanner")
    assert(not PS.IsBlocked("csm:Snow"))
    PS.BeginRiskyLoad("csm:Snow", "Snow")       -- game "crashes" here: guard never cleared
    package.loaded["Characters.PakScanner"] = nil -- next boot
    PS = require("Characters.PakScanner")
    assert(PS.IsBlocked("csm:Snow"), "guard left behind must block the character")
    assert(PS.TakeCrashNotice() == "Snow" and PS.TakeCrashNotice() == nil)
    PS.BeginRiskyLoad("csm:Ok", "Ok"); PS.EndRiskyLoad()
    package.loaded["Characters.PakScanner"] = nil
    PS = require("Characters.PakScanner")
    assert(PS.IsBlocked("csm:Snow") and not PS.IsBlocked("csm:Ok"), "survived loads stay allowed; blocks persist")
    U.GetModRootDir = realRoot
    os.execute('rm -rf "' .. dir .. '"')
end)


-- Universal stand-in for UObjects and widgets: any property is another fake, any call returns one.
local FakeMT, fakeCount = {}, 0
local function Fake(name)
    fakeCount = fakeCount + 1
    return setmetatable({ __name = name, __id = fakeCount, __p = {} }, FakeMT)
end
FakeMT.__index = function(t, k)
    local p = rawget(t, "__p")
    if p[k] == nil then p[k] = Fake(k) end
    return p[k]
end
FakeMT.__newindex = function(t, k, v) rawget(t, "__p")[k] = v end
FakeMT.__call = function(self) return Fake(rawget(self, "__name") .. "()") end

test("P2 menu builds, pages its grid, equips, steps options and confirms leaving", function()
    local U = require("Utils.UObjectUtils")
    local saved = {}
    local function Stub(mod, name, fn) saved[#saved + 1] = { mod, name, mod[name] }; mod[name] = fn end

    local world, p1, p2, pawn = Fake("World"), Fake("P1"), Fake("P2"), Fake("Pawn")
    Stub(U, "IsValid", function(o) return o ~= nil end)
    Stub(U, "IsLive", function(o) return o ~= nil end)
    Stub(U, "Same", function(a, b) return a ~= nil and a == b end)
    Stub(U, "IsGameplayWorld", function() return true, world end)
    Stub(U, "IsInDiveBar", function() return true end)
    local realSFO, realSCO, realFText = StaticFindObject, StaticConstructObject, FText
    StaticFindObject = function(path) return Fake(path) end
    StaticConstructObject = function() return Fake("Widget") end
    FText = function(s) return s end

    local SM = require("Core.SessionManager")
    Stub(SM, "RefreshControllers", function() end)
    Stub(SM, "GetP1", function() return p1 end)
    Stub(SM, "GetP2", function() return p2 end)
    Stub(SM, "GetP2Pawn", function() return pawn end)
    local despawned = false
    Stub(SM, "DespawnP2", function() despawned = true end)
    local IR = require("Input.InputRouting")
    Stub(IR, "IsAnyNativeMenuOpen", function() return false end)
    Stub(IR, "SetPlayerInputLock", function() end)
    local PS = require("State.ProfileStore")
    Stub(PS, "EnsureP2Initialized", function() end)
    local CA = require("Characters.CharacterApplier")
    CA.List = { { Key = "Default", Name = "Charlie", Source = "Vanilla" }, { Key = "csm:Hat", Name = "Hat Kid", Source = "CSM" } }
    local CS = require("State.CatalogService")
    Stub(CS, "Refresh", function() end)
    local jackets, skills = {}, {}
    for i = 1, 23 do jackets[i] = { Def = Fake("Jacket" .. i), Name = "Jacket " .. i, Description = "" } end
    for i = 1, 6 do skills[i] = { Def = Fake("Skill" .. i), Name = "Skill " .. i, Idol = "Shred", Description = "Zap" } end
    CS.Ordered.CosmeticsBySlot[2] = jackets
    CS.Ordered.BossAbilities = skills
    local PSI = require("State.PlayerStateIsolation")
    Stub(PSI, "CaptureP1Snapshot", function() return {} end)
    local VC = require("Camera.ViewportController")
    local steps = {}
    Stub(VC, "StepScreenMode", function(d) steps[#steps + 1] = d end)

    local equipped = nil
    local M = require("UI.P2Menu")
    M.Init(require("config"), {
        EquipCosmetic = function(slot, def) equipped = { slot, def } end,
        EquipBossSkill = function() end,
    })
    local S = M._State

    assert(M.Open("style", "jacket"), "menu failed to open (widget build error?)")
    assert(S.Category.Id == "jacket" and #S.Items == 23, "jacket grid not built")
    S.Cursor = 1
    for _ = 1, 4 do M.Navigate(1, 0) end
    assert(S.Cursor == 5, "right moves along the row: " .. S.Cursor)
    M.Navigate(1, 0)
    assert(S.Cursor == 16, "right past the last column flips to page 2: " .. S.Cursor)
    M.Navigate(-1, 0)
    assert(S.Cursor == 5, "left from page 2 returns to the end of the row on page 1: " .. S.Cursor)
    S.Cursor = 1
    M.Navigate(0, 1); M.Navigate(0, 1); M.Navigate(0, 1)
    assert(S.Cursor == 11, "down stops at the last row of the page: " .. S.Cursor)
    S.LastActivateAt = -1
    assert(M.ActivateSelected() and equipped and equipped[1] == 2 and equipped[2] == jackets[11].Def, "equip not routed")

    M.StepTab(1)
    assert(S.TabId == "skills" and S.Category.Id == "atk1" and #S.Items == 6, "skills tab")
    M.SelectTab("options")
    assert(S.Category.Layout == "list", "options use a list")
    S.Cursor = 1
    M.Navigate(-1, 0)
    assert(steps[1] == -1, "left on Screen steps the mode backwards")
    local cfgRevive = require("config").Revive
    for i, it in ipairs(S.Items) do if it.Name == "Get up alone" then S.Cursor = i end end
    local before = cfgRevive.SelfReviveEnabled ~= false
    M.Navigate(1, 0)
    assert((cfgRevive.SelfReviveEnabled ~= false) == not before, "Get up alone toggles the revive setting")
    M.Navigate(1, 0)

    local leave
    for i, it in ipairs(S.Items) do if it.Kind == "danger" then leave = i end end
    S.Cursor = leave
    S.LastActivateAt = -1
    M.ActivateSelected()
    assert(not despawned and S.ConfirmIndex == leave, "first press only arms the confirm")
    S.LastActivateAt = -1
    M.ActivateSelected()
    assert(despawned, "second press leaves co-op")

    M.Open("dances")
    for _ = 1, 5 do M.TickTransition(0.016); M.TickInput(os.clock() + 1.0) end
    M.Close(true)
    assert(not M.IsOpen())

    for i = #saved, 1, -1 do saved[i][1][saved[i][2]] = saved[i][3] end
    StaticFindObject, StaticConstructObject, FText = realSFO, realSCO, realFText
end)

test("Revive: partner proximity, dance boost and get-up mash all fill the bar, then the HUD bursts out", function()
    local U = require("Utils.UObjectUtils")
    local saved = {}
    local function Stub(mod, name, fn) saved[#saved + 1] = { mod, name, mod[name] }; mod[name] = fn end

    local world = Fake("World")
    local keys = { [0] = {}, [1] = {} }
    local function Ctrl(pid)
        local c = Fake("PC" .. pid)
        c.IsInputKeyDown = function(_, k) return keys[pid][k.KeyName] == true end
        return c
    end
    local p1, p2 = Ctrl(0), Ctrl(1)
    local pawn1, pawn2 = Fake("Pawn1"), Fake("Pawn2")
    local hp2 = 1.0
    pawn2.GetHealth = function() return hp2 end
    pawn2.GetMaxHealth = function() return 100.0 end
    pawn1.GetHealth = function() return 80.0 end
    pawn1.GetMaxHealth = function() return 100.0 end
    pawn1.K2_GetActorLocation = function() return { X = 300.0, Y = 0.0, Z = 100.0 } end
    local noMontage = { GetAnimInstance = function() return nil end }
    pawn1.Mesh = noMontage
    pawn2.K2_GetActorLocation = function() return { X = 0.0, Y = 0.0, Z = 100.0 } end
    local RSmod = nil
    local asc1, asc2 = Fake("ASC1"), Fake("ASC2")
    asc1.HasMatchingGameplayTag = function() return false end
    asc2.HasMatchingGameplayTag = function()
        local s = RSmod and RSmod.Players[1].State
        return s == "Downed" or s == "BeingRevived"
    end
    local dist2 = 2000.0 * 2000.0
    Stub(U, "IsValid", function(o) return o ~= nil end)
    Stub(U, "IsLive", function(o) return o ~= nil end)
    Stub(U, "Same", function(a, b) return a ~= nil and a == b end)
    Stub(U, "IsGameplayWorld", function() return true, world end)
    Stub(U, "IsInDiveBar", function() return false end)
    Stub(U, "GetDistanceSq", function() return dist2 end)
    Stub(U, "GetASC", function(p) return (p == pawn2) and asc2 or asc1 end)
    Stub(U, "MakeTagFromString", function(str) return { TagName = str } end)
    Stub(U, "GetKey", function(o) return tostring(rawget(o, "__id") or o) end)
    local realSFO, realSCO, realFText = StaticFindObject, StaticConstructObject, FText
    StaticFindObject = function(path) return Fake(path) end
    StaticConstructObject = function() return Fake("Widget") end
    FText = function(s) return s end

    local SM = require("Core.SessionManager")
    Stub(SM, "IsSafeForGameplayHooks", function() return true end)
    Stub(SM, "GetP1", function() return p1 end)
    Stub(SM, "GetP2", function() return p2 end)
    Stub(SM, "GetP1Pawn", function() return pawn1 end)
    Stub(SM, "GetP2Pawn", function() return pawn2 end)
    Stub(SM, "GetPawn", function(pid) return pid == 0 and pawn1 or pawn2 end)
    Stub(SM, "GetController", function(pid) return pid == 0 and p1 or p2 end)
    Stub(SM, "IsLevelEndActive", function() return false end)
    Stub(SM, "DestroyActorSafely", function() end)
    local IR = require("Input.InputRouting")
    Stub(IR, "IsGamePaused", function() return false end)
    Stub(IR, "HasAnyInputLock", function() return true end)
    Stub(IR, "SetPlayerInputLock", function() end)
    IR.OffsetGamepad = true
    local VC = require("Camera.ViewportController")
    Stub(VC, "IsSplitScreenActive", function() return true end)
    Stub(VC, "GetEffectiveScreenMode", function() return 0 end)
    local UT = require("UI.UITheme")
    local sounds = {}
    Stub(UT, "PlayUISound", function(kind) sounds[#sounds + 1] = kind end)

    local cfg = require("config")
    local RS = require("Gameplay.ReviveSystem")
    RSmod = RS
    local RO = require("UI.ReviveOverlay")
    RO.Init(cfg, {})
    local st = RS.Players[1]
    local t = 1000.0
    st.State = "Downed"
    st.DownedAt = t - 1.0
    st.DownedPawn = pawn2
    st.DownedHealth = 1.0
    RO.SetState(1, 0, pawn2, 0.0, false, 20.0, false, 260.0, nil)
    RO.OnDowned(1)

    local function step(n, frames)
        for _ = 1, n do
            t = t + 0.05
            if frames then frames() end
            RS.PollInput(0.05, t)
            RS.Tick(t)
            RO.TickFrame(0.05)
        end
    end
    local HUD, Active = RO._HUD()

    step(4)
    assert((st.ReviveProgress or 0) == 0, "no progress while the partner is far away")
    assert(Active.Active and HUD.Widget ~= nil, "revive HUD did not build")
    assert(Active.Extra.MashIn > 0, "mash is locked for the first seconds")

    dist2 = 100.0 * 100.0
    step(10)
    local walk = st.ReviveProgress
    assert(walk > 0.2 and walk < 0.3, "two-second proximity revive pace, got " .. walk)
    assert(sounds[1] == "ReviveStart", "start sound")

    local flip = false
    step(5, function() flip = not flip; keys[0]["Gamepad_DPad_Up"] = flip end)
    local boosted = st.ReviveProgress - walk
    assert(boosted > 0.2, "dancing speeds the revive up, gained " .. boosted)
    assert(Active.Boosting, "boost shown on the HUD")

    -- Dancing with any key counts: the rescuer's dance montage is enough.
    st.LastDanceAt = -10.0
    local montage = { GetFName = function() return { ToString = function() return "AM_Player_Dance_Groovy" end } end }
    pawn1.Mesh = { GetAnimInstance = function() return { GetCurrentActiveMontage = function() return montage end } end }
    local p0 = st.ReviveProgress
    step(1)
    assert(Active.Boosting and st.ReviveProgress - p0 > 0.05, "dance montage boosts the revive")
    pawn1.Mesh = noMontage

    -- Partner leaves; downed player mashes once the lock expires.
    dist2 = 2000.0 * 2000.0
    keys[0]["Gamepad_DPad_Up"] = false
    t = t + 5.0
    local before = st.ReviveProgress
    for _ = 1, 30 do
        if st.State ~= "Downed" and st.State ~= "BeingRevived" then break end
        keys[1]["Gamepad_FaceButton_Bottom"] = true; RS.PollInput(0.05, t)
        keys[1]["Gamepad_FaceButton_Bottom"] = false; RS.PollInput(0.05, t)
        t = t + 0.05; RS.Tick(t); RO.TickFrame(0.05)
    end
    assert(st.State ~= "Downed" and st.State ~= "BeingRevived", "mashing finishes the revive (was " .. before .. ")")
    local _, _, Outro = RO._HUD()
    assert(Outro.Active, "success burst plays")
    for _ = 1, 60 do RO.TickFrame(0.05) ; t = t + 0.05 end
    local saw = {}
    for _, k in ipairs(sounds) do saw[k] = true end
    assert(saw.ReviveTick and saw.ReviveDone, "progress ticks and completion sound")

    RS.Reset()
    RO.Destroy()
    for i = #saved, 1, -1 do saved[i][1][saved[i][2]] = saved[i][3] end
    StaticFindObject, StaticConstructObject, FText = realSFO, realSCO, realFText
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
