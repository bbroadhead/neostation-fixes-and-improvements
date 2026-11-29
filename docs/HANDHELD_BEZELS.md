# Handheld bezel setup on SteamOS

The local pack is **Handheld Bezels Pack v2.0, version 2.1.0**, by **ci2own**. The author credits and RocketLauncher format are documented on the [LaunchBox release page](https://forums.launchbox-app.com/files/file/2429-handheld-bezels-pack-v20/). The release page and the local PNG/INI pairs provide no redistribution grant. Keep the original images, sidecars and derivative thumbnails local. The app and public AppImage contain the reader and renderer.

From a source checkout, install your existing copy for the active Flatpak RetroArch installation:

```bash
python3 tool/install_handheld_bezels.py assets/images/bezels
```

The tool copies paired assets to `~/.var/app/org.libretro.RetroArch/config/retroarch/neostation-border-packs/handheld-2.1.0/`, preserving their relative paths. It skips macOS metadata and keeps RetroArch settings and the original pack intact. An existing identical installation is accepted. Use `--retroarch-root` to stage an isolated test copy. The installer refuses to overwrite different local files.

Open **Settings → Visual Profiles**, choose the system or configured RetroArch core, and use the border selector. A thumbnail and the display-opening preview identify the current selection. Save applies that choice for the selected scope. Select **None** for native gameplay framing with the current shader preference. The game emulator settings can override a profile for an individual game. The original TV overlay is excluded; a stored ID for it resolves to native framing without a NeoStation overlay.

## Compatibility

The reader matches the system folder, validates the sibling RocketLauncher INI, deduplicates exact PNG bytes per system, and uses the declared region and the image’s actual clear pixels together. It keeps the artwork’s native proportions, normally filling the monitor and cropping only the decoration. Launch-time PNG and CFG files are temporary. Since build 2142, an explicit border selection applies after simple native core, folder and game overrides for that session. Native configurations involving includes, rotation or a video-driver change keep their layout. None keeps the native override behavior.

The available single-opening catalog covers Game Boy, Game Boy Color, Game Boy Advance, Game Gear, PSP, Atari Lynx, Neo Geo Pocket/Color, WonderSwan/Color, Mega Duck, Pokémon Mini and Watara Supervision. WonderSwan variants are filtered by portrait/landscape where the active geometry is available. Existing compatible single-opening DS and 3DS borders remain available. Switch and the remaining legacy systems lack a supported native overlay path or system mapping in this integration. Standalone Dolphin retains the previous launch-only resolution profiles.

Small single-screen openings in the ci2own collection also offer a **Zoomed** choice. It crops the decorative artwork at render time, positions the opening inside the display, and recomputes the clear gameplay area. The regular choice and PNG stay available. See the [1280 × 800 bezel coverage audit](BEZEL_COVERAGE.md) for measurements and the six bundled GermanTacos overlays for N64 and PlayStation.

| System | Compatible local variants |
|---|---:|
| Game Boy, Game Boy Color, Game Boy Advance | 1 each |
| Game Gear | 1 |
| PSP | 3 |
| Atari Lynx | 2 |
| Neo Geo Pocket, Neo Geo Pocket Color | 1 each |
| WonderSwan | 2 across both orientations |
| WonderSwan Color | 4 across both orientations |
| Mega Duck, Pokémon Mini, Watara Supervision | 1 each |
| Nintendo DS | 1 split-window variant with the layout below |
| Nintendo 3DS | 13 from the separate Retro808 archives |

### Nintendo DS split-window shell

Build 2147 also provides Graphite choices for fixed stacked and side-by-side DS layouts with no gap. The system editor and per-game editor resolve the chosen core and use its effective layout before showing bezels. A packaged side-by-side melonDS DS session produced a complete 1024 × 384 viewport with both game screens. The active eight-layout cycling configuration still uses the core's native framing.

Build 2143 fits the pack’s two DS openings separately when the selected core is **melonDS DS** with one fixed **Top/Bottom** or **Bottom/Top** layout and a compatible gap. The local artwork passed validation at 1280 × 800 with a **100-pixel gap**. The border picker uses the active core or game options. For a per-core profile, set the layout and gap in RetroArch’s native core options before opening the picker. Size and position are fixed for this shell so neither game screen drifts under the hinge. NeoStation reads the options and leaves them on disk unchanged. Layout cycling, incompatible gaps, and unsupported cores keep the native presentation. On-device touch and gameplay validation remain open. [melonDS DS core documentation](https://docs.libretro.com/library/melonds_ds/)

The pack’s 3DS shell still requires independent screen placement. The documented Citra libretro core offers fixed layouts without a gap adjustment. NeoStation skips this shell to prevent occlusion. [Citra core options](https://docs.libretro.com/library/citra/#core-options)

### Nintendo 3DS local alternatives

Build 2147 includes Graphite variants for stacked, side-by-side and large-and-small layouts in Citra. The installed core reported a 1920 × 960 framebuffer for large-and-small. A packaged launch fitted that framebuffer inside a clear 1150 × 575 viewport. Earlier imported PNGs were validated against the stacked configuration and appear only for that layout. Physical touch, other cores and Gaming Mode remain open.

The Retro808 Nintendo 2DS and Nintendo 3DS XL archives from Downloads supplied 13 distinct local choices, six 2DS and seven 3DS XL. Their contiguous openings passed geometry checks for Citra's stacked Top/Bottom layout at a combined 5:6 aspect ratio. Other archive variants were excluded when the opening could not safely fit both screens or the PNG duplicated an accepted variant. The imported PNGs are under the Flatpak RetroArch configuration's `neostation-borders/3ds/` directory. Keep both original archives for their creator notes and RetroArch coordinate references. The artwork stays local. Build 2145 centers the width-limited stacked viewport in the opening. Both screens were visible in an isolated 1280 × 800 Citra launch using the black 3DS XL variant. Physical touchscreen and Gaming Mode validation remain open.

Use the fixed Steam shortcut path for promoted releases and a separately named AppImage in Downloads for candidate testing. Preserve the last working artifact for rollback.

## Local Downloads artwork

The 47 supplied PNGs were copied byte for byte from `~/Downloads/Bezels/` to the Flatpak RetroArch configuration tree at `neostation-border-packs/downloads-bezels/<system>/`. NeoStation registers the 34 compatible images in `neostation-borders/<system>/` using distinct content-based filenames. The artwork is local to this installation. The build and repository contain the renderer and tests.

Choose the system under **Settings → Visual Profiles → Console Border** and select the new bezel by its filename. The PNGs were checked at 1280 × 800 and 1920 × 1080. RetroArch launch support includes Neo Geo CD, PS2, Virtual Boy, WASM-4, and the GameCube and Wii RetroArch core. Standalone Dolphin and standalone PCSX2 have no NeoStation overlay integration. A compatible installed RetroArch core is required for those systems.

The two DS night variants use sibling INI files with measured boundaries for the two openings. They passed at both resolutions with melonDS DS set to one fixed Top/Bottom or Bottom/Top layout and a 12-pixel gap. The live layout cycling preference was preserved. The other DS and split 3DS art needs a supported screen arrangement or the original shader pipeline. The remaining opaque or edge-only layers and the unassigned game-specific PNG are preserved with the originals.

## ROM hacks

The Console Border picker for a hacks system includes its parent system's bundled and locally imported bezels, including installed DS sidecars. A hacks-only import stays scoped to the hacks system. Selecting a border on either system keeps the other system's profile independent.

## DeSmuME local variants in 2156

All nine DS PNGs supplied under `~/Downloads/Bezels/` have an additional
local variant. Originals and the original 12-pixel-gap options stay in
place. The picker shows the options that fit the active core layout.

- **Top/Bottom or Bottom/Top with a zero screen gap.** The two Night
  variants and the two Vertical variants have adjacent screen openings.
- **Left/Right or Right/Left.** NDS, NDS Hybrid, and NDS Night Hybrid fit
  the two adjacent horizontal screens.
- **Top Only or Bottom Only.** The two Hybrid Hybrid variants use their
  main screen opening. Their smaller opening is filled in for this layout.
  DeSmuME's unequal dual-screen hybrid mode is separate.

The variants were derived locally by opening the existing opaque panels
and adapting the separator between panels to the corresponding framebuffer.
They live in `neostation-borders/ds` under the Flatpak RetroArch
configuration and are shared with DS Hacks. DS layout sidecars are local
metadata. The AppImage and source tree contain no personal artwork.
