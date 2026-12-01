# NeoStation project memory

Snapshot 2026-11-24. The project is a gamepad-first Flutter emulation frontend. The owner’s development target is Steam Deck on SteamOS at 1280 × 800. Upstream is `misobadev/neostation-frontend`. Push owner work to `bbroadhead/neostation-fixes-and-improvements`. Ask before opening an upstream PR. Preserve the upstream remote, release artifacts, user data and emulator configuration. Back up AppImages and take consistent SQLite snapshots before migration or tests that could touch user state. Use isolated profiles for testing and keep binaries, private audit outputs, credentials and logs out of Git.

## Current state

The active checkout is `feature/steam-deck-visual-profiles`. Commit `06fbdce` preserves the recovered 2140 Visual Profiles, GBA viewport and Collections Back source and adds local handheld-pack integration for 2141. The local visual audit and private reports remain outside Git. The older `fix/screenscraper-steamos` worktree was clean at `bc765f3`. See [BUILD_HISTORY.md](BUILD_HISTORY.md) for artifact evidence.

The Steam shortcut was rechecked targeting 2140 before the handheld-border work. Builds 2137 and 2140 were backed up. Build 2145 is the latest candidate and centers stacked Citra screens in custom 3DS bezels. It includes build 2144’s artwork and RetroAchievements roadmap changes. Build 2143 added split-window DS fitting for a fixed stacked layout in melonDS DS and retains 2142’s launch-only native override handling. The existing shortcut path remains reserved for promotion after hardware validation. GBA gameplay alignment remains unverified on the physical device. Flatpak RetroArch via EmuDeck was the actual launch path. The November 23 audit found Vulkan, Hardcore enabled and 94 installed cores. Keep selected emulators and cores, the working graphics backend, live configs and native overrides. Prefer temporary launch configuration and emulator-native mechanisms.

November 25 follow-up. Official stable beta `v0.16.1+2134` was already in the fork. Build 2145's exact source has a recovery branch and a verified AppImage backup. The current development branch is `feature/steamos-stable-2145-refinements`. Preview 2150 is the latest verified package. It includes zoomed handheld borders, fixed DS and 3DS layouts, separate Shader and Console border tabs, backend-filtered shader discovery, and independent per-game inheritance. The compatibility review keeps failed hashing and unavailable verification separate from incompatible ROMs and exports filtered or all unmatched rows to CSV. See the [coverage audit](docs/BEZEL_COVERAGE.md) and [build history](BUILD_HISTORY.md).

November 27 continuation. Build 2152 is installed in the owner's Documents directory. Build 2151 is archived and its former path is a compatibility link used by the Steam shortcut. The development branch also contains the Atari Lynx hash fix in `19d0680`. See [development progress](DEVELOPMENT_PROGRESS.md) for the directory policy, implementation, provider decision, tests, and current candidate.

November 28 local bezels. Build 2154 is installed with shared hacks bezels and Game Boy Hacks next to Game Boy. Builds 2152 and 2153 are archived. See [local bezel setup](docs/HANDHELD_BEZELS.md) for the installed catalog and supported RetroArch layouts.

## Decisions and requirements

- **Visuals.** Sharp & Clean is the preferred preset, with Enhanced, Authentic and Custom also available. Favor sharp scaling, correct proportions and full gameplay visibility. Use integer scaling when sensible and sharp fractional scaling otherwise. Prefer lightweight shaders and optional LCD/CRT effects. Treat 3D internal resolution separately from the viewport, especially for PSP. Fit gameplay inside the border opening even if that means shrinking it. Decorative edges may be cropped. Support portrait, vertical arcade and dual-screen arrangements with a safe fallback. Preserve controller behavior, latency, frame pacing, Hardcore, native configs and automatic launch behavior. Resolve game, core and system preferences with persisted overrides and restoration of inherited settings.
- **Bezels.** Owner-provided source is `assets/images/bezels/` under `/home/deck/neostation-stable-integration`. The checkout contains 39 PNG/INI pairs and macOS metadata. The local installer copies the pairs into NeoStation’s dedicated pack directory alongside Flatpak RetroArch. The original art is by ci2own and stays local because redistribution permission is unverified. The antique TV preset is excluded. See [handheld bezel setup](docs/HANDHELD_BEZELS.md).
- **Artwork.** Grid cards show the chosen cover with preserved aspect ratio and a defined missing-cover placeholder. Give cover, title screen, screenshot, icon, logo and hero independent slots. The artwork panel in carousel and details supports saved Dynamic, Stacked and Fan layouts. Dynamic is the default. Game lists use a larger, non-overlapping icon and a divider after the last favorite instead of inline hearts. Maintain separate displayed title, scrape title and ROM path. Manual overrides are per ROM path and category and survive refreshes, force-scrapes and restarts until explicitly replaced or reset.
- **Automatic media priority.** November 22 SteamGridDB instructions take precedence over the earlier RetroAchievements-first and integration-era NeoAssets-first orders. The default order is SteamGridDB → hash-verified RetroAchievements → Libretro → NeoAssets → ScreenScraper per missing asset. Users can promote an enabled provider through Preferred artwork source. Honor enabled providers, accept only valid category-appropriate assets, prefer the first valid cover deterministically, preserve cache and manual assignments, and isolate provider failures. Manual search gathers candidates across enabled sources, with labels and per-category selection, including Logo. The earlier request that RetroAchievements be “top priority” in the gallery leaves manual candidate presentation order unspecified after the subsequent automatic-priority change.
- **Scraping and metadata.** Preserve staged Apply/Cancel, reset and custom import, reusable remote thumbnails, submitted-title search and manual match persistence. Provide a resumable, cancellable full-library scrape with meaningful counts, category-level errors and missing-only retries. Track provenance and avoid needless re-downloads. Guard ambiguous title/region/revision/hack/translation and multi-disc matches. Keep persisted credentials separate by provider, put ScreenScraper Login between SteamGridDB and ScreenScraper developer settings, and show validation results in the UI. Preserve account-limited worker controls. Distinguish auth, throttling, malformed data, network and transient service errors. Details should make available metadata, file information, user edits, play history and verified achievements readable and copyable where applicable.
- **Achievements.** Web API auth in NeoStation and emulator gameplay sign-in are separate. Verify identity using platform-appropriate ROM hashes and official supported hashes. A manual association never establishes achievement eligibility by itself. Distinguish supported, unsupported hash, zero achievements and unverified. Keep credentials and library inventories private. Preserve verified manual mappings on recheck. The compatibility review is the final home item by default and can be hidden in Settings. Existing local match evidence is preserved, and the generated review is hidden from Collections.
- **Library/navigation.** Preserve one-ROM and folder imports in place, duplicate safeguards, custom systems and inherited hacks metadata/launch behavior with separate categories. Arduboy has a dedicated home card even when empty. Keep Collections Back visible and controller-reachable in grid/carousel and populated views. Settings must remain visible regardless of discovery tab toggles. Preserve working Gaming Mode input and test Desktop Mode shoulder mapping independently.

## Open interpretation

Sharp & Clean is the explicit default preset. The current preview leaves existing systems disabled until opt-in to preserve native presentation. Confirm first-run/default enablement semantics before changing existing profiles. Grid and compact list views keep their cover and icon roles. The direct video action and artwork editing still expose individual media categories.

See [ROADMAP.md](ROADMAP.md), [KNOWN_ISSUES.md](KNOWN_ISSUES.md), [SESSION_LOG.md](SESSION_LOG.md), and [BUILD_HISTORY.md](BUILD_HISTORY.md).

November 28 follow-up. Build 2155 retains the current Steam shortcut and archives 2154. The live NeoStation launcher uses the user Flatpak RetroArch through EmuDeck. `NeoStation Saves` opens its configured saves path. Child games use canonical parent definitions for launch while preserving library membership. The downloader and DeSmuME changes are in `cbf424e`. The installed bsnes-jg core uses the supplied original Japanese BS-X Rev 1 BIOS for subsystem boot. RetroArch 1.22.2 excludes that load path from achievements initialization. See [SteamOS 2155](docs/STEAMOS_2155.md).

November 28 downloader follow-up. Build 2156 has the keyboard/controller
system dropdown, responsive cover grid and explicit focus contrast.
Its default target is each system's folder under `~/Documents/Roms`.
The downloader uses RetroAchievements box art where the catalogue and
connected account supply it. Nine local DS variants support stacked
zero-gap, side-by-side, and single-screen layouts. See
[build history](BUILD_HISTORY.md) and [local bezel layouts](docs/HANDHELD_BEZELS.md).

November 30 downloader follow-up. The downloader uses a shared, single-transfer
queue with targeted imports, pause and resume, cancellation, retries and status
in the Home header. Internet Archive metadata verified 40 folders and 12,185
original files in RetroAchievementsSets. The built-in mappings cover 39 folders.
Nintendo DS and DSi have independent source controls inside the Nintendo DS card.
Elektor TV Games Computer has no bundled NeoStation system. Stored-file SHA-1
and MD5 drive the ownership badge. Search uses the Home X action and focuses the
name input. Game deletion previews physical paths, protects shared disc files
and clears the matching library path after filesystem deletion.

Build 2158 uses Home system cards in Repositories. Select a card to manage
that system's sources. Back restores focus to the card. Build 2157 is archived.
See [build history](BUILD_HISTORY.md) for the installed path and verification.
