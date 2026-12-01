# Known issues and validation gaps

| Area | Observed behavior and attempted fix | Current status |
|---|---|---|
| GBA viewport | RetroArch 1.22 adds bias to custom viewport coordinates. 2140 removes the extra offset. mGBA reported 240 × 160 at 1280 × 800 Vulkan output. The screenshot was black. | Fix recovered in `06fbdce`. The 2141 picker fits the imported GBA border in preview. Physical gameplay alignment remains open. |
| Collections Back | Earlier fix `4b3b13f` regressed on the preview path. 2140 restores the browser and populated-view buttons. Packaged click returned to systems. | Physical controller and view matrix pending. |
| Profiles and borders | 2138 exposed aggregate entries in the system list. 2139 removed them. Nested Gamescope NES capture showed both artwork and gameplay but only partial output. A smoke run refreshed live core options, then restored them byte-for-byte. | Broader gameplay, Hardcore, standalone coverage, assets and license verification remain open. |
| Desktop L/R | Steam Input Desktop keyboard layout emitted Left Ctrl and Left Alt, while virtual-gamepad indices were already mapped. `a698a8d` adds standalone bumper taps under KDE on Deck. | Physical Desktop/Gaming Mode checks pending. Preserve working Gaming Mode path. |
| ScreenScraper 403 | Browser sign-in alone could not establish API authorization. Local builds require separately authorized developer and user credentials. Early fixes classify errors, avoid repeated auth failures and preserve media. Later settings persist both separately. | Live signed-in validation, ambiguous title matching and throughput remain open. |
| SteamGridDB regression | Dialog saved without validation. Shared RA lookup could override the requested title; 404 stopped fallback; cdn2 downloads were rejected in 2136. `bf0af2b` and `289915e` repair both paths. | 2137 live success and isolated assignment verified. Full Gaming Mode and bulk check pending. |
| Libretro | One public lookup returned 404 during 2136 smoke. Earlier sample downloads and cache/retry paths worked. | Treat missing thumbnails independently and check cross-provider fallback. |
| RA login / outages | Profile log showed 401 and bulk 429; 503/offline caching addressed earlier. Game-launch “login expired” came from RetroArch. Save on Quit was initially off, then settings persisted while token stayed empty. Owner later reported working. | Verify sign-in across game/emulator restarts. Dolphin in-game sign-in/unlocks independently unverified. |
| CHD / duplicate ROMs | Exit 139 traced to mixed Zstandard libraries in CHD initialization; `9c25260` isolates codecs, smoke processed eight candidates. `fe840b2` skips byte-identical files. Separate GD-ROM padding correction `933b8ad` matched an existing Dreamcast file. | Original empty hang report remains unexplained. The roadmap branch now integrates the GD-ROM fix. Physical disc switching, save continuity and Hardcore remain open. |
| GameCube and catalogue | Whole-file RVZ hash caused incorrect Unverified results. Dolphin logical-disc hashes identified 19 of 20 indexed RVZs as compatible. Catalogue refresh now includes zero-achievement games. | Correct hash alone cannot verify in-game eligibility. Some catalogue matches remain unresolved and need official confirmation. |
| Scrape and metadata coverage | Batch progress, resume, failure review and retries exist, and new artwork stores provenance. Search normalization fixes Tara’s Adventure in fixtures. | Durable failure history, complete field provenance and manual editing, authorized manuals, full signed-in provider parity, throttle behavior and physical tests remain open. |
| Source parity and releases | Older recovery AppImage is stripped and had customizations absent from Git. Integration restored recoverable assets/definitions and preserved 1,415 entries in an isolated copy. | Exact behavior parity, reproducible 2140 source identity and physical launch matrix remain open. The 2140 dirty source was recovered in `06fbdce`. The standalone, split-screen and physical validation work remains open. |

The pack’s DS shell passes fit validation with one stacked layout and a 100-pixel gap in melonDS DS. The installed core currently has layout cycling configured, and NeoStation preserves that preference. The split-window 3DS shell remains excluded because the installed Citra layout has no documented gap control. Native touch and physical gameplay validation remain open.

The active Flatpak configuration contains native Pegasus overrides for Gambatte GB/GBC and Genesis Plus GX Game Gear. Build 2141 could skip the selected NeoStation bezel in these cases. Build 2142 appends the original core, folder and game overrides in order, then appends the temporary NeoStation layout for supported configurations. Includes, rotation or video-driver changes, and ambiguous archive paths still keep the native layout. The native RetroArch smoke confirmed the final viewport on an isolated display. The affected GB/GBC/Game Gear configurations still need physical validation.

The NeoStation Achievements panel supports opening Guides, but the emulator is a separate process. A Flutter panel cannot be assumed visible over the fullscreen game in Steam Gaming Mode. The public Gamescope workflow documents nested compositing, without a verified NeoStation overlay and global hotkey integration. The cross-mode sidebar and live unlock event path require on-device integration and validation. [Gamescope documentation](https://github.com/ValveSoftware/gamescope)

The 2144 readiness indicator reports a preflight based on ROM hash, resolved core, account, Hardcore configuration and current frontend API health. The warning and recovery notifications likewise observe the frontend API. Live emulator session acknowledgement and submission failures still require an emulator-specific signal. Confirm account, unlock and Hardcore continuity across real disc switches before closing the multi-disc phase.

The 3DS alternatives from the Retro808 archives passed stacked Citra viewport geometry checks. Their in-game screen placement and touch still need a physical test. The original two-window 3DS shell from the ci2own pack remains excluded.

## Web artwork provider

Heronite's DuckDuckGo results request returned a challenge from the Steam Deck during the November 27 investigation. The fallback providers use HTML parsers with no stable API contract. From the Web remains pending provider approval. See [development progress](DEVELOPMENT_PROGRESS.md).

## SteamOS 2155 follow-up

- RetroArch 1.22.2 skips achievement initialization for subsystem content. The bsnes-jg BS-X launch can load BIOS and game together. Direct Boot reaches the normal achievement initialization path, with per-title playability and authenticated achievement recognition still to verify. [RetroArch issue](https://github.com/libretro/RetroArch/issues/19160)
- DeSmuME fixed stacked and side-by-side geometry is recognized. Split bezels need a matching transparent hinge gap. There is no bundled DeSmuME single-screen or hybrid bezel.
- The ROM downloader's queue is serial. General archive extraction, dependent CUE/BIN tracks, authenticated repositories, and a remote RetroAchievements entry-to-hash catalog remain open. The installed-library compatibility labels use local verified evidence.

## Downloader and physical deletion

- Elektor TV Games Computer has no bundled system mapping. DS and DSi share the Nintendo DS system and keep distinct repository toggles.
- Ownership currently uses exact SHA-1 and MD5 values of the files stored by Internet Archive. Playlists, extracted ROMs with only a remote ZIP checksum, and entries with absent compatible hashes stay unconfirmed.
- Desktop deletion traverses M3U, CUE, GDI and CCD descriptors. Android SAF deletion covers the explicitly selected file. The deletion service passed a disposable multi-file fixture on the mounted microSD. Physical touchscreen, Gaming Mode, Steam’s on-screen keyboard, and the full microSD UI path still need a hardware pass.
