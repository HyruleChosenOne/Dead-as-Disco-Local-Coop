<p align="center">
  <img src="assets/header_logo.png" alt="Dead as Disco - Local Co-op" width="540" />
</p>

<h1 align="center">Dead as Disco - Local Co-op</h1>

<p align="center">
  2-player local co-op for <strong>Dead as Disco</strong>, built on RE-UE4SS.<br/>
  Version <strong>1.1.1</strong> · Game on Unreal Engine 5.8 (Winter Lights Update) · RE-UE4SS v4.0.0+
</p>

---

## Features

- **Drop-in / drop-out co-op** in the Dive Bar and every stage. Default setup is keyboard & mouse for Player 1 and a controller for Player 2. Two controllers are supported too.
- **Split-screen or shared camera:** horizontal split, vertical split, or a single Shared Arena camera with `PLAYER 1` / `PLAYER 2` tags and colored floor rings.
- **Native Player 2 HUD:** hearts, execution tokens, Fever bar, combo multiplier and boss ability slots.
- **Revive system:** a fatal hit downs you inside a revive ring while your partner is standing. Stand in the ring, or hold a button to revive faster. It's Game Over only if both players are down.
- **Co-op enemy AI:** enemies split their attention between both players and leave a downed player alone.
- **Independent Player 2 builds:** separate boss abilities, Idol skill tree upgrades and dance moves, saved to `p2_profile.json` without touching Player 1's save.
- **Player 2 wardrobe:** mix individual Charlie cosmetics, pick from 16 outfit presets, or play as an installed Character Slot Mod (CSM) from `Pagoda/Content/Paks/~mods`.
- **Player 2 menu:** a full customization menu in the Dive Bar, plus a paused quick menu during stages.
- **Shared pause menu:** either player can control the pause and settings menus.
- **Experimental (optional):** neon rim tints, playable boss/enemy models, and a diagnostics view. Turn them on in **P2 Menu → Settings**.

## Controls

| Action | Controller | Keyboard |
| :--- | :--- | :--- |
| Connect Player 2 | Hold `L3 + R3` | `F6` |
| Open / close Player 2 menu | P2 `Select / View` | `F2` |
| Change screen mode | P2 Menu → Settings | `F9` |
| Revive teammate | Stand in the ring (hold `X` / `A` to speed up) | Stand in the ring (hold `E` / `F`) |
| Disconnect Player 2 | P2 Menu → Settings | P2 Menu → Settings |

## Installation

1. Download a zip from **[Releases](../../releases)**:
   - `Dead_as_Disco_Local_Coop_v1.1.1_With_UE4SS_Prerequisites.zip` includes RE-UE4SS v4.0.0. Use this if you don't have UE4SS yet.
   - `Dead_as_Disco_Local_Coop_v1.1.1.zip` is the mod only, for an existing RE-UE4SS v4.0.0+ install.
2. Extract it into your Dead as Disco folder, the one that contains `Pagoda`.
3. Check that `Pagoda\Binaries\Win64\ue4ss\Mods\mods.txt` has the line `LocalCoopMod : 1`, and that `Pagoda\Binaries\Win64\ue4ss\UE4SS_Signatures\ProcessLocalScriptFunction.lua` exists (both zips include it).
4. Start the game, go to the Dive Bar, and hold `L3 + R3` (or press `F6`).

> RE-UE4SS v3.x does not support the game's current engine version (UE 5.8). Update to v4.0.0 or newer.

## Configuration

Most options (screen mode, HUD scale, revive behavior, controller setup) can be changed in **P2 Menu → Settings**. Advanced defaults are in
`Pagoda\Binaries\Win64\ue4ss\Mods\LocalCoopMod\Scripts\config.lua`.

## Troubleshooting

- **The game crashes right after launch with a UE4SS "Fatal Error":** `ue4ss\UE4SS_Signatures\ProcessLocalScriptFunction.lua` is missing. RE-UE4SS v4.0.0 hooks the wrong engine function on this game's UE 5.8 build without it, and any mod that uses Blueprint hooks (including BPModLoader) then crashes the game.
- **Low FPS:** split-screen renders the scene twice, so expect some drop. If the mod itself gets expensive, `UE4SS.log` shows a `[Perf]` line naming the heaviest parts (also under **Settings → Diagnostics**). Include it when you report an issue.
- **Player 2 won't join:** make sure you're in the Dive Bar or a stage and Player 1 has spawned.
- **A feature stops working after a game update:** turn on Experimental Features and open **Settings → Diagnostics**. It lists any game hooks that no longer resolve. Please include `UE4SS.log` when you report an issue.

## For developers

- Source: `Pagoda/Binaries/Win64/ue4ss/Mods/LocalCoopMod/Scripts/`
- Offline tests (Lua 5.4, no game needed): `lua5.4 tools/tests/run_tests.lua`
- The legacy v2.2 code is archived on the [`archive/legacy-v2.2`](../../tree/archive/legacy-v2.2) branch. The previous release is [v1.0 Experimental](../../releases/tag/v1.0-experimental).

## Credits

- **[HyruleChosenOne](https://github.com/HyruleChosenOne) / [HyliaChosenOne](https://www.nexusmods.com/deadasdisco/mods/1567)**: creator and maintainer
- **[RE-UE4SS team](https://github.com/UE4SS-RE/RE-UE4SS)**: Unreal Engine scripting system
- **Brain Jar Games**: creators of *Dead as Disco*
- **Dead as Disco modding & CSM community**: character mods, templates and testing
