# NeoStation 2155 on SteamOS

## Launch configuration and saves

The live AppImage was build 2154. The application log selected the EmuDeck
`retroarch.sh` wrapper, whose launch command uses the user-installed
`org.libretro.RetroArch` Flatpak, version 1.22.2. Its active configuration is
`~/.var/app/org.libretro.RetroArch/config/retroarch/retroarch.cfg`. The new
`~/Desktop/NeoStation Saves.desktop` opens the configured microSD save path
in Dolphin. That path is a symlink into the Flatpak's existing `saves`
directory. Both sort-by-core and sort-by-content-directory save flags were
off. The active save-state directory is the sibling `states` path.

Grandia was catalogued under `gbc-hacks` because the translated ROM was in
that library directory. Its pathname determined its library membership.
The newly built inherited emulator list had runtime type
`List<Map<String, dynamic>>`. The raw `List` lookup in
`LauncherService.getLaunchCommand` supplied an `orElse` returning null.
Dart checked that callback against the concrete list type before it searched,
so it could fail even when the intended Gambatte ID was present.
`getPlayerConfig` used the same unsafe pattern. The other nullable fallbacks
in the audit were already on nullable element types.

Launch commands and discovery hints now read one canonical parent
definition. Legacy child emulator IDs resolve against that definition.
Library IDs, ROM paths and per-game settings keys remain distinct.
System and core visual profiles use the parent scopes. Per-game settings
take precedence and legacy child profiles are still available as fallbacks.
The existing child definitions continue to inherit parent extension, BIOS
and hashing rules, with hash-only achievement matching. RetroAchievements
compatibility review moved to Settings → General.

## Internet Archive

All 16 items returned file lists from the public metadata endpoint. Metadata
availability and the absence of access flags do not establish file access or
authorization. The browser recognizes restriction flags and reports HTTP
failures. It uses the user's authorization selection and does not log in to
or bypass controls on a repository.

| Source | Mapping | Observed formats and layout |
| --- | --- | --- |
| RetroAchievementsSets | Recognized `RA - …` directory names | Mostly ZIP in platform directories. Unmapped directories are omitted unless a source mapping is assigned. |
| RetroAchievements3DO | 3DO | CHD |
| RetroAchievementsDreamcast | Dreamcast | CHD and M3U under a shared directory |
| RetroAchievementsGameCube | GameCube | RVZ |
| RetroAchievementsJaguarCD | Jaguar CD | CDI plus grouped CUE/BIN. The queue currently handles CDI. |
| RetroAchievementsPCFX | PC-FX | CHD and M3U |
| RetroAchievementsNeoGeoCD | Neo Geo CD | CHD |
| RetroAchievementsSaturn | Saturn | CHD and M3U |
| RetroAchievementsSegaCD | Sega CD | CHD and M3U under a shared directory |
| RetroAchievementsTGFXCD | TurboGrafx-CD | CHD |
| RetroAchievementsPSP | PSP | CHD, ISO and PBP |
| RetroAchievementsPSX | PlayStation | CHD and M3U, including game-specific directories |
| RetroAchievementsWii | Wii | RVZ and WAD |
| RetroAchievementsPS2A_G, PS2H_R, PS2S_Z | PlayStation 2 | Three CHD collections combined in one category |

The Linux Home Screen opens the downloader. It supports custom Internet
Archive items, manual repository-to-library mapping, metadata caching,
search, sorted and filtered views, a wishlist and a persistent serial queue.
It resolves destinations from reachable configured ROM roots and system
aliases. A manual mapping can target a Hacks library. Filename tags are
used as filters and do not move translations, homebrew or hacks.
Downloads check free space, write staged partials, verify SHA-1 or MD5 when
supplied and publish without replacing an existing ROM. The queue supports
HTTP Range continuation. Recognized explicit M3Us keep their relative
standalone disc paths. Single-file formats and supported compressed
containers are passed through. Completed content uses the targeted importer,
existing RetroAchievements verification and existing artwork scraper.

Current limits include one transfer at a time, no general CUE/BIN/CD track
set or archive extraction workflow, and no authenticated repository
integration. The compatibility column reports evidence for a corresponding
local file when available and otherwise shows unverified. Internet Archive
checksums validate file integrity. They do not establish a RetroAchievements
hash match. Tests used a small locally served synthetic payload for the
download and resume path. The Internet Archive collections were inspected
through metadata without transferring collection ROMs.

## Nintendo DS and Satellaview

The stacked and wide DS Graphite PNGs were present in build 2154. The picker
filtered them out because the geometry resolver recognized only melonDS
variants. It now recognizes DeSmuME's stacked and side-by-side arrangements
for DS and DS Hacks. Split local bezels require a gap compatible with the
actual artwork. The native presentation remains available for hybrid,
single-panel or otherwise unmatched layouts. Selection and preview use the
same geometry as the gameplay overlay renderer.

The supplied bsnes-jg ZIP contains source at revision `92b5ba039bea9`.
It was compiled as a Linux x86_64 libretro core and installed to the Flatpak
RetroArch's configured `cores` directory. The matching core-info filename
was already present. The active BIOS directory already contained both the
supplied headered SMC and a headerless copy, so no BIOS installation or
replacement was needed. They contain the same original Japanese Rev 1
payload, MD5 `fed4d8242cfbed61343d53d48432aced` after the 512-byte copier
header is removed. No compatible English variant was found locally.
[Libretro firmware documentation](https://docs.libretro.com/library/snes9x/)

For eligible Linux SNES, SFC and Satellaview memory packs, bsnes-jg
uses `--subsystem bsx <memory-pack> <BIOS>`. The argument order comes
from the supplied source. Per-game emulator choice can select bsnes-jg
Direct Boot, which uses normal content loading. The standard SNES default
is unchanged. A normal boot reached RetroAchievements initialization in
the isolated account-free smoke test. Subsystem launch bypasses that
initialization in the installed RetroArch version. The readiness UI does
not report subsystem launches as verified. The live RetroArch configuration
still has achievements and Hardcore Mode enabled.
[RetroArch 1.22.2 content loader](https://github.com/libretro/RetroArch/blob/v1.22.2/tasks/task_content.c)
[Upstream subsystem achievements issue](https://github.com/libretro/RetroArch/issues/19160)

## Verification

- Static analysis and the changed-file format check passed. The full offline
  Flutter run passed 4,199 tests. Its one failing assertion required a visible
  directory in the test home. The related test passed in a fixture home as
  part of a clean 164-test targeted run. The pure Dart run passed 479 tests.
- Automated cases compare standard and child launch commands for GB, GBC,
  GBA, NES, SNES, N64, DS and Genesis. They cover missing emulator IDs,
  DeSmuME preview geometry, and HTTP interruption and resume, checksum
  validation, destination mapping and staged multi-disc publication.
- The packaged AppImage booted with isolated copies of the live database.
  SQLite integrity passed and each copy retained all 1,168 ROM rows.
  Grandia launched through the saved GBC Hacks Gambatte choice and rendered
  its publisher screen. Advance Wars and a DS hack ran through DeSmuME.
  The DS and DS Hacks launches used the inherited stacked viewport.
  The candidate rendered both DS screens in the standard game capture.
- Packaged NeoStation selected bsnes-jg for a BS Fire Emblem memory pack
  stored under SNES and passed both content files. All four BS Fire Emblem
  and four BS Zelda episodes completed the short native BS-X startup test.
  Eight installed memory-pack hashes match the local approved
  RetroAchievements catalogue. The short runs used an isolated account-free
  configuration, so this does not verify live achievement sets or unlocks.
- Dolphin confirmed the configured saves URL was open. The package checksum,
  embedded version, bundled DS artwork and packaged binary dependencies
  were checked. The existing Desktop Mode Steam shortcut resolves to 2155
  through its existing path. Build 2154 retains its original checksum in
  the archive.
- Physical Steam Deck controller navigation in Gaming Mode, the full
  per-system hardware matrix, and end-to-end live downloads and artwork
  scraping were outside the runtime checks.
- The installed 2154-path Steam alias was also launched against an isolated
  copied library. Keyboard navigation opened the downloader, searched
  cached Panasonic 3DO metadata and showed the matching entry and the
  configured microSD destination. The Back button restored Home.
