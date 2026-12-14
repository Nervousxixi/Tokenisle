<p align="center">
  <img src="docs/assets/hero.svg" alt="Tokenisle: a study timer and AI usage monitor that lives in your Mac's notch" width="100%">
</p>

<p align="center">
  <a href="https://nervousxixi.github.io/Tokenisle/"><b>Website</b></a> ·
  <a href="#download"><b>Download</b></a> ·
  <a href="#build-and-run"><b>Build</b></a> ·
  <a href="#privacy"><b>Privacy</b></a> ·
  English | <a href="README.zh-CN.md">简体中文</a> | <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 5.10" src="https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-0-4fd1ff">
  <img alt="No telemetry" src="https://img.shields.io/badge/telemetry-none-8b5cf6">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-lightgrey"></a>
</p>

<p align="center">
  <img src="docs/assets/demo.gif" alt="The island opening from a small pill into a focus card and closing again" width="600">
</p>

**Tokenisle** is a native macOS app that puts a study timer (Pomodoro + stopwatch) and an AI usage monitor in a Tokenisle around the notch, the menu bar, and a screen-edge panel. Pure Swift, no third-party dependencies, no telemetry.

> **Disclaimer**: Tokenisle is an independent project, not affiliated with or endorsed by Apple, Anthropic, Google, OpenAI, Muse, xAI or Cursor. The AI usage monitor reads credentials that other apps already keep on your Mac and calls endpoints that are not documented public APIs; they may change or stop working at any time. Please check that this fits each provider's terms before you turn it on.

## Highlights

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/timer.png" alt="Focus ring with 26:00 left in a 45-minute session">
      <h3>Turn the ring. Start focusing.</h3>
      Pomodoro or stopwatch, set by dragging the ring. Quick lengths under it, Clock-style wheels for anything from 1 second to 5 hours, and a tag for every session.
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/usage.png" alt="AI usage cards for Claude, Antigravity, Gemini, ChatGPT and Muse">
      <h3>Know your limits before you hit them.</h3>
      Five-hour and weekly windows for Claude, Antigravity, Gemini, ChatGPT and Muse, side by side. Cards turn amber, then red, as a quota runs low.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <p align="center"><img src="docs/assets/dock.png" alt="Screen-edge panel" height="300">&nbsp;&nbsp;<img src="docs/assets/detail.png" alt="Claude detail card" width="260"></p>
      <h3>Out of the way. Always in reach.</h3>
      A glass panel docked to either screen edge folds into a hairline and slides out when your pointer arrives. Hover a ring for the details.
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/ledger.jpg" alt="Token ledger with totals, cost, live velocity and an activity heatmap">
      <h3>Every token, accounted for.</h3>
      The Token Ledger reads local Claude Code, Codex and Antigravity logs (model names and token counts only, never your conversations) and shows totals, API-equivalent cost, live speed and a year of activity.
    </td>
  </tr>
</table>

The collapsed island looks like the system's own Music island: a plain black pill around the camera, with the session's progress traced as a thin line just outside it.

## Features

Modules (study timer, AI usage) and desktop entry points (island, menu bar, edge panel) can be combined freely; at least one of each stays on.

### Tokenisle / notch
- Works with OLED pill cutouts (floating pill) and classic notches (flush-top shape); detected automatically, can be overridden in Settings › Tokenisle.
- Shares the top of the screen with the system's own islands: holds the center when idle, moves to a 33pt bubble beside the system island while music or the camera/microphone is active, and to a compact left pill when both music and camera/microphone are active. Five position modes, including `"Always Center Island"`. After playback pauses it waits (12s while a track is still loaded, 0.8s once the player is idle) before taking the center back.
- Click opens a compact card (or opens the full dashboard directly if enabled in Settings › Tokenisle); click its header or ⌄ for the full dashboard. Right-click or press-and-hold (0.5s) for a menu; Option-click toggles start/pause. Esc, a two-finger swipe up, or a click outside collapses the card. Optional Hover to Expand.
- Adapts cleanly to displays without a camera cutout using a compact 24pt top-edge mini-pill.
- A completion card drops from the island when a Pomodoro phase ends (Start next / Later / Open dashboard); it closes after 20s unless you hover it, and no duplicate system banner is sent.

### Menu bar and edge panel
- Menu bar icon: left-click opens the dashboard; right-click offers **Open Dashboard**, **Refresh AI Usage**, **Tokenisle Position**, **Settings…**, and **Quit Tokenisle** (items for modules that are off are hidden).
- Screen-Edge Panel: drag its top bar within 24pt of the left or right screen edge (including corners) to dock it as a 3pt strip that slides out on hover (optionally invisible while idle); pin it open or float it anywhere. It remembers which display it was docked to.

### Study timer and history
- Pomodoro (default 25 / 5 / 15 min, a long break every 4th session of the day) and stopwatch with a cycle ring (5–240 min, default 60).
- Quick lengths 25 / 45 / 60 / 100 min under the ring (drag to reorder, up to five); any focus length from 1 second to 5 hours, typed or picked on hour / minute / second wheels (scroll or drag); short break 1–60 min, long break 1–90 min.
- Measured on a monotonic clock, so changing the system time never freezes or jumps a running timer.
- Study tags (5 defaults; add with 8 colors, rename, delete) and a history window (Today / 7 Days / All) with a per-tag breakdown, per-session delete and clear-all.

### AI usage monitor
| Platform | How it gets the numbers |
|---|---|
| Claude | Reads the token Claude Code keeps in the login keychain and queries Anthropic's usage endpoint (5h / 7d windows). Optional backup: sign in to claude.ai once inside the app, and Tokenisle reads the same numbers from claude.ai whenever Anthropic's endpoint is rate-limited or the token has expired. |
| Antigravity | Runs the local `agy usage --json` CLI; if that fails, queries a running Antigravity language server on `127.0.0.1`. |
| Gemini | Loads gemini.google.com/usage in a hidden web view after you sign in once inside the app. |
| ChatGPT | Reads (never writes) the token the Codex CLI / ChatGPT app keeps in `~/.codex/auth.json` and queries chatgpt.com's usage endpoint (5h / 7d windows). |
| Muse | Loads muse.ai in a hidden web view after you sign in once inside the app, and reads the "% used" figure from the page. |
| Grok Bot *(off by default; opt-in in Settings)* | Browser sign-in (PKCE) against cursor.com; tokens kept in the login keychain. |

- Six platforms are built in (Claude, Antigravity, Gemini, ChatGPT, Muse, Grok Bot). On fresh installs, Grok Bot is disabled by default until you enable it in **Settings › AI Usage**.
- 2×2 cards next to the timer, or one row per platform when only the usage module is on; drag to reorder.
- Refresh every 1 / 3 / 5 / 10 min (default 3). Errors offer Retry (refetch only); only a missing sign-in opens a sign-in flow.

### Token Ledger
- Settings › Token Ledger totals the tokens in your local Claude Code, Codex and Antigravity session logs: today, this week, this month or all time, with API-equivalent cost (editable rates), cache hit rate, live tokens per second and a 2D heatmap or 3D skyline of daily activity.
- Only model names, times, ids and token counts are read and kept; message text is never read. Logs are only scanned while the page is open.

### Other
- Global shortcuts via Carbon (no Accessibility permission): ⌃⌥P start/pause, ⌃⌥L show/hide Tokenisle; re-recordable, conflicts are reported in Settings › General.
- Chinese / English UI (or follow the system), switches instantly.
- Light / dark / system themes with adjustable Accent, Glow / Progress Shimmer, Glass Tint, Glass Opacity (35–95%), and Glow Intensity (0–100%).
- Data files are written atomically; an unreadable file is moved aside as `<name>.corrupt-<timestamp>` instead of being overwritten.

## Requirements

- macOS 14 (Sonoma) or later
- To build: Swift 5.10+ (Xcode 15.3+ or Command Line Tools)

## Download

1. Download `Tokenisle-<version>-macOS.zip` (or the always-latest [Tokenisle-macOS.zip](https://github.com/Nervousxixi/Tokenisle/releases/latest/download/Tokenisle-macOS.zip)) from [Releases](https://github.com/nervousxixi/Tokenisle/releases/latest), unzip it and drag **Tokenisle.app** into **Applications**.
2. The app is not notarized by Apple (it has an ad-hoc signature only), so the first time macOS says it can't check it for malicious software. Click **Done**.
3. Open **System Settings › Privacy & Security**, scroll to **Security**, click **Open Anyway** next to "Tokenisle was blocked", and confirm with your password. After that it opens normally.
   - On macOS 14 you can instead Control-click the app in Finder, choose **Open**, then **Open**.
   - Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Tokenisle.app`
4. Tokenisle lives in the menu bar and the notch, not the Dock (see [First launch](#first-launch-and-permissions)).

## Build and run

```bash
git clone https://github.com/nervousxixi/Tokenisle.git && cd Tokenisle
swift run TokenisleTestRunner   # optional; runs the self-tests (one writes and deletes a throwaway login keychain item)
bash scripts/build_app.sh        # builds build/Tokenisle.app (ad-hoc signed)
open build/Tokenisle.app
```

- Downloaded a ZIP instead of cloning? `cd` into the extracted folder (e.g. `Tokenisle-main`); the folder name does not matter.
- No network is needed to build (no third-party packages). A first build from scratch takes about a minute on Apple silicon (tests ~30s, release build ~50s); later builds are incremental.
- Quit any running copy of Tokenisle before rebuilding (`build_app.sh` replaces `build/Tokenisle.app`).
- **Gatekeeper on first open**: a bundle you build yourself on your Mac normally opens directly. If you open a downloaded / quarantined `.app` and macOS blocks it, right-click the app → **Open** (or allow it in **System Settings › Privacy & Security › Open Anyway**), or run `xattr -dr com.apple.quarantine /path/to/Tokenisle.app` for a build you trust.
- See [docs/BUILDING.md](docs/BUILDING.md) for full build details, Gatekeeper notes, versioning, and developer switches.

## First launch and permissions

- **No Dock icon**: Tokenisle is a menu bar app (`LSUIElement = true`) and does not appear in the Dock or `⌘Tab`. On first launch, a 3-page **Welcome Guide** lets you choose modules (**Study Timer + AI Usage** is pre-selected) and desktop entry points; reopen it anytime from **Settings › General**.
- **Can't see the island?** Look at the top-center of your built-in display and the **Tokenisle** icon in the top-right menu bar. If the island is hidden while idle, turned off, or on a different display, click the menu bar icon, press `⌃⌥L` (default toggle shortcut, when enabled), or open **Settings › General** to check enabled **Entry Points**.
- **Notifications** (optional): requested only the first time a notification banner is needed.
- **Keychain** (AI usage module only): accessed through `/usr/bin/security`. macOS may ask once before reading Claude Code's item.
- **Accessibility / Camera / Microphone**: not needed (device in-use status is read as boolean metadata only; no audio or video is captured).
- **Screen Recording** (optional, off by default): only requested if you opt into **Settings › Tokenisle › Enhanced Live Activity Avoidance**, which reads solely the alpha channel of `MenuBarAgent`'s top-center `360×44pt` strip (never user windows) to detect iPhone Live Activities such as phone calls.
- **Launch at Login**: off by default (**Settings › General**). If you want to enable it, move `Tokenisle.app` to `/Applications` first — macOS may reject login items launched from `build/`.

## Privacy

Tokenisle has **no telemetry, analytics or server of its own**. Your study history and settings never leave your Mac.

**Files it writes** — `~/Library/Application Support/Tokenisle/` (or `$TOKENISLE_DATA_DIR`). Upgrading from FocusIsland 1.0, the first launch copies `~/Library/Application Support/FocusIsland/`, your settings and the Grok Bot sign-in over once; the old copies are left in place.
`timer_state.json` (timer settings, tags, sessions), `theme_config.json` (appearance), `surface_settings.json` (modules, entry points, hotkeys, language, island options), `hud_state.json` (edge panel position, display), `token_ledger.json` / `token_ledger_cache.json` (Token Ledger rates and fees / per-log token counts), plus `*.corrupt-*` backups if a file was unreadable. When you connect Antigravity, a one-off `focusisland_agy_login.command` script is written to the system temporary directory (`$TMPDIR`) and opened in Terminal.

**Files it reads** — the files above; app icons from `/Applications` and `~/Applications`; the `agy` executable location; `~/.codex/auth.json` (ChatGPT, read only); and, only while Settings › Token Ledger is open, the local Claude Code / Codex / Antigravity session logs (`~/.claude/projects`, `~/.codex/sessions`, `~/.codex/archived_sessions`, `~/.gemini/antigravity/brain`), of which only model names, times, ids and token counts are kept.

**Keychain items** (via `/usr/bin/security`):
- `Claude Code-credentials` — read only.
- `io.github.nervousxixi.Tokenisle.grokbot` / `oauth_tokens` — Grok Bot tokens: written on sign-in, read on refresh, deleted on Disconnect (only when Grok Bot is enabled and connected).

**Network** — only while the AI usage module is on, and only to the services themselves:
`api.anthropic.com` (Claude), `claude.ai` (Claude backup source, only after you connect it, in a web view whose sign-in lives in the system WebKit store), `gemini.google.com` and `accounts.google.com` (Gemini, in a web view whose sign-in lives in the system WebKit store), `chatgpt.com` (ChatGPT, with the token read from `~/.codex/auth.json`), `muse.ai` (Muse, in a web view whose sign-in lives in the system WebKit store), `cursor.com` / `api2.cursor.sh` (Grok Bot, only when enabled and signed in), `127.0.0.1` (local Antigravity server), plus whatever the `agy` CLI itself contacts. Usage results are kept in memory only.

**Processes it starts** — `/usr/bin/security` (keychain), `agy`, `/bin/ps` and `/usr/sbin/lsof` (Antigravity, AI usage on only), and one `/usr/bin/osascript` helper that reports the system Now Playing state (it runs while the app runs and quits with it).

**Also observed, once a second, metadata only** — the on-screen window list (owner, name, position — no window contents), and whether audio output, a microphone (audio input), or a camera is in use (boolean status only; no audio or video is recorded). Used solely to position the island (skipped when a fixed island position mode is chosen). Tokenisle also listens to global pointer movement and click coordinates solely for Hover to Expand and clicking outside to close cards (no keystroke logging; only two configurable global shortcuts are registered via Carbon).

Turning the AI usage module off stops all polling, keychain reads and network requests. Note that on a fresh install the module is on by default, so the first fetch happens at launch.

## Known limitations

- Island sizes and offsets were calibrated on one 14" OLED-cutout MacBook Pro; other displays may be slightly off. Screens without a cutout show a floating pill at the top center.
- Now Playing detection relies on Apple's private MediaRemote framework (through `osascript`) and may break in future macOS versions.
- All six AI providers depend on undocumented endpoints or page structure and can break or rate-limit (e.g. HTTP 429) at any time.
- Release downloads are ad-hoc signed, not notarized; macOS asks you to allow the first launch (see [Download](#download)).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). For how the code is organized (modules, data flow, island windows, persistence, tests), read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## License

[MIT](LICENSE) © 2026 Nervousxixi.

---

See also: [CHANGELOG.md](CHANGELOG.md) (version history) · [SECURITY.md](SECURITY.md) (reporting vulnerabilities) · [CONTRIBUTING.md](CONTRIBUTING.md) (contributing)
