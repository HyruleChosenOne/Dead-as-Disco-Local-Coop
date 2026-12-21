<p align="center">
  <img src="assets/header.png" alt="Dead as Disco - Local Co-op" />
</p>

<h1 align="center">Dead as Disco - Local Co-op</h1>

<p align="center">
  2-player local co-op for <strong>Dead as Disco</strong>, built on RE-UE4SS.<br/>
  Version <strong>1.1.0</strong> · Game on Unreal Engine 5.8 (Winter Lights Update) · RE-UE4SS v4.0.0+
</p>

<p align="center">
  <img src="assets/p2-menu-framed.png" alt="The Player 2 menu, styled like the game's Cosmetics station" width="640" />
</p>

---

## Features

- **Drop-in / drop-out co-op** in the Dive Bar and every stage. Default setup is keyboard & mouse for Player 1 and a controller for Player 2. Two controllers are supported too.
- **Split-screen or shared camera:** horizontal split, vertical split, or a single Shared Arena camera with `PLAYER 1` / `PLAYER 2` tags and colored floor rings.
- **Native Player 2 HUD:** hearts, execution tokens, Fever bar, combo multiplier and boss ability slots.
- **Revive system:** a fatal hit knocks you down instead of ending the run. Your partner revives you by standing in the ring, and dancing next to you speeds it up. After a few seconds you can also mash to get up on your own, with less health. It's Game Over only if both players are down.
- **Co-op enemy AI:** enemies split their attention between both players and leave a downed player alone.
- **Independent Player 2 builds:** separate boss abilities, Idol skill tree upgrades and dance moves, saved to `p2_profile.json` without touching Player 1's save.
- **Player 2 wardrobe:** mix individual Charlie cosmetics, pick from 16 outfit presets, or play as an installed Character Slot Mod (CSM) from `Pagoda/Content/Paks/~mods`.
- **Player 2 menu:** laid out like the game's Cosmetics station, with paged grids for wardrobe, boss abilities, dances and Idol upgrades, plus a paused quick menu during stages.
- **Shared pause menu:** either player can control the pause and settings menus.
- **Experimental (optional):** neon rim tints and playable boss/enemy models. Turn them on in **P2 Menu → Options**.

## Controls

| Action | Controller | Keyboard |
| :--- | :--- | :--- |
| Connect Player 2 | Hold `L3 + R3` | `F6` |
| Open / close Player 2 menu | P2 `Select / View` | `F2` |
| Change screen mode | P2 Menu → Options | `F9` |
| Revive teammate | Stand in the ring, dance (`D-pad`) to speed up | Stand in the ring, dancing speeds it up |
| Get up while downed | Mash `A` | Mash `Space` |
| Disconnect Player 2 | P2 Menu → Options | P2 Menu → Options |

In the Player 2 menu: `LB` / `RB` switch tabs, `LT` / `RT` switch categories, `A` equips, `Y` runs the extra action shown in the footer, `B` closes.

## Installation

1. Download a zip from **[Releases](../../releases)**:
   - `Dead_as_Disco_Local_Coop_v1.1.0_With_UE4SS_Prerequisites.zip` includes RE-UE4SS v4.0.0. Use this if you don't have UE4SS yet.
   - `Dead_as_Disco_Local_Coop_v1.1.0.zip` is the mod only, for an existing RE-UE4SS v4.0.0+ install.
2. Extract it into your Dead as Disco folder, the one that contains `Pagoda`.
3. Check that `Pagoda\Binaries\Win64\ue4ss\Mods\mods.txt` has the line `LocalCoopMod : 1`, and that `Pagoda\Binaries\Win64\ue4ss\UE4SS_Signatures\ProcessLocalScriptFunction.lua` exists (both zips include it).
4. Start the game, go to the Dive Bar, and hold `L3 + R3` (or press `F6`).

> RE-UE4SS v3.x does not support the game's current engine version (UE 5.8). Update to v4.0.0 or newer.

## Configuration

Most options (screen mode, field of view, HUD size, revive options, controller setup) can be changed in **P2 Menu → Options** and are remembered between sessions. Revive timings are under `Revive` in
`Pagoda\Binaries\Win64\ue4ss\Mods\LocalCoopMod\Scripts\config.lua`.

## Troubleshooting

- **The game crashes right after launch with a UE4SS "Fatal Error":** `ue4ss\UE4SS_Signatures\ProcessLocalScriptFunction.lua` is missing. RE-UE4SS v4.0.0 hooks the wrong engine function on this game's UE 5.8 build without it, and any mod that uses Blueprint hooks (including BPModLoader) then crashes the game.
- **The game crashed while loading a custom character:** that character mod was built for an older game version. The mod skips it automatically from then on and says which one it was. Delete `csm_blocked.json` in the `LocalCoopMod` folder to try it again after updating that character mod.
- **Low FPS:** split-screen renders the scene twice, so expect some drop. If the mod itself gets expensive, `UE4SS.log` shows a `[Perf]` line naming the heaviest parts. Include it when you report an issue.
- **Player 2 won't join:** make sure you're in the Dive Bar or a stage and Player 1 has spawned.
- **A feature stops working after a game update:** `UE4SS.log` lists any game function the mod can no longer find (lines with `Missing expected`). Please include it when you report an issue.

## For developers

- Source: `Pagoda/Binaries/Win64/ue4ss/Mods/LocalCoopMod/Scripts/`
- Offline tests (Lua 5.4, no game needed): `lua5.4 tools/tests/run_tests.lua`
- The legacy v2.2 code is archived on the [`archive/legacy-v2.2`](../../tree/archive/legacy-v2.2) branch. The previous release is [v1.0 Experimental](../../releases/tag/v1.0-experimental).

## Credits

- **[HyruleChosenOne](https://github.com/HyruleChosenOne)**: creator and maintainer
- **[RE-UE4SS team](https://github.com/UE4SS-RE/RE-UE4SS)**: Unreal Engine scripting system
- **Brain Jar Games**: creators of *Dead as Disco*
- **Dead as Disco modding & CSM community**: character mods, templates and testing
