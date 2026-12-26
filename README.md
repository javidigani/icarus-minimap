# Icarus Minimap

A minimap mod for the Steam game **Icarus** that shows your position, teammates, tames and nearby buildings on screen while you play, built as a client-side [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) Lua mod.

- Draws a small minimap in the top-left corner of the screen, using the game's own map textures (no images shipped).
- Shows your facing, teammates, your tames and nearby buildings.
- Marks nearby drills, generators, pumps and beacons with small icons (optional).
- Shows how far away your waypoint and teammates are, on the game's own compass bar (optional).
- Has a settings window with checkboxes (F8). Your choices are remembered between games.
- Respects the game's fog of war: places you haven't explored stay dark.
- Hides itself while a game menu is open.
- Optional browser viewer for a second screen.

It only reads game state. It does not change any game file or save data. It writes three files of its own, `settings.txt`, `fog.png` and `position.json`, in the mod's folder.

## Install with an AI agent

If you use an AI coding agent that can work with files on your PC (for example Claude Code), paste this prompt into it:

```text
Install the Icarus minimap mod from https://github.com/javidigani/icarus-minimap on this
Windows PC, following the "Manual install" steps in its README.

1. Find my Icarus install through Steam (check every Steam library folder listed in
   steamapps\libraryfolders.vdf). The target folder is
   <library>\steamapps\common\Icarus\Icarus\Binaries\Win64.
2. If UE4SS is not already there (no dwmapi.dll and ue4ss folder in Win64), download the
   stable UE4SS v4.0.0 zip (UE4SS_v4.0.0.zip, not the zDEV one) from
   https://github.com/UE4SS-RE/RE-UE4SS/releases and extract dwmapi.dll and the ue4ss
   folder into Win64.
3. Copy the IcarusMinimapBridge folder from the repository into Win64\ue4ss\Mods\, keeping
   its enabled.txt file.
4. Only add new files. Don't change, move or delete any existing game file, and don't
   touch my save data.
5. Before each step, tell me what you will download or copy and where, and wait for my OK.
   At the end, list every file you added so I can remove them later.
```

Then start Icarus and load into a prospect. Check the agent's steps before you approve them, as you would with any download.

## Manual install

No mod manager is needed (no Vortex, no Icarus Mod Manager). You only copy UE4SS and this mod folder into the game's `Win64` folder by hand.

1. Download the **stable UE4SS v4.0.0** release (the `UE4SS_v4.0.0` zip, not the `zDEV` one) from
   https://github.com/UE4SS-RE/RE-UE4SS/releases
2. Extract `dwmapi.dll` and the `ue4ss` folder into
   `<Steam library>\steamapps\common\Icarus\Icarus\Binaries\Win64`.
   These are new files; no existing game file is changed.
3. Copy the `IcarusMinimapBridge` folder from this repository into
   `...\Win64\ue4ss\Mods\`, so you end up with `...\Win64\ue4ss\Mods\IcarusMinimapBridge\Scripts\main.lua`.
   The `enabled.txt` file inside it turns the mod on.
4. Start Icarus and load into a prospect. The minimap appears top-left.

### Optional: second-screen browser viewer

Run `IcarusMinimapBridge\viewer\start-viewer.cmd` while in game. It starts a tiny localhost-only
web server and opens http://localhost:8765/. For terrain in the viewer, put full-map images in
`viewer\maps\` (see the note there). To stop the mod writing `position.json`, set
`WRITE_VIEWER_FILE = false` in `Scripts/main.lua`.

## Controls

| Key | Action |
| --- | --- |
| F8 | Open or close the settings window |
| F7 | Cycle zoom (300 m, 600 m, 1200 m) |

In the settings window, click a row or press its number:

| Number | Option | At first |
| --- | --- | --- |
| 1 | Minimap | on |
| 2 | Player names on the minimap | off |
| 3 | Animal names on the minimap | off |
| 4 | Drills, generators, pumps and beacons | on |
| 5 | Minimap width: 300 m, 600 m or 1200 m | 600 m |
| 6 | Distances on the compass | on |

While the minimap is off, options 2 to 5 stay visible but are disabled. They keep your choices. The compass distances work without the minimap.

F8 closes the window. Esc closes it too, but may also open the game's own menu. Your choices are kept in `settings.txt` in the `IcarusMinimapBridge` folder. Delete that file to go back to the defaults.

If you used the separate `IcarusCompassDistances` mod before, remove it. This mod now does the same, and with both you get every distance twice.

### Fog of war

The minimap clears around the places you have explored, with a soft edge modelled on the game's own map, and updates as you explore.
Buildings and machines in unexplored places are hidden too. Players, your tames and waypoints always show.
If the mod can't read what you have explored, the terrain stays dark. The browser viewer has the same fog.

## Uninstall

Delete the `IcarusMinimapBridge` folder. To remove UE4SS entirely, delete `dwmapi.dll` and the `ue4ss` folder from `Win64`.

## Troubleshooting

Look in `...\Win64\ue4ss\UE4SS.log` for lines starting with `[IcarusMinimapBridge]`.

## Files

| Path | What it does |
| --- | --- |
| `Scripts/main.lua` | Entry point: reads game state, key binds, viewer file |
| `Scripts/overlay.lua` | Builds and draws the in-game minimap widget |
| `Scripts/mapdata.lua` | Map bounds and texture paths per map |
| `Scripts/tracker.lua`, `Scripts/buildings.lua` | Building outlines |
| `Scripts/infrastructure.lua` | Drill, generator, pump and beacon icons |
| `Scripts/compass.lua`, `Scripts/compass_labels.lua` | Distances on the compass |
| `Scripts/settings.lua`, `Scripts/window.lua` | Saved options and the settings window |
| `Scripts/fonts.lua` | Finds the game's own fonts for the settings window |
| `Scripts/fog.lua`, `Scripts/png.lua` | Reads what you have explored and draws the fog of war as an image |
| `Scripts/identity.lua` | Player and tame names and colours |
| `viewer/` | Optional browser viewer |

Tested with Icarus 3.1.1 and UE4SS v4.0.0.

## How does this mod control performance impact and lag?

Icarus can lag on its own, so this mod is built to stay out of the way:

- **Client-side only.** It runs on your PC and sends nothing to the server or other players. It can't add server lag or network traffic, and a dedicated server needs nothing installed.
- **No full-object scans during play.** Scanning every object in the game is what usually causes hitches in UE4SS mods. This mod does one scan per map load to find existing buildings and tames. After that the game tells it when new ones appear, and it looks them up by name.
- **Building outlines are cached.** They are only recalculated when floors are placed or removed (after building pauses for 2 seconds) or when you move 200 m. Never per frame.
- **Infrastructure is read every 2 seconds.** Positions and on/off states of nearby machines are re-read on that timer, not per frame. Machines of the same kind that would overlap share one icon, and an icon fades when everything it stands for is stopped.
- **The fog is drawn in small steps.** Reading and drawing it takes a few milliseconds at a time, ten times a second. The image is redrawn only when you have explored something new, and at most every 5 seconds.
- **Light per-frame work.** Each frame it reads your position and moves a few widgets. The map uses the game's own textures, which are already loaded, so the only image read from disk is the fog, when it has changed.
- **Read-only.** It never changes game state or save data.
- **Optional extras can be turned off.** Turn the minimap, the infrastructure icons or the compass distances off in the settings window (F8). If you don't use the browser viewer, set `WRITE_VIEWER_FILE = false` in `Scripts/main.lua` to stop the small file it writes 5 times a second.

## License

Apache License 2.0, see [LICENSE](LICENSE).
