# Contributing

Thanks for your interest in Tokenisle. Issues and pull requests are welcome.

New to the code? Start with [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): modules, main types, data flow, the island window stack, persistence, languages and test conventions.

## Before you open a PR

1. Build and test locally (see [docs/BUILDING.md](docs/BUILDING.md)):
   ```bash
   swift run TokenisleTestRunner   # must end with "0 failed"
   bash scripts/build_app.sh        # must finish with "Done: …/build/Tokenisle.app"
   ```
2. Keep the project free of third-party dependencies.
3. Put logic that can be tested in `Sources/FocusIslandCore/` and add a check to the
   matching `Tests/FocusIslandTestSuite/*Tests.swift` file (`TokenisleTestSuite.runAll()` only runs the groups).
4. Every user-facing string must exist in both languages (`L10n.t("中文", "English", english:)`).
5. Do not commit build output, personal paths, tokens, cookies or other credentials. Use
   `TOKENISLE_DATA_DIR` to test with throwaway data.

## In the PR description

- What changed and why.
- How you checked it on a real Mac, especially for changes to the island geometry, multiple
  displays, full-screen behavior, or touch/pointer input. Mention the Mac model / display type
  (notch, OLED cutout, no cutout, external display).
- Screenshots for visible UI changes, in light and dark mode if relevant.

## Privacy

Tokenisle has no telemetry and no server of its own. Changes that add network requests,
read new local files, or touch the keychain must say so in the PR and update the Privacy
section of both READMEs.
