# Security Policy

## Supported Versions

Tokenisle is currently distributed as source code for macOS 14 (Sonoma) and later. Security fixes apply to the latest release line only:

| Version | Supported |
|---|---|
| 1.2.x (latest) | Yes |
| < 1.2.0 | No |

## Reporting a Vulnerability

**Please do not report security vulnerabilities, credential handling bugs, or token exposure issues in public GitHub issues.**

Instead, report them privately through one of the following channels:

- **GitHub Private Vulnerability Reporting**: `<repo-url>/security/advisories/new`
- **Email**: `<security-contact-email>`

Please include as much of the following as you can:

- Tokenisle version (shown at the bottom of the **Settings** sidebar, or in `VERSION`) and macOS version.
- Steps to reproduce or a minimal proof of concept.
- Expected security impact (e.g., credential leakage, privilege boundary, unintended file/network access).
- A suggested fix or mitigation, if you have one.

> **Important:** Never attach real OAuth tokens, Keychain exports, browser cookies, or personal logs containing credentials to a report. Redact all secrets before sending.

### Response Expectations

- Acknowledgement: within `<acknowledgement-window, e.g., 72 hours>`
- Status update or remediation plan: within `<triage-window, e.g., 7 days>`
- Coordinated disclosure: we will agree on a disclosure date with the reporter once a fix is ready.

---

## Security & Data Access Scope

Tokenisle has **no telemetry, analytics, crash reporting server, or backend of its own**. Study history, tags, appearance, and app settings remain local to your Mac.

Because the optional AI usage monitor interacts with local credentials and external endpoints, this section documents the exact scope of what the app accesses so users and security reviewers can verify it against the source code.

### 1. Local Credentials & macOS Keychain

- **Optional Screen Recording** (off by default): Tokenisle never requests Screen Recording unless the user explicitly enables **Settings › Tokenisle › Enhanced Live Activity Avoidance**, which uses `ScreenCaptureKit` (`desktopIndependentWindow`) solely on `MenuBarAgent`'s top-center `360×44pt` strip and reads only its alpha channel (never user windows).

Keychain access is performed via `/usr/bin/security` rather than linking directly against the Security framework for item ACLs, because ad-hoc signed rebuilds change code identity on every build. Secrets written by Tokenisle are passed over `stdin` (`security -i`) so they do not appear in process command-line arguments.

| Credential / Store | Access | Purpose |
|---|---|---|
| Login Keychain: `Claude Code-credentials` | **Read-only** | Reads the existing OAuth access token saved by Claude Code when the AI usage module is enabled. Never modified or written by Tokenisle. |
| Login Keychain: `<keychain-service-grokbot>` / `oauth_tokens` | **Read / Write / Delete** | Stores PKCE OAuth tokens issued during Grok Bot sign-in; read on refresh; deleted immediately on **Disconnect**. Disabled by default on fresh installs until enabled in **Settings › AI Usage**. |
| `~/.codex/auth.json` (written by the Codex CLI / ChatGPT app) | **Read-only** | Reads the existing ChatGPT OAuth access token (and account id, if present) to query ChatGPT usage when the AI usage module and the ChatGPT platform are enabled. Never created, refreshed, or rewritten by Tokenisle. **Connect** on ChatGPT only opens the ChatGPT app (or its usage page in your browser); nothing is signed in from Tokenisle. |
| macOS WebKit default data store (`WKWebsiteDataStore.default()`) | **WebView session** | Holds your Google sign-in session for the embedded Gemini usage `WKWebView`, and your Muse sign-in session for the embedded Muse sign-in window and hidden Muse usage `WKWebView`. Cookies are managed by WebKit and are not exported by Tokenisle. |
| Antigravity local language server `--csrf_token` | **In-memory fallback read** | If `agy usage --json` does not return usage, Tokenisle inspects running Antigravity `language_server` process arguments via `/bin/ps` and listening TCP ports via `/usr/sbin/lsof` to query the local server over loopback (`127.0.0.1`). |

> Note: The self-test suite (`swift run TokenisleTestRunner`) includes one Keychain round-trip test that writes, reads back, and deletes a throwaway login keychain item.

### 2. Network Endpoints

Tokenisle makes **zero network requests** while the AI usage module is turned off (and requires no network access to build). When the AI usage module is enabled (currently on by default on a fresh install), requests are sent **only** directly to the configured services:

| Platform | Endpoints | Notes |
|---|---|---|
| Claude | `https://api.anthropic.com/api/oauth/usage` | Sends the Claude Code OAuth bearer token over HTTPS. |
| Gemini | `https://gemini.google.com/usage`, `https://accounts.google.com` | Loaded inside a `WKWebView` (hidden during background refresh; torn down when the AI usage module is turned off). |
| ChatGPT | `https://chatgpt.com/backend-api/wham/usage` | Sends the OAuth bearer token from `~/.codex/auth.json` over HTTPS (read-only `GET`). Not a documented public API. |
| Muse | `https://muse.ai/?settings_tab=general` (plus whatever that page and its sign-in flow load) | Loaded inside a `WKWebView` (the visible sign-in window, or hidden during background refresh; torn down when the AI usage module is turned off). Injected scripts only read the page's own usage responses and the "% used" text; nothing is sent elsewhere. |
| Grok Bot | `https://cursor.com/loginDeepControl`, `https://api2.cursor.sh` (`/auth/poll`, `/oauth/token`, `/aiserver.v1.DashboardService/GetSandUsageStatus`) | Browser PKCE OAuth sign-in and HTTPS RPC calls. Disabled by default on fresh installs until enabled and signed in via **Settings › AI Usage**. |
| Antigravity | `https://127.0.0.1:<port>/exa.language_server_pb.LanguageServerService/GetUserStatus` (plus any endpoints contacted directly by the local `agy` CLI) | Loopback-only (`NSAllowsLocalNetworking = true`). Self-signed TLS trust is strictly limited to `127.0.0.1` and `localhost` (`LocalhostTLSDelegate`). |

Usage snapshots are held **in memory only** and are never written to disk.

### 3. Local Files, Child Processes & System Metadata

- **Files written**: Atomic JSON writes in `~/Library/Application Support/Tokenisle/` (or `$TOKENISLE_DATA_DIR`): `timer_state.json`, `theme_config.json`, `surface_settings.json`, `hud_state.json`, `token_ledger.json` (rates and subscription fees typed on the Token Ledger page), `token_ledger_cache.json` (per-log-file token counts, see below), plus `*.corrupt-<timestamp>` backups if a file cannot be decoded. When starting Antigravity CLI sign-in, a temporary `focusisland_agy_login.command` script is written to `$TMPDIR` and opened in Terminal.
- **Files read**: The settings/history files above, app icons from `/Applications` and `~/Applications`, the `agy` binary path (`~/.local/bin/agy`, `/usr/local/bin/agy`, `/opt/homebrew/bin/agy`), and `~/.codex/auth.json` (ChatGPT, see the credentials table).
- **Token Ledger (Settings › Token Ledger, shown only while the AI usage module is on)**: while that page is open it reads the local session logs of Claude Code (`~/.claude/projects/**/*.jsonl`), Codex (`~/.codex/sessions/**/*.jsonl`, `~/.codex/archived_sessions/**/*.jsonl`) and Antigravity (`~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl`). Only lines carrying a usage marker are decoded, and only model names, timestamps, message / request ids and token counts are kept (in `token_ledger_cache.json`); prompts, replies and tool output are never stored. Costs are computed locally from built-in or user-entered rates; nothing is sent over the network.
- **Child processes**: `/usr/bin/security` (Keychain), `agy`, `/bin/ps`, `/usr/sbin/lsof` (Antigravity, AI usage enabled only), and one `/usr/bin/osascript` helper that reports system Now Playing state via Apple's MediaRemote framework (terminates when the app quits).
- **System metadata & input**: Does not request Accessibility, Screen Recording, Camera, or Microphone permissions. Observes on-screen window metadata (owner, name, frame — never window contents) and boolean audio-output / microphone / camera in-use status once per second solely to position the island (skipped when a fixed island position mode is selected). Listens to global pointer movement and click coordinates solely for Hover to Expand and click-outside dismissal; registers only two configurable Carbon global shortcuts (no keystroke logging).
- **Developer diagnostic switch**: `--touch-probe` is **off by default**. When explicitly passed on launch, it logs pointer/touch event types and coordinates (no keyboard events) to `~/Library/Logs/Tokenisle-touch.log`.

### 4. Code Signing

`scripts/build_app.sh` produces an **ad-hoc signed** (`codesign --sign -`) app bundle without Apple Developer ID signing or notarization. We strongly recommend building directly from audited source rather than bypassing Gatekeeper on untrusted prebuilt binaries.

## Out of Scope

The following are generally outside Tokenisle's security boundary (though regular bug reports are welcome):

- Rate limiting (e.g., HTTP 429), breaking schema changes, or terms-of-service enforcement on third-party undocumented endpoints.
- Vulnerabilities within third-party tools or system components (`agy`, Claude Code, macOS frameworks, WebKit).
- Local attacks requiring prior compromise of the user's macOS login session or unlocked login keychain.
