# Changelog

All notable changes to Tokenisle (called FocusIsland up to 1.0.0) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.2] - 2026-12-15
### Added
- **Customizable timer completion sounds with live preview.** Added 6 pure-Swift synthesized stereo focus tones (Zen Bowl, Wind Chime, Warm Marimba, Crystal Bell, Soft Droplet, Gentle Pulse), 14 macOS system sounds, custom audio import (`.mp3`, `.m4a`, `.wav`, `.aiff`, `.aif`, `.caf`, `.aac`, `.flac`, copied into `Sounds/` inside Tokenisle's data folder, 50 MB limit), separate **Focus Complete** and **Break Complete** sound pickers, a shared **Volume** slider (5%–100%) with instant live auditioning on selection and volume change, and automatic 10-second gentle fade-out for long custom tracks (stopping immediately when acting on or dismissing the completion card).

### Fixed
- **Major CPU and Energy Impact optimization.** Lazy-mounts and auto-unmounts hidden expanded/compact island cards `0.45s` after collapse so collapsed state never renders invisible offscreen blur/gradient subtrees; removes continuous 120Hz `.linear(duration: 1.0)` progress animations while running across all island/dock/strip rings and removes `EdgeStripView`'s permanent `.repeatForever` shadow-blur loop; throttles idle ScreenCaptureKit Live Activity pixel probing to `2.5s` (`4.0s+` in eco mode, `0.5s` while yielding).

## [1.2.1] - 2026-12-15
### Fixed
- **Full-Screen Space visibility on pill-cutout displays.** When macOS hides the menu bar in a Full-Screen Space, `MenuBarAgent` raises an opaque black `1512×45` top bar to layer 25. `IslandWindowLevelPolicy.collapsedLevels(..., menuBarVisible:)` now elevates both the collapsed canvas and hit panel to layer 27 while `!menuBarVisible` (dropping back to normal levels when the menu bar slides down), `SystemMediaMonitor.menuBarVisible` is published and tracked across fixed slot overrides as well, and `DynamicIslandPanelController` re-orders on `$menuBarVisible` and `NSWorkspace.activeSpaceDidChangeNotification`.
- **Enhanced Live Activity pixel probe full-screen gating.** `SystemMediaMonitor` now gates pixel-alpha probing on `menuBarVisible` (`MenuBarAgentIslandAnalyzer.shouldRunPixelProbe`), clears any active pixel yield when entering Full-Screen, rejects full-width opaque strips (`spanWidth >= alphas.count - 4`) in `MenuBarAgentIslandAnalyzer.analyzeAlphaRow`, and restricts `MenuBarAgentPixelMonitor` strictly to `MenuBarAgent`'s layer-26 window.

## [1.2.0] - 2026-12-14
### Added
- **Compact hours display on the collapsed island.** Sessions of 60 minutes or more now show `XhYYm` (e.g. `2h20m`, dropping the trailing `m` at `>= 10h`) inside the collapsed pill and notch ears so long timers never truncate; expanded cards and the dial continue to show exact `MM:SS`.
- **120Hz liquid-spring direct sidebar drag.** Drag any collapsed sidebar or edge strip directly up/down along the screen edge with rubber-band overscroll, peel inward past `64pt` into a floating pill, and flick across to the opposite screen edge or another display; Settings › General removes the redundant Edge Side and Vertical Position controls.
- **Refined sidebar visuals & three new panel styles.** Refined the glass hairline rim, slim `2.2pt` progress rings, and badge-to-platform divider in **Side Glass Dock**, and added **Floating Liquid Pill**, **Obsidian Minimal** (OLED-black matching the top island), and **Compact Rail** (`44pt` icon-only rail) under Settings › General › Panel Style.
- **Opt-in Enhanced Live Activity Avoidance.** Off by default; when enabled in Settings › Tokenisle and granted macOS Screen Recording permission, reads only the alpha channel of `MenuBarAgent`'s top-center `360×44pt` strip (never user windows) to detect iPhone Phone Calls and other Live Activities and dynamically place the side bubble beside their right edge.

### Changed
- **Grok Bot is now built into all releases (opt-in on fresh installs).** Removed the `TOKENISLE_GROKBOT` compile-time flag so all six platforms are compiled into every build; fresh installs start with Grok Bot disabled by default until enabled in Settings › AI Usage, while preserving existing users' saved settings.

## [1.1.2] - 2026-12-13
### Added
- **Keep the display awake (coffee cup).** A coffee-cup button on the island cards (the small card's button row and the full card's header) keeps the display from sleeping on idle; click again to stop. While it is on, a small black cup sits beside the collapsed island (left of it; right of the bubble when a system island owns the centre), in classic-notch and pill styles alike; the cup goes wherever the island goes (while the island waits in the side bubble for a system notch activity, the cup sits on the bubble's right, away from it). New setting **Timer › Keep Display Awake During Focus** (专注计时时自动常亮, off by default) does the same automatically only while a Pomodoro focus block is running, letting go on pause, at the end of focus and in breaks. Uses one public IOKit `PreventUserIdleDisplaySleep` assertion at most (no permission needed), released when turned off and when the app quits; the cup is off at every launch, and a cup turned on by hand stays on when the timer ends.
- **The play button says “Resume” for a paused timer.** The big play / pause button on the island card and the dashboard, and the island's right-click menu, now read 继续 / 繼續 / Resume (再開, Reprendre, Reanudar, 재개) when a timer has been paused part-way (Pomodoro focus or break, or the stopwatch, including a timer restored paused after relaunch), and 开始 / Start only for a fresh timer (new, after Reset, Skip, a finished phase or a mode switch). Running still shows 暂停 / Pause. Decided from the timer's real state (`isRunning` and elapsed time) by one pure function, `TimerPrimaryAction`; “Start Short Break”-style labels are unchanged.

### Fixed
- **The island makes way for the system's own notch activity by moving to the side bubble.** When macOS shows something of its own in the notch (AirPods connecting, which widens the notch with the headphone icon and battery ring, and other notch HUDs), the collapsed island now slides with the usual slot spring into a small side bubble (also on classic-notch screens, where it was drawn nowhere before), then slides back to the centre (or to the fixed position chosen in Settings) once the activity is over. It no longer disappears. A running timer and the usage figures are not affected; the bubble can be clicked like the music bubble. An open card stays where it is and moves aside when it collapses. The side bubble sits exactly where the music bubble sits, close beside the right of the system island (副岛的位置和音乐副岛相同，紧挨系统主岛右边); on classic-notch screens it keeps the music bubble's 7.5pt gap from the right edge of the collapsed notch shape. The system Music and camera islands still move the island to the side as before. On classic-notch screens the side bubble (and its click area) is drawn at the same window level as the classic-notch island itself, above the system's full-screen `MenuBarAgent` window (layer 26) that draws the notch activity; on pill-cutout screens it stays under that window, like the Music bubble. The level per screen type and slot now comes from one pure function (`IslandWindowLevelPolicy`) shared by the drawn island and its click area.
- Faster, earlier detection: a newly connected Bluetooth audio output is now noticed from two CoreAudio signals, the device list and the default output switching to it, whichever comes first (merged, so one connection counts once), and the island moves in the same run loop turn instead of waiting for the next one-second check. It stays aside for 9 seconds (the macOS AirPods animation runs about 8–10 seconds; was 6), extended, never shortened, by another new device. A notch window seen in the public window list (owner, layer and bounds only, no window titles, no Screen Recording permission) still counts as well. No Bluetooth permission is used (IOBluetooth would need one).
- `TOKENISLE_NOTCH_DIAG=1` writes `notch-diag.log` in the data folder: windows at the top centre (owner, pid, layer, alpha, bounds; never titles), the reason for stepping aside, one line per trigger (which signal, its time), and the moment the island starts moving to the side bubble and back, with the milliseconds since the trigger; timestamps carry milliseconds. It also notes the names (only) of distributed notifications that mention Focus, Do Not Disturb, Bluetooth, audio or Control Center, at most 400 per launch, to find out which public signal Focus mode sends. Off by default; 512 KB cap, append only. It also logs, around each move to and from the side bubble, the island window's frame, level, visibility and alpha and the screen frame (before, right after, and 0.5 s later once the spring has settled), where SwiftUI actually laid out the island (in the window and on screen), and Tokenisle's own windows as the window list reports them (owner, pid, layer, alpha, bounds; no titles). `TOKENISLE_YIELD_ABOVE_SYSTEM=1` is a test switch that puts the side bubble above the system layer on pill-cutout screens too.
- **YouTube Music and the music side bubble (investigated; detection is not app-specific).** Checked against v1.1.1: the island moves to the music bubble from the system's Now Playing answer (MediaRemote, queried through the Apple-signed `osascript` helper), whichever app holds it; there is no Apple Music / Spotify list. Measured on a pill-cutout Mac: Spotify and a MediaPlayer-framework Now Playing client (the way Chromium browsers and Electron wrappers publish, so music.youtube.com in Chrome / Arc / Edge, desktop wrappers and PWAs) both report “playing”. On classic-notch and no-cutout screens the island never moves for music, for any player (macOS shows no music island there). The decision is now one pure function (`SystemMediaMonitor.mediaAudioActive`, behaviour unchanged) with tests, and `TOKENISLE_NOTCH_DIAG=1` logs each Now Playing state Tokenisle hears (`nowPlaying -> playing`, …). No new permission.
- **Gemini reset times are shown again.** Gemini's usage reply keeps each window's reset time under `gxu.windowRefreshesAt` (the field the usage page itself reads), so the 5-hour and weekly countdowns were always empty; the parser now reads that first, falls back to the old top-level `windowRefreshesAt`, and no longer lets paid overage credits take the 5-hour slot.
- **Gemini usage is read from the page's server-preloaded data (why the request listener never caught it).** The usage page now streams its `UsagePageQuery` result into the HTML (`<script type="application/json" data-bg3-relay-preload>` and `window.__BG3_RELAY_PRELOAD__`) and calls `/_/BardChatUi/graphql/…/executeQuery` only when that preload fails, so the fetch / XHR listener saw nothing and every read fell back to the page text (percentages, no reset times); the injected script now also reads those preload payloads once the page is parsed (only ones that mention the usage query; no new permission), and `usage_diagnostics.log` gets one `probe …` line per Gemini read (candidate requests and their URL paths without queries, keyword hits, preload counts, the route taken: web(preload), web(network) or page, and which windows carry a reset time).

## [1.1.1] - 2026-12-11
### Added
- **Update check** (no extra framework): at launch and then at most once every 24 hours the app asks GitHub for the latest release. When it is newer than the running version, the menu bar's right-click menu shows **Update available: vX.Y.Z** (「有新版本 vX.Y.Z」), which opens the release page. There is also a manual **Check for Updates…** (「检查更新…」) item that says when you are up to date, and a switch in Settings › General, **Automatically check for updates** (on by default). The request carries only a User-Agent with the app version; network or rate-limit errors are silent. `TOKENISLE_UPDATE_CHECK=0` turns the automatic check off; `TOKENISLE_UPDATE_FAKE_VERSION=1.0.0` pretends to run that version (to see the update state).
- `scripts/package_release.sh` builds both `Tokenisle-<version>-macOS.zip` and a stable-named `Tokenisle-macOS.zip` plus checksums.

### Changed
- Website: the Download button on a Mac now points at `releases/latest/download/Tokenisle-macOS.zip`, so it always gets the newest release without editing the page.

## [1.1.0] - 2026-12-11
### Changed
- **Renamed from FocusIsland to Tokenisle** (English name only; the Chinese name 专注岛 / 專注島 is unchanged). Bundle id is now `io.github.nervousxixi.Tokenisle`, the app is `Tokenisle.app`, the release zip is `Tokenisle-1.1.0-macOS.zip`, and the Swift package, targets and modules are `Tokenisle*`. The English feature name "Focus Island" is now simply "Tokenisle" in Settings, the menu bar, onboarding, feature previews, the website, the READMEs and the issue templates. The GitHub repository moved to `Nervousxixi/Tokenisle`; the old URL redirects.
- The optional Grok Bot build flag is now `TOKENISLE_GROKBOT` and the data directory override is `TOKENISLE_DATA_DIR`. The old names `FOCUSISLAND_*` and `LUMEN_GROKBOT` are still read as fallbacks (the new name wins).
- In notch mode the timer and the progress ring are centred in the notch ears (timer ear width 40 → 44, collapsed island 298 wide on a 190 notch).
- Website: on a Mac the Download button now downloads the zip directly (other visitors go to the release page and see a "macOS only" note); a highlighted first-launch hint (System Settings › Privacy & Security › Open Anyway); the notch demo matches the app; the hint no longer breaks inside a path step, is no wider than the buttons, and the footer line no longer leaves an orphan word.

### Added
- **Automatic migration on first launch** (copy only, never deletes the old data): the data folder `~/Library/Application Support/FocusIsland/` is copied to `Tokenisle/`, settings are copied from the old preferences domain, and the Grok Bot keychain item is copied to the new service name. Because the bundle id changed, macOS may ask for permissions (for example Accessibility, notifications, keychain access) again.

### History of the previous unreleased changes
- The app's own island was renamed to "Focus Island" in English (was "Dynamic Island") and **专注岛 / 專注島** in Chinese (was 灵动岛 / 動態島); the English name was then replaced by Tokenisle in this release.
- Grok Bot flag `FOCUSISLAND_GROKBOT` and data override `FOCUSISLAND_DATA_DIR` (superseded by the `TOKENISLE_*` names above).

### Removed
- The one-time copy of settings from the pre-rename `LumenNotch` data folder, and the matching Grok Bot keychain migration.

## [1.0.0] - 2026-12-09
### Added
- **Open-source release as `FocusIsland`** (`io.github.nervousxixi.FocusIsland`) under the **MIT License** (`LICENSE`).
- **Traditional Chinese (`繁體中文`)** full UI localization (`AppLanguage.zhHant` + `System` auto-detection) and `README.zh-TW.md`.
- **Power & Eco Mode** (`PowerMonitor` via `IOKit.ps` + Low Power Mode): choose `Auto (AC / Battery)`, `Performance`, or `Eco`; adjusts background media polling (`1.0s` AC / `2.5s` battery or low-power) with 1 Hz smooth timer ring interpolation.
- **Direct Full-Expand Option**: toggle in Settings › Dynamic Island to open the full dashboard on the first click / hover / shortcut instead of the two-step compact card.
- **Per-Platform Alert Thresholds & Multi-Platform Menu Bar Badge**: defaults unified to `75% / 90%`, customizable per platform in Settings › AI Usage, driving the menu bar alert dot across all connected platforms.
- **Gemini Disconnect Button**: clears Google/Gemini WebKit cookies cleanly from Settings › AI Usage.
- **Standard `swift test` Support**: `FocusIslandXCTests` wraps `FocusIslandTestSuite` alongside `swift run FocusIslandTestRunner`.

### Changed
- **Opt-in AI Usage**: fresh installs default AI Usage Monitor to off (zero network requests or Keychain reads until enabled in the Welcome Guide or Settings), while preserving data/Keychain migration from earlier `LumenNotch` local installs.
- **Timer & Island Reliability**: auto-pause on system sleep, preserve paused progress on quit, apply duration edits starting on the next Pomodoro phase, silence notification banners when app sound is off, use a compact `24pt` mini-pill on displays without a camera cutout, enforce anti-lockout rules when only one entry point remains, run `osascript` Now Playing helper strictly on demand, and unregister disabled shortcuts.
- **Privacy & Security Cleanup**: removed `TouchProbe` and gated developer preview launch arguments behind `#if DEBUG`; generalized hardware/OS/timezone strings.

## [1.2.17] - 2026-12-09
### Changed
- Replaced `LazyVGrid` in `AIUsageGridView` with a custom `UsageCardGridLayout` backed by `UsageGridGeometry`, so the trailing card of an odd number of cards spans full width cleanly while keeping stable view identity and spring animations across reorders.
- Upgraded `PlatformReorderModifier` to use local `@State` drag tracking and proportional `grabFraction` / `dragOffset` anchoring so cards follow the cursor smoothly at 120 Hz without sibling redraws or sideways jumps when resizing between half-width and full-width slots.

## [1.2.16] - 2026-12-09
### Fixed
- Made `ThemeConfig` decoding resilient per-field so a single corrupted or unrecognized field falls back to its default without wiping other user-customized theme fields, while preserving v1-to-v2 migration and `.corrupt-*` backup on invalid JSON.
- Tightened `AntigravityUsageProvider.parseCLIJSON` legacy `windows` parsing to drop windows without recognizable percentage fields and throw when no usable window remains instead of returning a misleading `0%`.

## [1.2.15] - 2026-12-09

### Changed
- The Grok Bot usage platform is now behind an optional build flag, `LUMEN_GROKBOT`, and is **off by default**. A default build monitors three platforms (Claude, Antigravity, Gemini) and contains no Grok Bot code: no card, settings row, sign-in, keychain access, or requests to cursor.com / api2.cursor.sh. Texts that said "4 platforms" now show the number of platforms in the build.
- Build with `LUMEN_GROKBOT=1 bash scripts/build_app.sh` (or `bash scripts/build_app.sh --grokbot`) to include Grok Bot as a fourth platform; with the flag on it behaves exactly as in 1.2.14. `build_app.sh` prints whether the flag is on or off and fails if the built binary does not match it.
- A build without the flag reads saved settings whose platform order contains Grok Bot without error (that entry is skipped); when it saves its settings, Grok Bot is dropped from the saved order.

### Docs
- `README.md`, `README.zh-CN.md`, `docs/BUILDING.md`, `docs/ARCHITECTURE.md` and `SECURITY.md` describe the optional build flag and mark Grok Bot as present only when it is on.

### Tests
- Grok Bot checks run only with `LUMEN_GROKBOT=1`; new checks cover the platform list in each configuration and loading a saved platform order that contains Grok Bot.

## [1.2.14] - 2026-12-09

### Changed
- Performance: the screen-edge panel no longer redraws its outer container on every timer update, and changing an unrelated setting (language, shortcuts, refresh interval…) no longer re-applies the panel's frame. Light-mode text color lookups no longer allocate memory. No user-visible behavior changes.

### Fixed
- A hand-edited `theme_config.json` with a color component (red, green, blue or alpha) outside 0–1 is now clamped when loaded, the same as colors set in the app. Valid colors load unchanged.

### Docs
- `docs/ARCHITECTURE.md` lists every test file and no longer miscounts the providers that depend on undocumented endpoints; `SECURITY.md` and the bug report template point to the version shown at the bottom of the Settings sidebar and use the app's exact option names.

### Tests
- Added checks for color clamping on load and for the light-mode color cache; test descriptions now name the behavior they check.

## [1.2.13] - 2026-12-09

### Fixed
- A hand-edited `theme_config.json` with a glass opacity or glow intensity outside the allowed range is now clamped when loaded (0.25–0.98 and 0–1), the same as values set in the app.

### Docs
- Added `docs/ARCHITECTURE.md` for contributors (modules, main types, data flow, island window levels, full-screen yielding, persistence, monotonic clock, Now Playing helper, languages, test conventions), linked from both READMEs and `CONTRIBUTING.md`.

### Tests
- Added a coverage group for previously untested core code: saved-file decoding and theme migration, edge-panel geometry on several screen sizes and external displays, malformed input to every AI usage parser, bilingual time text, and every combination of the module / entry-point switches.

## [1.2.12] - 2026-12-09

### Changed
- Performance and energy: while the timer runs, the full dashboard (top bar, AI usage cards, glass background) no longer re-renders on every timer update; only the mode switch, the dial and the controls under it do. Settings, appearance, timer and Dynamic Island updates are only published when a value actually changes, today's study summary is computed in one pass, and light-mode AI usage text colors are cached. No user-visible behavior changes.

## [1.2.11] - 2026-12-09

### Added
- Added this changelog, a security policy (`SECURITY.md`), and GitHub issue and pull request templates.

### Changed
- Internal code organization: moved the screen-edge panel's saved state, Study History duration and date formatting, AI usage alert thresholds, and refresh interval options into the `LumenNotchCore` module with new unit tests. No user-visible behavior changes.

## [1.2.10] - 2026-12-09

### Changed
- Renamed the English island position option "Automatic (Adaptive)" to "Auto (Center in Full Screen)" so it is easier to tell apart from the side-bubble option.
- Added hover descriptions to the banked-resets and reset-countdown tags on 2×2 AI usage cards.
- Unified the screen-edge strip size wording to `3pt` in the Simplified Chinese UI and documentation.

### Fixed
- Showed "AI Usage Monitor is off" for each platform in Settings when the AI usage module is turned off, instead of a lingering "Checking…" status.
- Fixed global shortcut recording leaving keyboard monitors active: only one shortcut button records at a time, and recording now ends when global shortcuts are turned off or the Settings window closes or loses focus.
- Dismissed an open phase completion card when the Dynamic Island or the completion card setting is turned off.
- Synced window title bars (Settings, Study History, Welcome Guide) and the menu bar popover with a fixed Light or Dark appearance that differs from the system appearance.

## [1.2.9] - 2026-12-09

### Changed
- Standardized English UI copy across menus, settings, onboarding, notifications, cards, and tooltips for consistent terminology, capitalization, punctuation, and pluralization.

### Fixed
- Prevented English label truncation and overflow in 2×2 AI usage cards, the collapsed usage-only pill, position mode menus, and the Gemini sign-in window header.
- Replaced a remaining untranslated Chinese phrase in English mode.

## [1.2.8] - 2026-12-09

### Changed
- Improved light-mode text and action button contrast in the AI usage list view to meet WCAG AA contrast while preserving hues.
- Aligned Simplified Chinese terminology for glass opacity across Settings, the quick palette popover, and documentation.
- Synced the Gemini sign-in window appearance with the app's selected theme.

### Fixed
- Removed the duplicate inner border when expanding the full dashboard in classic notch mode.
- Disabled usage refresh action buttons and showed a loading indicator while a platform is refreshing.
- Clamped loaded timer settings on startup and avoided redundant global shortcut re-registration when shortcut settings are unchanged.

## [1.2.7] - 2026-12-09

### Changed
- Internal code organization and cleanup across window controllers, settings views, shared constants, and test files with no user-visible behavior changes.

## [1.2.6] - 2026-12-09

### Added
- Added the last-updated timestamp and manual refresh button to the menu bar popover and screen-edge panel when running in AI-usage-only mode.
- Added a Cancel button in Settings while waiting for Antigravity CLI sign-in.

### Fixed
- Fixed switching directly from timer-only to AI-usage-only mode in onboarding and Settings so both modules are no longer enabled together.
- Treated Gemini and Antigravity timeouts and offline errors as retryable errors instead of launching a sign-in flow.
- Kept the docked screen-edge panel open while a popover, menu, or sheet is active.
- Dismissed the phase completion card if the study timer module is turned off.
- Prevented stale in-flight usage responses from overwriting a disconnected state and cleared stale timestamps when the usage module stops.
- Hid disabled global shortcut hints on the Welcome Guide.

## [1.2.5] - 2026-12-09

### Changed
- Reduced CPU and window-server overhead by avoiding redundant panel re-ordering while a timer is running, skipping per-second media and full-screen polling when a fixed island position is selected, and adding timer tolerance.

### Fixed
- Disabled island position and coexistence controls when automatic hardware detection resolves to a classic notch.
- Deferred and coalesced screen-edge panel height updates to prevent re-entrant layout passes.
- Recorded elapsed timer progress before resetting or skipping an active session.

## [1.2.4] - 2026-12-09

### Added
- Added English and Simplified Chinese READMEs, a build guide (`docs/BUILDING.md`), and contribution guidelines (`CONTRIBUTING.md`).

### Fixed
- Fixed reopening the Welcome Guide while a previous guide window was closing.
- Fixed a cancelled Gemini load timeout interfering with a subsequent refresh.
- Prevented overlapping Grok Bot authorization flows from clearing an active sign-in state.

## [1.2.3] - 2026-12-09

### Added
- Added bilingual accessibility labels and tooltips for icon buttons and tag color swatches, plus Return-key submission for text fields.

### Changed
- Dynamically sized the expanded screen-edge panel to fit the enabled modules.
- Improved Settings visual states when modules are turned off, added clearer AI connection status feedback, and set a minimum size for the Gemini sign-in window.

### Fixed
- Added top clearance in classic notch mode so headers, compact cards, and completion cards render cleanly below the hardware notch without clipping.
- Fixed menu bar alert icon contrast across both dark and light macOS menu bars.
- Fixed light-mode row background contrast while dragging to reorder AI usage platforms.
- Completed English localization for shortcut recording prompts and drag-reorder tooltips.
- Added Chinese Google sign-in page detection in the Gemini login window and fixed Welcome Guide appearance syncing and close behavior.

## [1.2.2] - 2026-12-08

### Added
- Remembered which display the screen-edge panel was docked to across launches, with automatic fallback if that display is disconnected.
- Added inline status feedback in Settings when global shortcut registration fails or conflicts, and when Launch at Login fails.

### Changed
- Deferred macOS notification permission requests until a notification actually needs to be shown.
- Stopped all AI usage timers, Keychain reads, and hidden WebView activity immediately when the AI usage module is turned off.
- Changed Retry on AI usage error states to refetch only; sign-in flows now open only when authentication is actually required.
- Structured usage status messages and reset countdowns so Chinese and English strings render cleanly without mixed-language fragments.

### Fixed
- Added bounded child-process execution with timeouts to prevent pipe deadlocks and distinguish missing `agy` CLI from signed-out state.
- Removed duplicate completion sound playback.
- Preserved elapsed stopwatch time when switching timer modes.
- Fixed multi-display full-screen title bar detection and enabled the Focus Duration submenu properly.
- Cleared outside-click monitors cleanly before displaying phase completion cards.

## [1.2.1] - 2026-12-08

### Added
- Atomic file writes with automatic backup of unreadable data files (`*.corrupt-<timestamp>`) and field-level fallback decoding so corrupted records never wipe study history.
- Single source of truth for app versioning via the `VERSION` file.

### Changed
- Switched active timer tracking to a monotonic clock so system clock changes never freeze or jump a running timer.
- Added exponential backoff and clean termination on quit for the Now Playing helper process.
- Persisted Dynamic Island position mode changes selected from the menu bar menu.

### Fixed
- Cleaned up active event monitors when turning off the island while a card is open.
- Re-synced island and edge panel frames after display configuration changes and returned floating panels from disconnected displays to a visible screen.
- Reduced unnecessary menu bar icon redraws during active timers.

## [1.2.0] - 2026-12-08

### Added
- 5-category sidebar Settings window (General, Dynamic Island, Timer, AI Usage, Appearance) with interactive feature preview popovers.
- Instant in-app language switching (System / Simplified Chinese / English) without restarting.
- Study History window (Today / 7 Days / All) with per-tag time breakdown, single-session delete, and clear-all.
- Classic notch hardware support (flush-top notch silhouette with perimeter progress glow) alongside the OLED floating pill, with automatic hardware detection and manual override in Settings.
- 3-page Welcome Guide for choosing modules, entry points, and controls on first launch.
- Compact click-to-expand island card, right-click and press-and-hold (0.5s) context menu, customizable global shortcuts (`⌃⌥P` start/pause, `⌃⌥L` toggle island), drag-to-reorder AI platforms, and native app icons read from locally installed apps.
- Single-row list layout when running in AI-usage-only mode and configurable desktop entry points (Dynamic Island, Menu Bar, Screen-Edge Panel).
- Touchscreen tap support for opening the collapsed island and dismissing expanded cards by tapping or clicking outside.

### Changed
- Refined pause-dwell timing when media playback pauses (longer hold while a track remains loaded, faster recenter once the player is idle).
- Tightened full-screen Space detection so switching desktops does not prematurely reclaim the centered island.
- Unified quota window labels to `5h` and `7d` across supported platforms.

### Fixed
- Fixed hover-to-expand flicker using a unified keep-alive hit zone, open delay, and collapse cooldown.
- Fixed expanded cards failing to dismiss when clicking or tapping outside the card.

## [LumenNotch 1.1.1 (pre-release numbering)] - 2026-12-08

### Changed
- Routed Keychain access through `/usr/bin/security` so ad-hoc signed rebuilds stop prompting repeatedly for the login keychain password.
- Refined collapsed island dimensions and 1pt border styling to match system islands.
- Switched Now Playing detection to a lightweight `/usr/bin/osascript` helper with CoreAudio fallback.

### Fixed
- Fixed the island remaining in the side bubble after media playback stopped.
- Allowed clicking directly over the camera cutout area to open the centered island.

## [1.1.0] - 2026-12-08

### Added
- Phase completion card dropping directly from the island (Start Next / Later / Open Dashboard) with 20-second auto-dismiss (paused on hover), settings toggle, and preview button.
- Option-click on the collapsed island to toggle start/pause; Esc and two-finger swipe up to collapse cards.

### Changed
- Calibrated side bubble and left pill sizing and spacing to align with system islands.
- Lowered the collapsed island window level below system expanded cards so system cards are never obscured or intercepted.

## [1.0.7] - 2026-12-08

### Added
- Three-state adaptive island positioning: centered primary pill when idle or in full screen, right circular bubble when media or camera/microphone is active, and compact left pill when both are active, plus manual position override options.

## [1.0.6] - 2026-12-08

### Changed
- Replaced per-frame blur animation with smoother GPU spring transitions.
- Shifted expanded cards downward when split beside a system media island to avoid overlap.
- Improved Antigravity CLI usage parsing to separate primary and secondary model quota groups.

## [1.0.5] - 2026-12-08

### Fixed
- Fixed pressing Return inside the Gemini sign-in window accidentally closing the sheet.
- Enabled single-click expansion from any point on the collapsed pill even when another app is frontmost.
- Adjusted collapsed pill height for an unbroken perimeter progress glow.

## [1.0.4] - 2026-12-08

### Added
- Automatic side-shift coexistence when system media is playing, with manual toggle in Settings and the menu bar menu.

### Changed
- Moved the island to a fixed transparent canvas with pass-through hit testing to eliminate window-resize flicker and let outside clicks pass through cleanly.

## [1.0.3] - 2026-12-08

### Changed
- Replaced frame-by-frame window animation with persistent SwiftUI spring morphing.
- Enforced dark appearance and high-contrast controls on the pure-black island card when macOS is in Light Mode.

## [1.0.2] - 2026-12-08

### Added
- Always-visible collapsed island pill with full-perimeter progress ring and optional hide-when-idle setting.
- Minimal menu bar icon with right-click Quit option.

### Fixed
- Fixed rounded corners and height clipping on the screen-edge floating panel.
- Prevented AI usage providers from blocking each other concurrently.
- Improved Gemini WebView sign-in and Antigravity CLI login flow.

## [1.0.0] - 2026-12-08

### Added
- Initial native macOS release (SwiftUI + AppKit, zero third-party dependencies).
- Study timer supporting Pomodoro and Stopwatch modes, circular progress ring, customizable durations, and study tags.
- Floating Dynamic Island overlay, menu bar popover, and magnetic screen-edge floating panel.
- Light, dark, and system liquid-glass themes with customizable accent, glow, tint, and opacity.
- AI usage monitoring for Claude, Antigravity, Gemini, and Grok Bot.

<!-- Optional: after choosing a repository URL and final public release tag, add comparison links below:
[Unreleased]: <repo-url>/compare/v1.2.15...HEAD
[1.2.15]: <repo-url>/releases/tag/v1.2.15
[1.2.14]: <repo-url>/releases/tag/v1.2.14
[1.2.13]: <repo-url>/releases/tag/v1.2.13
-->
