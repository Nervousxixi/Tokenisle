# Building Tokenisle

[README](../README.md) · [简体中文 README](../README.zh-CN.md)

## Requirements

| | |
|---|---|
| macOS | 14.0 (Sonoma) or later — to build and to run |
| Toolchain | Swift 5.10 or later: Xcode 15.3+ or the matching Command Line Tools (`xcode-select --install`) |
| Dependencies | None. Only Apple system frameworks; no SwiftPM packages are fetched |

Check your toolchain with `swift --version`. `Package.swift` declares Swift 5.10 as the minimum;
the steps below were last verified from a fresh copy (no `.build/`) with Swift 6.3.3 on Apple
silicon. If an older toolchain inside the supported range fails, please open an issue.

No network access is needed: there are no packages to resolve. On Apple silicon a first build from
scratch takes about a minute (test runner ~30s, release build ~50s); later builds are incremental.

## Get the source

```bash
git clone <repo-url> && cd Tokenisle
```

If you downloaded a ZIP instead, `cd` into the extracted folder (for example `Tokenisle-main`);
the folder name does not matter. Run every command below from that folder.

## Run the tests (optional)

```bash
swift run TokenisleTestRunner
```

The test suite is a plain executable (no XCTest), so it also works with Command Line Tools only.
It prints `TokenisleTestRunner: N passed, 0 failed` and exits non-zero on any failure.

Notes:
- One test does a round trip through the **login keychain** via `/usr/bin/security`: it writes a
  throwaway item, reads it back and deletes it. On a machine without an unlocked login keychain
  (e.g. a headless CI runner) that test may fail.
- The tests never touch your real settings; anything that persists uses temporary directories
  under `$TMPDIR` (`TokenisleTest-<UUID>`), which the tests remove again.

## Build the app bundle

Quit any running copy of Tokenisle first — `build_app.sh` deletes and recreates `build/Tokenisle.app`, and running two copies at once draws two islands.

```bash
bash scripts/build_app.sh
```

This:
1. Reads the version from the `VERSION` file and checks it matches `AppVersion.fallback`.
2. Prints whether the optional build flag `TOKENISLE_GROKBOT` is on or off (see below).
3. Runs `swift build -c release` and checks that the binary matches the flag (with the flag off it
   must not contain the Grok Bot code; with it on it must).
4. Assembles `build/Tokenisle.app` with a generated `Info.plist` (`LSUIElement` — menu bar app,
   no Dock icon), validates it with `plutil` and checks that `CFBundleShortVersionString` matches
   `VERSION`.
5. Signs it **ad-hoc** (`codesign --sign -`) and verifies the signature.

A successful run ends with `valid on disk`, `satisfies its Designated Requirement` and
`Done: <path>/build/Tokenisle.app`. Any `error:` line means the bundle was not finished.

Run it with `open build/Tokenisle.app`, or move it to `/Applications` (recommended if you plan to
turn on **Launch at Login**, which macOS may reject for an app inside `build/`).

Because `LSUIElement` is enabled, Tokenisle does not appear in the Dock or `⌘Tab`. After the
welcome guide closes, look for the pill at the top center of the built-in display and the
Tokenisle icon in the top-right menu bar (or press `⌃⌥L` to toggle the island).

For a quick debug run without a bundle: `swift run Tokenisle` (some things that depend on a
bundle, such as launch at login and notifications, will not work that way).

## Built-in platforms

All six platforms (Claude, Antigravity, Gemini, ChatGPT, Muse, Grok Bot) are compiled into every build. On fresh installs, Grok Bot is disabled by default (`SurfaceSettings.defaultDisabledPlatforms`) and can be enabled in **Settings › AI Usage**.

## Signing and Gatekeeper

The bundle is ad-hoc signed: there is no Apple Developer ID and no notarization.

- An app **you built yourself** on your Mac is not quarantined and normally opens directly.
- An app **downloaded** as a prebuilt archive (if one is ever published) will be blocked by
  Gatekeeper ("cannot verify the developer" / "is damaged"). To open it, either:
  1. Right-click the app → **Open**, or go to **System Settings › Privacy & Security** and click
     **Open Anyway**; or
  2. Remove the quarantine attribute: `xattr -dr com.apple.quarantine /path/to/Tokenisle.app`.
  Only do this for a build you trust. Building from source avoids the issue entirely.

Why some things look unusual for an ad-hoc signed app:
- Keychain access goes through `/usr/bin/security` instead of the Security framework, so macOS
  does not ask for the login password again after every rebuild (an ad-hoc signature changes
  with every build).
- The Now Playing state is read by a small `/usr/bin/osascript` helper process, because macOS
  only answers MediaRemote queries from Apple-signed processes.

## Changing the version

The `VERSION` file at the repo root is the single source of truth (`X.Y.Z`, digits only).
When you bump it, also update `AppVersion.fallback` in
`Sources/FocusIslandCore/Models/AppVersion.swift` to the same value — both the test runner and
`build_app.sh` fail if they differ. `build_app.sh` writes the version into
`CFBundleShortVersionString`.

## Developer switches

These are off unless you pass them explicitly.

| Switch | Effect |
|---|---|
| `TOKENISLE_GROKBOT=1` (env var, **build time**) | Compiles in the optional Grok Bot platform; see [Optional build flag](#optional-build-flag-grok-bot-tokenisle_grokbot). |
| `TOKENISLE_DATA_DIR=/some/dir` (env var) | Store all data files in that directory instead of `~/Library/Application Support/Tokenisle/`. Useful for trying a build without touching your real settings. |
| `--preview-completion` | Shows a sample phase-completion card shortly after launch. |
| `--compact-island` / `--expand-island` | Opens the compact card / full dashboard shortly after launch. |
| `--touch-probe` | Diagnostic: logs how pointer/touch events reach the app to `~/Library/Logs/Tokenisle-touch.log`. |

Pass launch arguments to the binary inside the bundle, e.g.:

```bash
TOKENISLE_DATA_DIR=/tmp/fi-test build/Tokenisle.app/Contents/MacOS/Tokenisle --expand-island
```

Quit any running copy first; two copies would both draw an island.

## Project layout

```
Package.swift                 # reads the optional TOKENISLE_GROKBOT build flag
VERSION                       # app version, single source of truth
scripts/build_app.sh          # release build + .app bundle + ad-hoc signing
Sources/FocusIslandCore/       # models, geometry, timer, persistence, usage providers (testable)
Sources/FocusIsland/           # AppKit/SwiftUI app: windows, views, hotkeys
Tests/FocusIslandTestSuite/    # the checks: one *Tests.swift per topic, run by the two targets below
Tests/FocusIslandTestRunner/   # `swift run TokenisleTestRunner` (plain executable, no XCTest)
Tests/FocusIslandXCTests/      # `swift test` wrapper around the same suite
```

Keep logic that can be tested in `TokenisleCore`; the test runner only links that module.
