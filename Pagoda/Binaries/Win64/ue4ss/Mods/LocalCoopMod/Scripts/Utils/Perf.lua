-- Lightweight frame-cost accounting. Scheduler tasks, hook callbacks and object scans report
-- their wall time here; Perf.Report() logs the heaviest ones when the mod's share of the frame
-- budget gets noticeable, so FPS complaints come with numbers in UE4SS.log.

local Logger = require("Utils.Logger")

local Perf = {}

local REPORT_WINDOW_SEC = 30.0
local REPORT_THRESHOLD_MS_PER_SEC = 4.0 -- ~0.25 ms per frame at 60 FPS

local Totals = {}   -- [tag] = { Sec, Calls, MaxSec }
local WindowStart = os.clock()
local LastSummary = "No samples yet."

function Perf.Add(tag, sec)
    local t = Totals[tag]
    if not t then
        t = { Sec = 0.0, Calls = 0, MaxSec = 0.0 }
        Totals[tag] = t
    end
    t.Sec = t.Sec + sec
    t.Calls = t.Calls + 1
    if sec > t.MaxSec then t.MaxSec = sec end
end

-- Runs fn(...) under pcall and books its wall time against tag. Returns pcall's results.
function Perf.Run(tag, fn, ...)
    local t0 = os.clock()
    local ok, err = pcall(fn, ...)
    Perf.Add(tag, os.clock() - t0)
    return ok, err
end

function Perf.GetSummary()
    return LastSummary
end

function Perf.Report(now)
    now = now or os.clock()
    local span = now - WindowStart
    if span < REPORT_WINDOW_SEC then return end

    local total, rows = 0.0, {}
    for tag, t in pairs(Totals) do
        total = total + t.Sec
        rows[#rows + 1] = { Tag = tag, Sec = t.Sec, Calls = t.Calls, MaxSec = t.MaxSec }
    end
    table.sort(rows, function(a, b) return a.Sec > b.Sec end)

    local msPerSec = (total * 1000.0) / span
    local parts = {}
    for i = 1, math.min(5, #rows) do
        local r = rows[i]
        parts[#parts + 1] = string.format("%s %.1fms/s (max %.1fms, %d calls)",
            r.Tag, (r.Sec * 1000.0) / span, r.MaxSec * 1000.0, r.Calls)
    end
    LastSummary = string.format("%.1f ms/s | %s", msPerSec, table.concat(parts, "; "))
    if msPerSec >= REPORT_THRESHOLD_MS_PER_SEC then
        Logger.Info("Perf", "%s", LastSummary)
    end

    Totals = {}
    WindowStart = now
end

return Perf
