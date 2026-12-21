# Icarus Minimap

A client-side minimap for the Steam game **Icarus**, built as a [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) Lua mod.

- Draws a small minimap in the top-left corner of the screen, using the game's own map textures (no images shipped).
- Shows your facing, teammates, your tames and nearby buildings.
- Hides itself while a menu is open.
- Unlocks at character level 10 (vanilla level, so servers and other players need nothing). Change `MIN_LEVEL` in `Scripts/main.lua`, or set it to 0 to turn the gate off.
- Optional browser viewer for a second screen.

It only reads game state. It does not change any game file or save data.

## Controls

| Key | Action |
| --- | --- |
| F8 | Cycle: map on, player names, animal names too, map off |
| F7 | Cycle zoom (300 m, 600 m, 1200 m) |

## Install

1. Download the **stable UE4SS v4.0.0** release (the `UE4SS_v4.0.0` zip, not the `zDEV` one) from
   https://github.com/UE4SS-RE/RE-UE4SS/releases
2. Extract `dwmapi.dll` and the `ue4ss` folder into
   `<Steam library>\steamapps\common\Icarus\Icarus\Binaries\Win64`.
   These are new files; no existing game file is changed.
3. Copy the `IcarusMinimapBridge` folder from this repository into
   `...\Win64\ue4ss\Mods\`, so you end up with `...\Win64\ue4ss\Mods\IcarusMinimapBridge\Scripts\main.lua`.
   The `enabled.txt` file inside it turns the mod on.
4. Start Icarus and load into a prospect. The minimap appears top-left once you are level 10 or higher.

### Optional: second-screen browser viewer

Run `IcarusMinimapBridge\viewer\start-viewer.cmd` while in game. It starts a tiny localhost-only
web server and opens http://localhost:8765/. For terrain in the viewer, put full-map images in
`viewer\maps\` (see the note there). To stop the mod writing `position.json`, set
`WRITE_VIEWER_FILE = false` in `Scripts/main.lua`.

## Uninstall

Delete the `IcarusMinimapBridge` folder. To remove UE4SS entirely, delete `dwmapi.dll` and the `ue4ss` folder from `Win64`.

## Troubleshooting

Look in `...\Win64\ue4ss\UE4SS.log` for lines starting with `[IcarusMinimapBridge]`.

## Files

| Path | What it does |
| --- | --- |
| `Scripts/main.lua` | Entry point: level gate, key binds, viewer file |
| `Scripts/overlay.lua` | Builds and draws the in-game minimap widget |
| `Scripts/mapdata.lua` | Map bounds and texture paths per map |
| `Scripts/tracker.lua`, `Scripts/buildings.lua` | Building outlines |
| `Scripts/identity.lua` | Player and tame names and colours |
| `viewer/` | Optional browser viewer |

Tested with Icarus 3.1.1 and UE4SS v4.0.0.

## License

Apache License 2.0, see [LICENSE](LICENSE).
