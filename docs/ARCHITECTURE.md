# Tokenisle Architecture

[README](../README.md) · [简体中文 README](../README.zh-CN.md) · [Building](BUILDING.md) · [Contributing](../CONTRIBUTING.md)

This document is for people who want to read or change the code. It describes how the app is put
together as of the current source tree; file paths and type names below are the real ones. If you
find something here that no longer matches the code, the code wins — please fix the doc in the same PR.

## 1. Modules

`Package.swift` defines five targets: the two shown below, plus the test plumbing — the checks live
in the `TokenisleTestSuite` library (`Tests/FocusIslandTestSuite/`), run by the
`TokenisleTestRunner` executable (`Tests/FocusIslandTestRunner/`) and by the `TokenisleXCTests`
test target (`Tests/FocusIslandXCTests/`, for `swift test`). There are no third-party dependencies.

```
┌───────────────────────────────┐      ┌──────────────────────────────────┐
│ Tokenisle  (executable)      │      │ TokenisleTestRunner (executable)│
│ Sources/FocusIsland/           │      │ Tests/FocusIslandTestSuite/       │
│ AppKit + SwiftUI: windows,    │      │ plain executable, no XCTest      │
│ views, hotkeys, app lifecycle │      │                                  │
└───────────────┬───────────────┘      └─────────────────┬────────────────┘
                │ import TokenisleCore                   │ import TokenisleCore
                ▼                                         ▼
        ┌────────────────────────────────────────────────────────┐
        │ TokenisleCore  (library)   Sources/FocusIslandCore/    │
        │ Models/    settings, timer/session types, usage types, │
        │            language, version, hotkey bindings          │
        │ Geometry/  island + edge-panel layout math (pure)      │
        │ Services/  TimerStore, ThemeManager, SystemMediaMonitor│
        │            JSONFileStore, PersistencePaths,            │
        │            ProcessRunner, Usage/ (providers)           │
        └────────────────────────────────────────────────────────┘
```

- **TokenisleCore** holds everything that can be tested without a window: models, geometry,
  the timer engine, persistence, the full-screen / media slot logic and the AI usage providers.
  Some of it still imports AppKit/WebKit (e.g. `ThemeManager` reads the system appearance,
  `GeminiUsageProvider` owns a hidden `WKWebView`), but the decisions are exposed as `static`
  pure functions so the test runner can call them.
- **Tokenisle** (the app) is the composition root plus everything that draws: window
  controllers in `Windows/`, SwiftUI views in `Views/`, and app plumbing in `App/`.
- **TokenisleTestRunner** (through `TokenisleTestSuite`) only links `TokenisleCore`. Anything
  you want to test must live there.

## 2. Main types

### App target (`Sources/FocusIsland/`)

| Type | File | Responsibility |
|---|---|---|
| `TokenisleApp`, `AppDelegate` | `App/TokenisleApp.swift` | `@main`. Sets `.accessory` activation policy (no Dock icon), starts / shuts down `AppCoordinator`. |
| `AppCoordinator` | `App/AppCoordinator.swift` | Composition root. Creates the four shared stores and the three entry-point controllers, keeps usage polling, global hotkeys, language and window appearance in sync with settings, owns the auxiliary windows (Settings, Study History, onboarding, Gemini sign-in), handles developer launch arguments. |
| `GlobalHotkeyManager` | `App/GlobalHotkeyManager.swift` | System-wide shortcuts via Carbon hot keys (no Accessibility permission). |
| `MenuBarController` | `Windows/MenuBarController.swift` | Status item; left click opens `MainDashboardView` in an `NSPopover`, right click a menu; alert dot when usage crosses a threshold. |
| `DynamicIslandPanelController` | `Windows/DynamicIslandPanelController*.swift` | The top-of-screen island and its cards. Split by concern: base file (windows, state binding, geometry sync), `+Input` (pointer / touch / hover, dismissal monitors), `+Transitions` (compact card, dashboard, collapse, completion card), `+ContextMenu`. |
| `FloatingHUDController`, `FloatingHUDViewModel` | `Windows/FloatingHUDController.swift` | The screen-edge panel: free-floating or docked to the left/right edge as a thin strip that slides out on hover. |
| `NonActivatingPanel`, `PassThroughIslandView`, `CollapsedHitView`, `DismissBackdropView`, `FirstMouseHostingView` | `Windows/IslandWindowViews.swift` | AppKit building blocks for the island windows (see §4). |
| `DynamicIslandContentView` | `Views/DynamicIslandContentView.swift` | SwiftUI content of the island canvas: collapsed pill / side bubble, compact card, completion card, full dashboard. |
| `MainDashboardView` | `Views/MainDashboardView.swift` | The shared dashboard (timer dial `ProgressRingTimerView`, usage `AIUsageListView` / `AIUsageGridView`, `LiquidGlassBackground`). Used by all three entry points. |
| `SettingsView` (+ `+General`, `+Timer`, `+Island`, `+Appearance`, `+Usage`) | `Views/` | Settings window, one extension per tab. |
| `StudyHistoryView`, `OnboardingView`, `GeminiSignInSheet`, `FeaturePreviewPopover`, … | `Views/` | Auxiliary windows and popovers. |

### Core target (`Sources/FocusIslandCore/`)

| Type | File | Responsibility |
|---|---|---|
| `TimerStore` | `Services/TimerStore.swift` | Pomodoro / stopwatch engine, tags, study history, phase-completion alerts. Persists `timer_state.json`. |
| `ThemeManager` | `Services/ThemeManager.swift` | Appearance (`ThemeConfig` → `theme_config.json`) and every user switch (`SurfaceSettings` → `surface_settings.json`). Normalises settings so at least one module and one entry point stay on. |
| `UsageCoordinator` | `Services/Usage/UsageCoordinator.swift` | Owns the six usage providers, the periodic refresh timer and the published `snapshots: [AIPlatform: AIUsageSnapshot]`. |
| `ClaudeUsageProvider`, `AntigravityUsageProvider`, `GeminiUsageProvider`, `ChatGPTUsageProvider`, `MuseUsageProvider`, `GrokBotUsageProvider` | `Services/Usage/` | One per `AIPlatform`; each has `fetchUsage() async -> AIUsageSnapshot` plus `static` parsers that the tests call directly. |
| `KeychainHelper` | `Services/Usage/KeychainHelper.swift` | Keychain access through `/usr/bin/security` (see `docs/BUILDING.md` for why). |
| `ProcessRunner` | `Services/ProcessRunner.swift` | Runs short-lived commands with timeouts and without pipe-buffer deadlocks. |
| `SystemMediaMonitor` | `Services/SystemMediaMonitor.swift` | Full-screen detection, audio / camera / Now Playing signals → `resolvedSlotMode` (where the island sits). Also contains `NowPlayingHelper`, `NowPlayingOutputParser`, `NowPlayingRestartPolicy`. |
| `JSONFileStore`, `LossyArray`, `KeyedDecodingContainer.lenient` | `Services/JSONFileStore.swift` | Safe load / atomic save of the JSON files. |
| `PersistencePaths` | `Services/PersistencePaths.swift` | Where the data files live. |
| `DynamicIslandGeometry` | `Geometry/DynamicIslandGeometry.swift` | Pure layout math for the island: sizes, offsets, hit rects, window-level offsets, `preferredScreen()`. Also the enums `IslandVisualState`, `IslandSlotMode`, `IslandSlotOverride`, `IslandPresentationStyle`, `HardwareStyleOverride`, `CutoutStyle`. |
| `EdgeSnapGeometry`, `DockEdge` | `Geometry/EdgeSnapGeometry.swift` | Snap / dock / strip math for the edge panel. |
| `PersistedHUDState` | `Models/HUDState.swift` | Saved edge-panel state (`hud_state.json`). |
| `SurfaceSettings`, `AIPlatform`, `AIUsageSnapshot`, … | `Models/AIUsageModels.swift` | Settings and usage data types. |
| `AppLanguage`, `L10n` | `Models/AppLanguage.swift` | Language choice and the bilingual string helper (§9). |
| `AppVersion` | `Models/AppVersion.swift` | Bundle version with a `fallback` that must equal the `VERSION` file. |
| `HotkeyBinding`, `HotkeyConfigSignature`, `HotkeyRegistrationStatus`, … | `Models/HotkeyBinding.swift` | Shortcut model and registration plan. |

## 3. Data flow

`AppCoordinator` creates exactly one instance of each store and hands the same instances to every
controller. The stores are `@MainActor` `ObservableObject`s; views and controllers observe them
with SwiftUI / Combine. Nothing talks to another entry point directly — they only share stores.

```
                        AppCoordinator.start()
                                 │ creates
   ┌──────────────┬──────────────┼──────────────────┬─────────────────────┐
   ▼              ▼              ▼                  ▼                     │
TimerStore   ThemeManager   UsageCoordinator   SystemMediaMonitor         │
 (timer,     (theme +        │ owns             (slot mode for           │
  history)    SurfaceSettings)├ ClaudeUsageProvider     the island)       │
   │              │          ├ AntigravityUsageProvider     │             │
   │              │          ├ GeminiUsageProvider          │             │
   │              │          └ GrokBotUsageProvider (flag)  │             │
   │              │              │                          │             │
   └──────┬───────┴──────┬───────┴──────────┬───────────────┘             │
          ▼              ▼                  ▼                             │
   MenuBarController  DynamicIslandPanelController  FloatingHUDController ◄┘
   (status item +     (island canvas, hit panel,    (edge panel)
    NSPopover)         dismiss backdrops)
          │              │                  │
          └──────────────┴────────┬─────────┘
                                  ▼
                         MainDashboardView (shared SwiftUI dashboard)
```

Which store reaches which entry point (constructor arguments in `AppCoordinator.start()`):

| | TimerStore | ThemeManager | UsageCoordinator | SystemMediaMonitor |
|---|:-:|:-:|:-:|:-:|
| `MenuBarController` | ✓ | ✓ | ✓ | ✓ |
| `DynamicIslandPanelController` | ✓ | ✓ | ✓ | ✓ |
| `FloatingHUDController` | ✓ | ✓ | ✓ | – |

Settings changes flow one way: a view writes `themeManager.surfaces` / `themeManager.theme` →
`ThemeManager` normalises and saves → `AppCoordinator` (via `$surfaces` / `$theme` sinks) updates
usage polling (`syncUsagePolling`), hotkeys (`syncGlobalHotkeys`), `mediaMonitor.slotOverride`,
language (`applyLanguage`) and window appearance; each controller observes `$surfaces` itself for
visibility and geometry. Note that `@Published` sinks fire *before* the property changes, so the
sinks use the delivered value, not the property.

Usage refresh: `UsageCoordinator.startPeriodicRefresh(intervalSeconds:)` runs a `Timer` (minimum
60 s, with tolerance from `refreshTolerance`) that calls each provider; results land in
`snapshots`. Polling only runs while the AI usage module is on; `stopPeriodicRefresh()` bumps a
`generation` counter so late results are dropped, and tears down the hidden Gemini web view. Each
platform has at most one fetch in flight (`inFlight`). The Connect / Retry button calls
`AppCoordinator.connectPlatform`, which refreshes on an error and only opens a sign-in flow when
sign-in is missing (`UsageCoordinator.action(for:)`).

Where each provider reads from (details in each provider's doc comment):

| Provider | Source |
|---|---|
| `ClaudeUsageProvider` | OAuth token read (never written) from the login keychain via `KeychainHelper`, sent only to the usage endpoint. |
| `AntigravityUsageProvider` | Path A: the local `agy usage --json` CLI. Path B: a running Antigravity language server found with `ps` / `lsof`, queried on `https://127.0.0.1` (TLS checks skipped for localhost only). All child processes go through `ProcessRunner`. |
| `GeminiUsageProvider` | A hidden `WKWebView` that loads the usage page with the default WebKit data store (sign-in from `GeminiSignInSheet` is reused) and listens to the page's own responses; falls back to page text. |
| `GrokBotUsageProvider` *(optional build flag only)* | Browser PKCE sign-in; tokens kept in the login keychain via `KeychainHelper`; usage read over HTTPS. |

All providers depend on undocumented endpoints or page structure and may change; keep parsing in `static` functions with tests. On fresh installs, Grok Bot is disabled by default (`SurfaceSettings.defaultDisabledPlatforms`) and can be enabled in **Settings › AI Usage**.

## 4. The island window stack

The island is not one window. `DynamicIslandPanelController` owns three kinds of borderless,
non-activating `NonActivatingPanel`s, all with
`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]` so they appear on
every Space and over full-screen apps.

```
 screen top ─────────────────────────────────────────────────────────────────
             ┌──────────────── panel (canvas, fixed 440×620) ───────────────┐
             │            ┌─────────────┐                                   │
             │            │ ▓ pill ▓▓▓▓ │◄── collapsedHitPanel (exact size   │
             │            └─────────────┘    of the pill / side bubble)     │
             │      ┌───────────────────────────┐                           │
             │      │  open card (SwiftUI)      │                           │
             │      └───────────────────────────┘                           │
             └──────────────────────────────────────────────────────────────┘
 ░░░░░░░░░░░░░░░░░ dismissBackdropPanels (one per screen, full screen, ░░░░░░
 ░░░░░░░░░░░░░░░░░ nearly transparent, ordered just below the canvas) ░░░░░░
```

1. **Canvas — `panel`.** A fixed-size transparent panel (`DynamicIslandGeometry.fixedCanvasSize`)
   pinned to the top centre of `DynamicIslandGeometry.preferredScreen()`. It never resizes while
   cards open and close; SwiftUI (`DynamicIslandContentView`) draws inside it. While collapsed
   it has `ignoresMouseEvents = true`, so it never blocks the menu bar or windows underneath
   (`updateMousePassThrough` in `+Input`). Its root view, `PassThroughIslandView`, only accepts
   events inside the active hit rect (`DynamicIslandGeometry.activeHitRectInPanel`).
2. **Collapsed hit panel — `collapsedHitPanel`.** A tiny invisible panel sized exactly to the
   collapsed pill / side bubble (`CollapsedHitView`). It always accepts events, so the very first
   click or touchscreen tap lands without the canvas having to become key or wait for
   `mouseMoved`. Press = open card, hold (`longPressSeconds`) or right click = context menu,
   Option-press = quick start/pause. It is hidden while a card is open
   (`syncCollapsedHitPanel`).
3. **Dismiss backdrops — `dismissBackdropPanels`.** While a user-opened card (`.compact` /
   `.expanded`) is showing, one nearly transparent full-screen panel per display sits directly
   below the canvas; any click outside the card closes it (or first closes an open popover /
   menu). They are not shown for the automatic completion card
   (`DynamicIslandGeometry.shouldShowDismissBackdrop`).

### Window levels 25 / 26 / 27

Levels are expressed relative to `NSWindow.Level.mainMenu` (24). The comment on
`collapsedWindowLevel` records the measurement this is based on: the system menu bar is
layer 24, and **`MenuBarAgent` — which draws the system's own islands (Now Playing, camera/mic)
and their expanded cards — is layer 26.** Tokenisle never uses 26; it picks a side of it:

| Level | Constant | Used for | Why |
|---|---|---|---|
| 25 = mainMenu + 1 | `collapsedWindowLevel` | Canvas while collapsed (unless the slot override is `.forceCenter`); hit panel when beside a system island (`collapsedHitLayerOffset` = 1 for the side slots) | Below 26: when a system island expands, its card covers our bubble and receives its own clicks/touches. |
| 26 | — (system) | `MenuBarAgent` | Not ours. |
| 27 = mainMenu + 3 | `cardWindowLevel` | Canvas while a card is open, canvas collapsed with `.forceCenter`, hit panel in `.centerPrimary` and always in the classic-notch style, all dismiss backdrops | Above 26: in the centre slot the system draws its own black cutout shape at 26, and taps over the camera cutout must reach our hit panel; our open cards must sit above the system shape. |

The edge panel (`FloatingHUDController`) uses the ordinary `.floating` level and is unrelated
to this stack.

## 5. Full-screen detection and yielding

`SystemMediaMonitor` decides *where* the collapsed island sits (`resolvedSlotMode`):

| `IslandSlotMode` | When (automatic) |
|---|---|
| `.centerPrimary` | No system island active, or the menu bar is hidden (full-screen app), where the system island is not shown. |
| `.rightSecondaryMusic` | Audio is playing → a system Now Playing island owns the centre; we become a bubble to its right. |
| `.rightSecondaryCamera` | Camera / mic in use → a system capture island owns the centre. |
| `.leftCompactPill` | Both → the system owns centre and right; we sit left. |

Signals are polled once a second (`pollInterval`, with tolerance), on Space changes, on player
distributed notifications, and on pointer moves near the top edge while in full screen
(`handleMousePositionChanged`, throttled). No Accessibility or Screen Recording permission is
needed:

```
CGWindowListCopyWindowInfo ──► MenuBarProbeSnapshot ──► evaluateMenuBarVisible ─┐
 (names/bounds only)            • "Fullscreen Backdrop"   (hysteresis: top-edge  │
                                  window, settled = centred   reveal ≤5pt, keep  │
                                  within 40pt                 while ≤54pt)       │
                                • title-bar overlay slid down                    │
                                • pointer distance from top                      ├─► resolveSlot(override:,
CoreAudio "device running" (output) ─┐                                           │     menuBarVisible:,
NowPlayingHelper state (preferred) ──┴─► audioActive (with pause debounce) ──────┤     audioActive:,
CoreMediaIO camera / CoreAudio input ──► captureActive ──────────────────────────┘     captureActive:)
                                                                                        │
                                                         resolvedSlotMode ◄─────────────┘
```

Details worth knowing before you change this:

- **Menu bar hidden → claim the centre**, but only after a 0.35 s grace (`fullscreenHideGraceWorkItem`)
  that matches the macOS menu bar slide-up.
- **Playback stops → keep yielding for a while**, because the system island lingers:
  `pauseDebounceInterval(for:)` is 12 s for a paused track, 0.8 s when the player has nothing
  loaded, 4 s otherwise. In full screen the snap-back is immediate.
- `IslandSlotOverride` (Settings) can force a slot (`.forceCenter`, `.forceRightBubble`,
  `.forceLeftPill`) or yield even in full screen (`.alwaysYieldWhenMediaActive`). The fixed
  positions skip the probes entirely (`slotNeedsSignals`).
- All decisions are `static` functions (`evaluateMenuBarVisible`, `resolveSlot`,
  `isFullscreenBackdropSettled`, `isFullscreenTitlebarOverlay`, `pauseDebounceInterval`) and are
  covered in `MediaMonitorTests.swift`. Change the logic there, not in the probes.

`DynamicIslandPanelController` observes `$resolvedSlotMode` and `$slotOverride`, animates the
move, and re-levels the hit panel (§4). Display changes
(`didChangeScreenParametersNotification`) re-sync geometry immediately and once more 0.6 s later.

## 6. Now Playing helper process

macOS only answers MediaRemote queries from Apple-signed processes, so the ad-hoc signed app
cannot ask directly. `NowPlayingHelper` (in `SystemMediaMonitor.swift`) instead starts **one
long-lived `/usr/bin/osascript -l JavaScript` child** with an inline JXA script and the app's PID:

```
Tokenisle ──spawn──► /usr/bin/osascript (JXA, Apple-signed)
    ▲                    loop every 0.5 s:
    │                      parent PID gone? → exit
    │                      MRNowPlayingRequest.localIsPlaying / localNowPlayingItem
    │  stderr lines         print "2" playing | "1" paused with item | "0" inactive
    └──────────────────    on change, plus a heartbeat every ~5 s
```

- Output is parsed by `NowPlayingOutputParser` (pure, buffer capped at `maxPendingBytes`).
- While the helper has no answer, the monitor falls back to the CoreAudio heuristic.
- When the child exits, `NowPlayingRestartPolicy` decides whether and when to restart it
  (delay doubles from `baseDelay`, capped at `maxDelay`; gives up after `maxQuickFailures`
  quick failures in a row; a run of at least `healthyUptime` resets the count), so a broken
  helper never spins.
- `AppCoordinator.shutdown()` → `SystemMediaMonitor.shutdown()` stops the child on quit; the
  script also exits by itself when the parent PID disappears.

## 7. Persistence

All state is small JSON files in one directory, resolved by `PersistencePaths`:

| File | Written by | Type |
|---|---|---|
| `timer_state.json` | `TimerStore.saveState()` | `TimerStore.PersistedState` (mode, phase, settings, tags, selected tag, sessions) |
| `theme_config.json` | `ThemeManager` (`theme` didSet) | `ThemeConfig` |
| `surface_settings.json` | `ThemeManager` (`surfaces` didSet) | `SurfaceSettings` |
| `hud_state.json` | `FloatingHUDController` | `PersistedHUDState` |

**Data directory.** `~/Library/Application Support/Tokenisle/` by default. If the environment
variable `TOKENISLE_DATA_DIR` is set and non-empty, that directory is used instead — use it to
run a development build with throwaway data. Tests pass an explicit `baseDirectory` under
`$TMPDIR`.

**Backup policy (`JSONFileStore`) — nothing is ever deleted:**

- `save` encodes and writes atomically (temp file + rename) and creates the directory if needed.
  A crash mid-save leaves the previous file intact.
- `load` returns `.missing`, `.loaded(value)` or `.corrupt(backupURL:)`. A file that exists but
  cannot be read or decoded is **renamed** to `<name>.corrupt-yyyyMMdd-HHmmss` (with `-2`, `-3`…
  if that name exists) before the caller falls back to defaults, so the next save cannot
  overwrite the user's data.
- Partial decode: `LossyArray` skips bad array entries and `lenient(_:forKey:)` treats a missing
  / wrong-typed field as nil. `TimerStore` counts skipped entries; if any were skipped, the file
  is **copied** aside (`copyAside`) with the same naming before it is rewritten.
- `SurfaceSettings` decodes each field on its own, so one bad field never resets every setting.

Secrets are never in these files: tokens live in the login keychain (`KeychainHelper`).

## 8. Monotonic clock

`TimerStore` measures elapsed time on `CLOCK_MONOTONIC` (`TimerStore.systemMonotonicNow()`), not
the wall clock: changing the system time neither freezes nor jumps a running timer, and the clock
keeps counting through sleep. Wall-clock `Date`s are only used to stamp recorded sessions.

```
start():  runStartMonotonic = monotonicNow()
tick():   elapsedSeconds = accumulatedSeconds + max(0, monotonicNow() - runStartMonotonic)
pause():  fold the running span into accumulatedSeconds
```

The `Timer` that calls `tick()` fires every `tickInterval` (0.25 s) with `tickTolerance`
(0.025 s) so macOS can coalesce wake-ups; a late tick loses nothing because the value is
recomputed from the clock. Both clocks are injected through `TimerStore.init(monotonicNow:wallNow:)`
so tests can drive time.

## 9. Languages

- `AppLanguage` (`.system`, `.zhHans`, `.english`) is stored in `SurfaceSettings.language`.
  `.system` reads English unless the first preferred macOS language starts with `zh`.
  `ThemeManager.isEnglish` is the value views read.
- There are no `.strings` files. Every user-facing string is written inline in both languages:
  `L10n.t("中文", "English", english: isEnglish)`. Most views and controllers define a local
  shorthand `t(_ zh:, _ english:)` that forwards to `L10n.t` with the current language.
- Because views read `themeManager.isEnglish`, switching language re-renders everything at once
  without a restart. AppKit strings that SwiftUI does not own (window titles, the notification
  banner text via `TimerStore.prefersEnglish`, the Gemini sign-in window) are pushed by
  `AppCoordinator.applyLanguage`.
- **Every new user-facing string must be added in both languages.** Text produced in Core
  (`UsageText.swift`, `StudySession.swift`, `HotkeyBinding.swift`, …) takes an `english:`
  parameter the same way.

## 10. Testing conventions

- **Put logic in `TokenisleCore`.** The test runner cannot see the app target. If a decision
  lives in a view or window controller, move the decision into a `static` / pure function in
  Core (as with `DynamicIslandGeometry`, `EdgeSnapGeometry`, `PersistedHUDState`,
  `StudyFormatting`, `HotkeyRecorderState`) and call it from the app.
- **Runner.** `swift run TokenisleTestRunner` builds and runs a plain executable (no XCTest, so it
  works with Command Line Tools only). It prints `TokenisleTestRunner: N passed, M failed` and
  exits non-zero on any failure; a failing check prints `FAIL [name] at file:line`.
- **Layout.** `Tests/FocusIslandTestSuite/TestHarness.swift` defines `TestHarness.check(_:_:)` and the
  `TokenisleTestRunner` namespace. Each topic file adds one `run…Tests(_:)` extension:
  `TimerStoreTests`, `GeometryTests`, `MediaMonitorTests`, `SettingsAndL10nTests`,
  `PersistenceAndVersionTests`, `UsageProvidersTests`, `CoverageGapTests` (Core code the other
  groups do not reach: saved-file decoding and migration, multi-screen geometry, malformed usage
  responses, settings repair rules), `ClassicNotchTests`, `TokenLedgerTests`.
  `TokenisleTestSuite.runAll()` (in `TokenisleTestSuite.swift`) only calls the groups; the
  runner's `main.swift` and the XCTest target both call it — add your checks to the matching file,
  or add a new file plus one line in `runAll()`.
- **Isolation.** Tests never touch real settings: persistence tests use `PersistencePaths(baseDirectory:)`
  with temporary directories under `$TMPDIR`; `TimerStore` gets injected clocks and
  `enableSystemAlerts: false`. One test does a throwaway round trip through the login keychain
  via `/usr/bin/security` (see `docs/BUILDING.md`).
- **Version check.** The runner and `scripts/build_app.sh` both fail if `AppVersion.fallback`
  differs from the `VERSION` file.

Before a PR: `swift run TokenisleTestRunner` (0 failed) and `bash scripts/build_app.sh` (see [CONTRIBUTING.md](../CONTRIBUTING.md)).
