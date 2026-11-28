# NeoStation continuation

## Baseline and branch

The development branch is `feature/steamos-stable-2145-refinements` on the owner's fork. This continuation started at `19d0680`, the Atari Lynx playable cartridge hash fix. The previous published source tip was `fb8aec2`, which includes targeted ROM scan feedback, compatibility export, per-game visual profile inheritance, and game settings dismissal fixes.

The verified starting artifact is `/home/deck/Documents/neostation/neostation-linux-x86_64-0.16.1+2151-steamos-library-and-achievements-preview.AppImage`. It matches SHA-256 `3a4e43b57a5e0e13b41437199e4c1e01f04b7b9ab861c2b3050cc351a965f694`. Desktop startup passed from that location. The copied SQLite profile passed its integrity check and retained 1,413 ROM records. The existing Steam shortcut used that filename. The archive directory is `/home/deck/Documents/neostation/neostation-archive/`.

## Installed build

Build 2152 is installed at `/home/deck/Documents/neostation/neostation-linux-x86_64-0.16.1+2152-steamos-artwork-and-library-preview.AppImage`. It contains the application source from `b6d3807e0f50b30ceadf351f9465bec37b64d3e7` on `feature/steamos-stable-2145-refinements`, including the earlier Lynx fix. The 2151 AppImage and its checksum sidecar were preserved in `/home/deck/Documents/neostation/neostation-archive/`. The only AppImage binary in the main directory is 2152. A relative symlink at the old filename preserves the existing Steam shortcut target while Steam is running. Desktop startup through that exact installed path passed the isolated database check.

## Implementation

- The common artwork panel uses one NeoGlass surface for Dynamic and omits the wheel. Stacked and Fan lead with the wheel or cover and deduplicate file paths. Saved `rows` preferences migrate to `fan`.
- Options and the artwork gallery use the same NeoGlass styling and preferences as the game list. The Favorites divider is white and overlays the existing row bounds.
- Bumper and swipe navigation skip the standalone cover and screenshot/video tabs. The existing direct video action and background playback use the same video implementation.
- Both the artwork gallery and Settings → Scraping → Media expose Remove for assigned art. A per-ROM, per-category file records an explicit clear without deleting cached media or requiring a SQLite migration. Read-time fallback and the automatic Libretro and ScreenScraper write paths honor the marker. Selecting a new image clears it. The existing Reset to Default action permits fallback again.
- The dedicated achievements page exposes Unlocked and a refresh action, supports bumper cycling of achievement status, and retains loaded results when a refresh yields no data. Compatibility review adds trigger paging, refresh, and selection and scroll preservation during a reload.
- System definitions add hacks aliases derived from the parent's known folder names and generate a category for remaining supported emulator definitions. Existing official categories and their branding take precedence. Generated categories use parent launcher definitions and the home card uses a badged parent logo when no dedicated artwork exists. File and directory imports through a parent category recognize a hacks path. This pass does not migrate historically misfiled records. That needs verification of media paths, explicit emulator mappings, and related IDs before any reassignment.

## Heronite search

Reviewed [Heronite at 934003d](https://github.com/RafaelGoulartB/Heronite/tree/934003dedfa12130a70c5c331f559af15b2fde8e). Its current Rust implementation fetches DuckDuckGo Images HTML for a `vqd` token and then requests the undocumented `i.js` JSON endpoint. It parses Bing image-result metadata and Google result markup as fallbacks. Search normalizes whitespace, requests optional transparency and shape filters, serializes requests, and bounds each search attempt chain to 25 seconds. The three general web engines use no API key. The separate SteamGridDB section uses an optional key. The parser extracts thumbnail and original URLs and dimensions, deduplicates URLs, and falls back to the original URL when a thumbnail is missing. Its Load More can reveal more locally held results. [Search implementation](https://github.com/RafaelGoulartB/Heronite/blob/934003dedfa12130a70c5c331f559af15b2fde8e/crates/metadata/src/web_images.rs)

The GPUI art picker shows asynchronous thumbnail tiles with original dimensions when known. The image pipeline uses a URL-keyed download cache and a persistent resized-thumbnail cache. Collection confirmation saves the selected result. Confirmation downloads the original first, then the thumbnail if it fails, with a 20 MiB cap and a 25-second timeout. It checks HTTP status and the reported or detected file format, stores the file by collection game and art kind, and keeps the picker open with an error when a save fails. Its console Add/Edit picker handles directional grid navigation, A, B, the on-screen keyboard on Y, and more results on X. That picker can use the URL directly, while the collection picker stores the selected file. [Collection picker](https://github.com/RafaelGoulartB/Heronite/blob/934003dedfa12130a70c5c331f559af15b2fde8e/app/src/dialogs/web_image.rs) · [Import](https://github.com/RafaelGoulartB/Heronite/blob/934003dedfa12130a70c5c331f559af15b2fde8e/crates/metadata/src/art.rs) · [Console navigation](https://github.com/RafaelGoulartB/Heronite/blob/934003dedfa12130a70c5c331f559af15b2fde8e/app/src/dialogs/add_game/picker/console.rs) · [Image cache](https://github.com/RafaelGoulartB/Heronite/blob/934003dedfa12130a70c5c331f559af15b2fde8e/crates/images/src/lib.rs)

Heronite is GPL-3.0. The current web search uses Rust/GPUI, ureq, and JSON and HTML parsers. The interaction and download lifecycle map to Flutter and Dart without bundling the Heronite runtime. The search endpoints and markup have no published API contract and can reject requests, return challenges, or change without notice. A live request from the Steam Deck retrieved a page and a token. The follow-up returned a challenge response with no image results. The request stopped there. A decision on approving a supported provider remains open. No web search provider is enabled by this pass.

## Validation and remaining work

- Baseline and 2152 Desktop Mode FUSE startup passed. The copied library retained 1,413 identical ROM records, 1,122 identical scraped metadata records, and the same collection memberships, user configuration and system settings. Emulator and ROM-directory setting values matched apart from generated row IDs and timestamps.
- The initial 33-test artwork and Options batch and the 146-test expanded regression batch passed. Static analysis reported no findings. The full offline Flutter run passed 4,185 tests and the cached pure Dart runner passed 479.
- The 2152 package SHA-256 is `204fb1473ca209f6b4b6d0fd21922b6bea62cd24ea2b3d011fc54d75dff5c31b`. The extracted executable and native libraries match the Linux release bundle, and the packaged handheld bezels and shader previews match source.
- The physical Steam Deck controller, Gaming Mode, external display, live RetroAchievements and full compatibility matching/export walkthrough remain to be exercised.
- Verify newly recognized hacks folders on both internal and removable storage and launch a ROM with inherited visual and core settings. Check old records before implementing reassignment.
- Revisit the previously open in-game achievement overlay, production multi-disc walkthrough and live provider reliability work in the [roadmap](ROADMAP.md).

## 2026-11-28 local artwork update

Build 2153 introduced the local artwork. The former 2152 binary is archived. System folders hold the 47 original PNGs and NeoStation has 34 registered, validated choices across 22 systems. The 13 other PNGs need a different screen mapping, a shader preset, a clear opening or a game assignment. The [bezel setup notes](docs/HANDHELD_BEZELS.md) and [build history](BUILD_HISTORY.md) record the completed installation and supported launch paths.

## 2026-11-28 Game Boy Hacks and shared bezels

Build 2154 places Game Boy Hacks immediately after Game Boy in the shared home list. Each hacks category can select its parent system’s local bezels in addition to its own. Existing choices and sort settings stay scoped as before. See [build history](BUILD_HISTORY.md) and [bezel setup](docs/HANDHELD_BEZELS.md).
