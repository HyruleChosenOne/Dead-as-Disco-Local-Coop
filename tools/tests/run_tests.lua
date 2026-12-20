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

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
