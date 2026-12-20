-- UObject::ProcessLocalScriptFunction for Dead as Disco (PagodaSteam-Win64-Shipping.exe, UE 5.8,
-- Winter Lights Update).
--
-- RE-UE4SS v4.0.0's built-in heuristic resolves this function to an unrelated helper on UE 5.8
-- builds and detours it with the script-function ABI. The game then crashes right after
-- "Event loop start" as soon as any mod registers a Blueprint hook or custom event.
--
-- Anchor: the FFrame::Code (+0x20) / FFrame::Node (+0x10) loads and GNatives table setup 0x1F
-- bytes into the bytecode interpreter (unique in the executable). The prologue is verified so
-- a future game update fails safely instead of hooking the wrong code.
-- Signature from the RE-UE4SS project's UE 5.8 game configs (MIT licence).
local OFFSET_TO_FUNCTION_START = 0x1F
local PROLOGUE_INT32_0 = 0x245C8948 -- 48 89 5C 24
local PROLOGUE_INT32_4 = 0x57565520 -- 20 55 56 57

function Register()
    return "48 8B 42 20 4C 8D 7A 18 48 8B 6A 10 4C 8D 25 ?? ?? ?? ??"
end

function OnMatchFound(MatchAddress)
    local FunctionStart = MatchAddress - OFFSET_TO_FUNCTION_START
    if DerefToInt32(FunctionStart) ~= PROLOGUE_INT32_0 or DerefToInt32(FunctionStart + 4) ~= PROLOGUE_INT32_4 then
        print("[ProcessLocalScriptFunction.lua] prologue mismatch, signature needs updating\n")
        return nil
    end
    return FunctionStart
end
