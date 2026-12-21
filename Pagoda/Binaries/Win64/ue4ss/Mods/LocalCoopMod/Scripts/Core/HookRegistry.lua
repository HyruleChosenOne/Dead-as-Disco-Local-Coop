-- Hook registration wrapper with pre/post/deferred dispatch and unresolved hook tracking.
-- Native (/Script/) hooks get true pre and post callbacks. Blueprint hooks only fire after the
-- function body has run (UE4SS limitation), so "pre" and "post" both run post-call for them.
-- opts.DeferredPost = true moves the post stage to the next scheduler tick.

local UObjectUtils = require("Utils.UObjectUtils")
local Logger = require("Utils.Logger")
local Scheduler = require("Core.Scheduler")
local Perf = require("Utils.Perf")

local HookRegistry = {}

local MAX_HOOK_RETRIES = 10
local Hooks = {}           -- [funcPath] = { Kind, Path, Registered, Calls, Errors, Retries, ReportedMissing }
local ObjectNotifiers = {} -- [classPath] = true

local function RegisterInternal(kind, funcPath, preFn, postFn, opts)
    local rec = Hooks[funcPath]
    if rec and rec.Registered then return true end

    local hasPre = (type(preFn) == "function")
    local hasPost = (type(postFn) == "function")
    if not (hasPre or hasPost) then
        Logger.Warn("HookRegistry", "Ignored hook '%s': no callback provided.", tostring(funcPath))
        return false
    end

    rec = rec or {
        Kind = kind,
        Path = funcPath,
        Registered = false,
        Calls = 0,
        Errors = 0,
        Retries = 0,
        ReportedMissing = false,
    }
    Hooks[funcPath] = rec

    local deferredPost = (opts and opts.DeferredPost == true)
    local captureFn = (opts and type(opts.CaptureFn) == "function") and opts.CaptureFn or nil
    local bindGen = (opts and opts.BindGeneration == true)

    local okFind, fnObj = pcall(StaticFindObject, funcPath)
    if not (okFind and UObjectUtils.IsValid(fnObj)) then
        if opts and opts.Optional == true then
            -- Optional hooks have a polling fallback, so a missing function is not worth a warning.
            if not rec.ReportedMissing then
                rec.ReportedMissing = true
                Logger.Debug("HookRegistry", "Optional hook '%s' not present in this game version; using fallback.", funcPath)
            end
        elseif kind == "Native" then
            Logger.Missing("HookRegistry", funcPath, "native UFunction not found")
        else
            local clsPath = funcPath:match("^(.+):[^:]+$")
            if clsPath then
                local okCls, clsObj = pcall(StaticFindObject, clsPath)
                if okCls and UObjectUtils.IsValid(clsObj) then
                    Logger.Missing("HookRegistry", funcPath, "Blueprint class loaded but UFunction missing")
                end
            end
        end
        return false
    end

    -- UE4SS picks the hook type from FUNC_Native (0x400), not from the path: a /Script/ event
    -- implemented in Blueprint (e.g. PagodaCharacter:OnHealthChanged) gets a script hook too.
    local isNativePath = (funcPath:sub(1, 8) == "/Script/")
    if isNativePath then
        local okFlags, flags = pcall(function() return fnObj:GetFunctionFlags() end)
        if okFlags and type(flags) == "number" and math.floor(flags / 0x400) % 2 == 0 then
            isNativePath = false
        end
    end

    local perfTag = "Hook:" .. (funcPath:match("([^%.:]+:[^:]+)$") or funcPath)

    local function RunPre(...)
        local okPre, errPre = Perf.Run(perfTag, preFn, ...)
        if not okPre then
            rec.Errors = rec.Errors + 1
            Logger.Warn("HookPre:" .. funcPath, "%s", tostring(errPre))
        end
    end

    local function RunPostNow(...)
        local okPost, errPost = Perf.Run(perfTag, postFn, ...)
        if not okPost then
            rec.Errors = rec.Errors + 1
            Logger.Warn("HookPost:" .. funcPath, "%s", tostring(errPost))
        end
    end

    local function QueueDeferredPost(...)
        local args = { n = 0 }
        if captureFn then
            local okCap, c1, c2, c3, c4 = pcall(captureFn, ...)
            if not okCap then
                rec.Errors = rec.Errors + 1
                Logger.Warn("HookCapture:" .. funcPath, "%s", tostring(c1))
                return
            end
            args = { c1, c2, c3, c4, n = 4 }
        end
        Scheduler.Defer("Post:" .. funcPath, function()
            local okP, errP = Perf.Run(perfTag, postFn, table.unpack(args, 1, args.n))
            if not okP then
                rec.Errors = rec.Errors + 1
                Logger.Warn("HookPostDef:" .. funcPath, "%s", tostring(errP))
            end
        end, bindGen)
    end

    -- UE4SS semantics: for native UFunctions arg #2 runs before and arg #3 after the call.
    -- For script (Blueprint) UFunctions arg #2 runs AFTER the call and arg #3 is ignored, so both stages are
    -- chained in one callback. Callbacks never return a value: any non-nil return would override
    -- the UFunction's return value.
    local okReg, regErr = pcall(function()
        if isNativePath then
            local preCb = function(...)
                rec.Calls = rec.Calls + 1
                if hasPre then RunPre(...) end
                if hasPost and deferredPost then QueueDeferredPost(...) end
            end
            if hasPost and not deferredPost then
                RegisterHook(funcPath, preCb, function(...)
                    RunPostNow(...)
                end)
            else
                RegisterHook(funcPath, preCb)
            end
        else
            RegisterHook(funcPath, function(...)
                rec.Calls = rec.Calls + 1
                if hasPre then RunPre(...) end
                if hasPost then
                    if deferredPost then QueueDeferredPost(...) else RunPostNow(...) end
                end
            end)
        end
    end)

    if okReg then
        rec.Registered = true
        rec.ReportedMissing = false
        Logger.Debug("HookRegistry", "Registered %s hook: %s", kind, funcPath)
        return true
    else
        local errStr = tostring(regErr)
        if errStr:find("UFunction::Func: 0x0", 1, true) and (rec.Retries or 0) < MAX_HOOK_RETRIES then
            rec.Retries = (rec.Retries or 0) + 1
            Scheduler.ReplaceDelay(60, "HookRetry:" .. funcPath, function()
                RegisterInternal(kind, funcPath, preFn, postFn, opts)
            end)
            return false
        end
        rec.Errors = rec.Errors + 1
        Logger.Warn("HookRegistry", "RegisterHook failed for '%s': %s", funcPath, errStr)
        return false
    end
end

function HookRegistry.RegisterNative(funcPath, preFn, postFn, opts)
    return RegisterInternal("Native", funcPath, preFn, postFn, opts)
end

function HookRegistry.RegisterScript(funcPath, preFn, postFn, opts)
    return RegisterInternal("Script", funcPath, preFn, postFn, opts)
end

function HookRegistry.NotifyNewObject(classPath, callback, runSync)
    if ObjectNotifiers[classPath] then return true end
    if type(callback) ~= "function" then return false end
    if type(NotifyOnNewObject) ~= "function" then
        Logger.Missing("HookRegistry", "NotifyOnNewObject", classPath)
        return false
    end

    local ok, err = pcall(function()
        NotifyOnNewObject(classPath, function(obj)
            if runSync then
                local okSync, errSync = pcall(callback, obj)
                if not okSync then
                    Logger.Warn("NewObjSync:" .. classPath, "%s", tostring(errSync))
                end
            else
                Scheduler.RunOnGameThread("NewObj:" .. classPath, function()
                    if UObjectUtils.IsValid(obj) then
                        local okAsync, errAsync = pcall(callback, obj)
                        if not okAsync then
                            Logger.Warn("NewObj:" .. classPath, "%s", tostring(errAsync))
                        end
                    end
                end)
            end
        end)
    end)

    if ok then
        ObjectNotifiers[classPath] = true
        Logger.Debug("HookRegistry", "Registered NotifyOnNewObject: %s (sync=%s)", classPath, tostring(runSync == true))
        return true
    else
        Logger.Warn("HookRegistry", "NotifyOnNewObject failed for '%s': %s", classPath, tostring(err))
        return false
    end
end

-- Logs warnings for any registered hooks whose UFunctions remain unresolved
-- once a gameplay world is active (surfaces broken/changed asset paths cleanly).
function HookRegistry.ReportMissingHooks(contextLabel)
    local missing = {}
    for funcPath, rec in pairs(Hooks) do
        if not rec.Registered then
            local clsPath = funcPath:match("^(.+):[^:]+$")
            local classLoaded = (rec.Kind == "Native")
            if not classLoaded and clsPath then
                local okCls, clsObj = pcall(StaticFindObject, clsPath)
                classLoaded = (okCls and UObjectUtils.IsValid(clsObj))
            end
            if classLoaded then
                missing[#missing + 1] = funcPath
                if not rec.ReportedMissing then
                    rec.ReportedMissing = true
                    Logger.Missing("HookRegistry", funcPath,
                        string.format("%s hook unresolved while owning class is loaded (%s)",
                            rec.Kind, tostring(contextLabel or "Gameplay")))
                end
            end
        end
    end
    table.sort(missing)
    return missing
end

function HookRegistry.GetHealthSummary()
    local total, registered, errors, calls = 0, 0, 0, 0
    local missingList = {}
    for funcPath, rec in pairs(Hooks) do
        total = total + 1
        if rec.Registered then
            registered = registered + 1
        else
            missingList[#missingList + 1] = funcPath
        end
        errors = errors + (rec.Errors or 0)
        calls = calls + (rec.Calls or 0)
    end
    table.sort(missingList)
    return {
        Total = total,
        Registered = registered,
        Pending = total - registered,
        MissingList = missingList,
        Errors = errors,
        Calls = calls,
    }
end

return HookRegistry
