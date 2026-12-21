# Dead as Disco - Local Co-op (v1.1.0)

2-player local co-op for Dead as Disco. Requires **RE-UE4SS v4.0.0+** (the game runs on Unreal Engine 5.8).

## Install
Extract the release zip into your Dead as Disco folder (the one with `Pagoda`), make sure `mods.txt` has `LocalCoopMod : 1` and `ue4ss/UE4SS_Signatures/ProcessLocalScriptFunction.lua` is present (it stops UE4SS v4.0.0 crashing this game at startup), then start the game.

## Controls
| Action | Controller | Keyboard |
| :--- | :--- | :--- |
| Connect Player 2 | Hold `L3 + R3` | `F6` |
| Player 2 menu | P2 `Select / View` | `F2` |
| Change screen mode | P2 Menu → Options | `F9` |
| Revive teammate | Stand in the ring, dance (`D-pad`) to speed up | Stand in the ring, dancing speeds it up |
| Get up while downed | Mash `A` | Mash `Space` |

## Settings
In-game: **P2 Menu → Options**. Advanced defaults: `Scripts/config.lua`. Player 2's choices are saved to `p2_profile.json` in this folder.

Full documentation: https://github.com/HyruleChosenOne/dead-as-disco-local-coop
