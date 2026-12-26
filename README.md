# RTZ No NPC Mod

**Requires VISE 1.0.1 with the Luau plugin.** For GTA VI Story Mode, offline, on game build 1.0.2.1.

Keep traffic moving while clearing pedestrians, empty the streets for an uninterrupted drive, or turn the mod off for normal NPCs and traffic.

[Download v0.1.5 for Windows x64](https://github.com/apotyonpython/RTZ_NoNPC/releases/download/v0.1.5/RTZ-No-NPC-v0.1.5-Windows-x64.zip) · [RTZ Mod Manager](https://github.com/apotyonpython/RTZ-Mod-Manager/releases/latest) · [Release notes](https://github.com/apotyonpython/RTZ_NoNPC/releases/tag/v0.1.5)

> [!WARNING]
> **Player vehicles left outside may despawn.** Park cars you want to keep in a garage and save your game before enabling the mod.

## Choose how busy the streets are

Press **Ctrl + F1** to cycle through modes while the mod is on. Press **F1** to toggle the mod. You can also open **VISE → Extensions & Custom Menus → RTZ NPC MOD**. The mod remembers your selection.

| Setting | What you see |
| --- | --- |
| **No pedestrians** | Clears NPCs on foot while keeping road traffic. |
| **Empty world** (default) | Clears ambient pedestrians and NPC traffic across the map. |
| **Normal population** | Press F1 to turn the mod off and let the game repopulate the streets. |
| Quiet streets | About 30% of normal pedestrian and vehicle density. |
| Busy streets | About twice the normal pedestrian and vehicle density. |

**Allow up to 30 seconds for the initial cleanup.** You may notice a few stutters or longer frame times as the mod clears NPCs and vehicles that have already loaded. An occasional NPC may still spawn briefly. With **Remove leftovers** enabled by default, the mod clears it as it comes into range.

Story characters and indoor shop staff can remain. The mod pauses during missions and cutscenes by default. If the streets stay empty after you turn it off, restart the game.

## Before and after

| Before · Normal traffic | After · Empty world |
| --- | --- |
| ![Cars traveling on the freeway before cleanup](before-traffic.webp) | ![Empty city freeway after cleanup](after-empty-world.webp) |

**After · Salton interchange**

![Clear ramps and freeway lanes at the Salton interchange](after-interchange.png)

## Install

Close the game and launcher. If you previously used the experimental v0.1.4 build, move `plugins/rtz_nonpc_engine.asi` outside the game folder first. Avoid running multiple crowd or traffic mods together.

**RTZ Mod Manager** — Select your VISE folder, click **Check for updates** and open **Mod library → Available → RTZ No NPC Mod → Install**.

**Manual install** — Download the Windows x64 ZIP above. Merge its `scripts` folder into the folder containing `vise.ini`. Keep both files in their original locations.

- `scripts/rtz_nonpc.luau`
- `scripts/lib/rtz_nonpc_config.luau`

To uninstall, switch the mod off with **F1** and close the game. Choose **Manage → Remove** in RTZ Mod Manager or remove the two files if you installed manually. See [INSTALL.txt](INSTALL.txt) for help.

## Source and license

The [original project archive](https://github.com/apotyonpython/RTZ_NoNPC/releases/download/v0.1.5/RTZ-NPC-MOD-github.zip) includes the tests, VISE notices and an older experimental build. Use the Windows x64 ZIP for gameplay. The release includes the original Luau scripts and requires no additional engine plugin.

[MIT license](LICENSE) · [Changelog](CHANGELOG.md)
