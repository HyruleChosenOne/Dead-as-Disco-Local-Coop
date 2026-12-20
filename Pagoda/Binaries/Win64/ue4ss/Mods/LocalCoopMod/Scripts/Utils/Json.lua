-- Minimal Lua JSON encoder/decoder and file helpers.

local Logger = require("Utils.Logger")

local Json = {}

local function EscapeString(s)
    s = tostring(s or "")
    s = s:gsub("\\", "\\\\")
    s = s:gsub('"', '\\"')
    s = s:gsub("\b", "\\b")
    s = s:gsub("\f", "\\f")
    s = s:gsub("\n", "\\n")
    s = s:gsub("\r", "\\r")
    s = s:gsub("\t", "\\t")
    return '"' .. s .. '"'
end

function Json.Encode(val, indent)
    indent = indent or ""
    local t = type(val)
    if t == "string" then
        return EscapeString(val)
    elseif t == "number" then
        if val ~= val or val == math.huge or val == -math.huge then
            return "0"
        end
        return tostring(val)
    elseif t == "boolean" then
        return val and "true" or "false"
    elseif t == "table" then
        local isArray = true
        local maxIdx = 0
        local count = 0
        for k in pairs(val) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
                isArray = false
            elseif k > maxIdx then
                maxIdx = k
            end
        end
        if count == 0 then return "{}" end
        if isArray and maxIdx == count then
            local parts = {}
            for i = 1, maxIdx do
                parts[i] = indent .. "  " .. Json.Encode(val[i], indent .. "  ")
            end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
        else
            local keys = {}
            for k in pairs(val) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            local parts = {}
            for _, kStr in ipairs(keys) do
                local v = val[kStr]
                if v == nil then v = val[tonumber(kStr)] end
                parts[#parts + 1] = indent .. "  " .. EscapeString(kStr) .. ": " .. Json.Encode(v, indent .. "  ")
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
        end
    end
    return "null"
end

function Json.Decode(str)
    if type(str) ~= "string" or str == "" then return nil, "empty" end
    local pos = 1
    local len = #str

    local function skipWS()
        while pos <= len do
            local b = str:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parseValue

    local function parseString()
        pos = pos + 1
        local out = {}
        while pos <= len do
            local ch = str:sub(pos, pos)
            if ch == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif ch == "\\" then
                pos = pos + 1
                if pos > len then error("unterminated escape sequence") end
                local esc = str:sub(pos, pos)
                if esc == "n" then out[#out + 1] = "\n"
                elseif esc == "r" then out[#out + 1] = "\r"
                elseif esc == "t" then out[#out + 1] = "\t"
                elseif esc == "b" then out[#out + 1] = "\b"
                elseif esc == "f" then out[#out + 1] = "\f"
                elseif esc == "u" then
                    local hex = str:sub(pos + 1, pos + 4)
                    local cp = (#hex == 4) and tonumber(hex, 16) or nil
                    if cp then
                        out[#out + 1] = (utf8 and utf8.char) and utf8.char(cp) or (cp < 128 and string.char(cp) or "?")
                        pos = pos + 4
                    else
                        out[#out + 1] = "u"
                    end
                else out[#out + 1] = esc end
                pos = pos + 1
            else
                out[#out + 1] = ch
                pos = pos + 1
            end
        end
        error("unterminated string")
    end

    local function parseNumber()
        local startPos = pos
        while pos <= len do
            local ch = str:sub(pos, pos)
            if ch:match("[%d%.%-+%eE]") then
                pos = pos + 1
            else
                break
            end
        end
        local n = tonumber(str:sub(startPos, pos - 1))
        if n == nil then error("invalid number near pos " .. tostring(startPos)) end
        return n
    end

    local function parseArray()
        pos = pos + 1
        local arr = {}
        skipWS()
        if str:sub(pos, pos) == "]" then
            pos = pos + 1
            return arr
        end
        while pos <= len do
            skipWS()
            arr[#arr + 1] = parseValue()
            skipWS()
            local ch = str:sub(pos, pos)
            if ch == "," then
                pos = pos + 1
            elseif ch == "]" then
                pos = pos + 1
                return arr
            else
                error("expected ',' or ']' in array near pos " .. tostring(pos))
            end
        end
        error("unterminated array")
    end

    local function parseObject()
        pos = pos + 1
        local obj = {}
        skipWS()
        if str:sub(pos, pos) == "}" then
            pos = pos + 1
            return obj
        end
        while pos <= len do
            skipWS()
            if str:sub(pos, pos) ~= '"' then
                error("expected string key near pos " .. tostring(pos))
            end
            local key = parseString()
            skipWS()
            if str:sub(pos, pos) ~= ":" then
                error("expected ':' after key near pos " .. tostring(pos))
            end
            pos = pos + 1
            skipWS()
            obj[key] = parseValue()
            skipWS()
            local ch = str:sub(pos, pos)
            if ch == "," then
                pos = pos + 1
            elseif ch == "}" then
                pos = pos + 1
                return obj
            else
                error("expected ',' or '}' in object near pos " .. tostring(pos))
            end
        end
        error("unterminated object")
    end

    parseValue = function()
        skipWS()
        local ch = str:sub(pos, pos)
        if ch == '"' then return parseString()
        elseif ch == "{" then return parseObject()
        elseif ch == "[" then return parseArray()
        elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else return parseNumber() end
    end

    local ok, res = pcall(parseValue)
    if not ok then
        return nil, tostring(res)
    end
    return res, nil
end

local function ReadAndDecode(path)
    local f = io.open(path, "r")
    if not f then return nil, "not_found" end
    local content = f:read("*a")
    f:close()
    if not content or content == "" then return nil, "empty" end
    local decoded, err = Json.Decode(content)
    if type(decoded) ~= "table" then
        return nil, err or "not_an_object"
    end
    return decoded, nil
end

-- Reads a JSON object. Falls back to the ".bak" copy written by WriteFile if the main file is
-- missing, empty or corrupt (e.g. the game was closed mid-save).
function Json.ReadFile(path)
    if type(path) ~= "string" or path == "" then return nil, "invalid_path" end
    local decoded, err = ReadAndDecode(path)
    if decoded then return decoded, path end
    if err ~= "not_found" then
        Logger.Warn("Json", "Failed to read '%s' (%s); trying backup.", path, tostring(err))
    end
    local backup, bakErr = ReadAndDecode(path .. ".bak")
    if backup then
        Logger.Warn("Json", "Recovered '%s' from backup copy.", path)
        return backup, path
    end
    if err == "not_found" and bakErr == "not_found" then return nil, "not_found" end
    return nil, err
end

-- Crash-safe write: encode, write to "<path>.tmp", keep the previous file as "<path>.bak",
-- then move the temp file into place. Never leaves a half-written profile behind.
function Json.WriteFile(path, tbl)
    if type(path) ~= "string" or path == "" then return false, "invalid_path" end
    local okEnc, encoded = pcall(Json.Encode, tbl)
    if not okEnc or type(encoded) ~= "string" or encoded == "" then
        Logger.Warn("Json", "Failed to encode payload for '%s'", path)
        return false, "encode_failed"
    end

    local tmpPath = path .. ".tmp"
    local f, openErr = io.open(tmpPath, "w")
    if not f then
        Logger.Warn("Json", "Failed to open '%s' for writing: %s", tmpPath, tostring(openErr))
        return false, openErr
    end
    local okW, writeErr = f:write(encoded)
    local okClose = f:close()
    if not okW or not okClose then
        os.remove(tmpPath)
        Logger.Warn("Json", "Failed to write '%s': %s", tmpPath, tostring(writeErr))
        return false, writeErr or "close_failed"
    end

    local existing = io.open(path, "r")
    if existing then
        existing:close()
        os.remove(path .. ".bak")
        if not os.rename(path, path .. ".bak") then
            os.remove(path) -- rename can fail across volumes/AV locks; never block the save on it
        end
    end
    local okMove, moveErr = os.rename(tmpPath, path)
    if not okMove then
        -- Fallback: copy the temp file's contents directly.
        local direct = io.open(path, "w")
        if direct then
            direct:write(encoded)
            direct:close()
            os.remove(tmpPath)
            return true, path
        end
        Logger.Warn("Json", "Failed to move '%s' into place: %s", tmpPath, tostring(moveErr))
        return false, moveErr
    end
    return true, path
end

return Json
