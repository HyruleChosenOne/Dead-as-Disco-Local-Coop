# Dead as Disco - Local Co-op (v1.1.1)

2-player local co-op for Dead as Disco. Requires **RE-UE4SS v4.0.0+** (the game runs on Unreal Engine 5.8).

## Install
Extract the release zip into your Dead as Disco folder (the one with `Pagoda`), make sure `mods.txt` has `LocalCoopMod : 1` and `ue4ss/UE4SS_Signatures/ProcessLocalScriptFunction.lua` is present (it stops UE4SS v4.0.0 crashing this game at startup), then start the game.

## Controls
| Action | Controller | Keyboard |
| :--- | :--- | :--- |
| Connect Player 2 | Hold `L3 + R3` | `F6` |
| Player 2 menu | P2 `Select / View` | `F2` |
| Change screen mode | P2 Menu → Settings | `F9` |
| Revive teammate | Stand in the ring (hold `X` / `A`) | Stand in the ring (hold `E` / `F`) |

## Settings
In-game: **P2 Menu → Settings**. Advanced defaults: `Scripts/config.lua`. Player 2's choices are saved to `p2_profile.json` in this folder.

Full documentation: https://github.com/HyruleChosenOne/dead-as-disco-local-coop
