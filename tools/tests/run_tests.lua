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
    StaticFindObject = function() return {} end
    local HR = require("Core.HookRegistry")
    local log = {}
    HR.RegisterNative("/Script/T.T:Native", function() log[#log + 1] = "pre" end, function() log[#log + 1] = "post" end)
    HR.RegisterScript("/Game/T.T_C:Bp", function() log[#log + 1] = "bpre" end, function() log[#log + 1] = "bpost" end)
    local n, b = registered["/Script/T.T:Native"], registered["/Game/T.T_C:Bp"]
    assert(n and n[1] and n[2], "native hook must receive a real post callback")
    assert(b and b[1] and not b[2], "blueprint hook must use a single callback")
    assert(n[1]() == nil and n[2]() == nil and b[1]() == nil, "callbacks must not override return values")
    assert(table.concat(log, ",") == "pre,post,bpre,bpost", table.concat(log, ","))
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

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
