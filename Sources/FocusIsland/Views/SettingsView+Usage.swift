import SwiftUI
import TokenisleCore

// MARK: - 4. AI Usage

/// Its own view so a background usage refresh re-renders this page only, never the sidebar or
/// another tab.
struct UsageSettingsPage: View, SettingsPageSupport {
    typealias PlatformActionHint = SettingsView.PlatformActionHint

    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    var onConnectPlatform: (AIPlatform) -> Void

    /// Shown after clicking Connect on Claude / AGY / ChatGPT when the local sign-in is missing.
    @State private var platformActionHint: [AIPlatform: PlatformActionHint] = [:]
    @State private var checkingPlatforms: Set<AIPlatform> = []

    // Refresh interval choices and labels live in TokenisleCore (`SurfaceSettings`).
    private func refreshIntervalLabel(_ seconds: Int) -> String {
        SurfaceSettings.refreshIntervalLabel(seconds, language: themeManager.resolvedLanguage)
    }

    private var refreshIntervalOptions: [Int] {
        themeManager.surfaces.refreshIntervalOptions
    }

    /// Grok Bot's browser sign-in is waiting.
    private func isGrokBotAuthPending(_ platform: AIPlatform) -> Bool {
        platform == .grokBot && usageCoordinator.isGrokAuthInProgress
    }

    /// The Disconnect button. Gemini / Muse / Grok Bot sign out for real; the platforms that only
    /// read local credentials (Keychain, CLI, `~/.codex/auth.json`) are flagged so nothing is read
    /// until the user connects again.
    private func disconnectPlatform(_ platform: AIPlatform) {
        platformActionHint[platform] = nil
        switch platform {
        case .gemini:
            Task { await usageCoordinator.disconnectGemini() }
        case .muse:
            Task { await usageCoordinator.disconnectMuse() }
        case .grokBot:
            usageCoordinator.disconnectGrokBot()
        case .claude, .antigravity, .chatgpt:
            themeManager.surfaces.setPlatformDisconnected(true, for: platform)
        }
    }

    private func handlePlatformButton(_ platform: AIPlatform) {
        platformActionHint[platform] = nil
        if themeManager.surfaces.isPlatformDisconnected(platform) {
            // Clearing the flag reaches `UsageCoordinator.setDisconnectedPlatforms` (through
            // `AppCoordinator.syncUsagePolling`), which reads the local credentials again at once.
            themeManager.surfaces.setPlatformDisconnected(false, for: platform)
            return
        }
        if usageCoordinator.action(for: platform) == .refresh {
            checkingPlatforms.insert(platform)
            Task {
                await usageCoordinator.refresh(platform)
                checkingPlatforms.remove(platform)
            }
            return
        }
        switch platform {
        case .claude:
            checkingPlatforms.insert(.claude)
            Task {
                await usageCoordinator.refresh(.claude)
                checkingPlatforms.remove(.claude)
                // Only a missing sign-in gets the "run claude" hint; offline, rate limits and
                // expired credentials already read correctly on the status line above.
                if usageCoordinator.snapshot(for: .claude).state == .needsAuth(.claudeNotSignedIn) {
                    platformActionHint[.claude] = .claudeNotSignedIn
                }
            }
        case .antigravity:
            if !usageCoordinator.isAgyInstalled {
                checkingPlatforms.insert(.antigravity)
                Task {
                    await usageCoordinator.refresh(.antigravity)
                    checkingPlatforms.remove(.antigravity)
                    if !usageCoordinator.snapshot(for: .antigravity).state.isConnected && !usageCoordinator.isAgyInstalled {
                        platformActionHint[.antigravity] = .agyNotInstalled
                    }
                }
            } else {
                onConnectPlatform(.antigravity)
            }
        case .gemini, .muse:
            onConnectPlatform(platform)
        case .chatgpt:
            // Check again first: the user may have signed in since the last poll. Only when the
            // credentials are still missing or rejected is the ChatGPT app (or usage page) opened.
            checkingPlatforms.insert(.chatgpt)
            Task {
                await usageCoordinator.refresh(.chatgpt)
                checkingPlatforms.remove(.chatgpt)
                let state = usageCoordinator.snapshot(for: .chatgpt).state
                guard case .needsAuth = state else { return }
                onConnectPlatform(.chatgpt)
                if state == .needsAuth(.chatgptNotSignedIn) {
                    platformActionHint[.chatgpt] = .chatgptNotSignedIn
                }
            }
        case .grokBot:
            onConnectPlatform(platform)
        }
    }

    var body: some View {
        let usageOn = themeManager.surfaces.showUsageModule
        return Form {
            if !usageOn {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.slash")
                            .foregroundStyle(.secondary)
                        Text(t("AI 用量监控当前已关闭，开启后才会探测各平台配额。", "AI Usage Monitor is off. Turn it on to check platform usage."))
                            .font(.system(size: 12))
                        Spacer()
                        Button(t("开启", "Turn On")) {
                            themeManager.surfaces.showUsageModule = true
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section {
                // Every platform, switched off or not: a disabled one stays in place here so it
                // can be turned back on. One VStack with explicit dividers is a single form row, so
                // the grouped form (macOS 26) keeps every platform inside one rounded card instead
                // of leaving the last row outside it.
                VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(themeManager.surfaces.orderedPlatforms.enumerated()), id: \.element.id) { index, platform in
                    if index > 0 {
                        Divider()
                    }
                    let snap = usageCoordinator.snapshot(for: platform)
                    let isChecking = checkingPlatforms.contains(platform)
                    let isGrokPending = isGrokBotAuthPending(platform)
                    let isAgyPending = (platform == .antigravity && usageCoordinator.isAgyConnectInProgress)
                    let isEnabled = themeManager.surfaces.isPlatformEnabled(platform)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            PlatformIconView(platform: platform, size: 20)
                                .opacity(isEnabled ? 1 : 0.55)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(platform.fullName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                    .opacity(isEnabled ? 1 : 0.55)
                                Text(
                                    isEnabled
                                        ? snap.settingsStatusText(moduleEnabled: usageOn, language: themeManager.resolvedLanguage)
                                        : t("已隐藏（不刷新配额）", "Hidden (not polling)")
                                )
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if !isEnabled {
                                // Switched off: no Connect / Refresh / Disconnect until it is back on.
                                EmptyView()
                            } else if isGrokPending {
                                ProgressView()
                                    .controlSize(.small)
                                Text(t("等待浏览器授权…", "Waiting for browser…"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Button(t("取消", "Cancel")) {
                                    usageCoordinator.cancelGrokBotAuth()
                                }
                                .controlSize(.small)
                            } else if isAgyPending {
                                ProgressView()
                                    .controlSize(.small)
                                Text(t("等待终端登录…", "Waiting for sign-in…"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Button(t("取消", "Cancel")) {
                                    usageCoordinator.cancelAntigravityConnect()
                                }
                                .controlSize(.small)
                            } else {
                                if usageOn && (isChecking || snap.state.isLoading) {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                // Every connected platform can be disconnected.
                                if snap.state.isConnected {
                                    Button(t("断开", "Disconnect")) {
                                        disconnectPlatform(platform)
                                    }
                                    .controlSize(.small)
                                }
                                Button(snap.state.settingsButtonTitle(language: themeManager.resolvedLanguage)) {
                                    handlePlatformButton(platform)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(isChecking || snap.state.isLoading)
                            }
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { themeManager.surfaces.isPlatformEnabled(platform) },
                                    set: { themeManager.surfaces.setPlatformEnabled($0, for: platform) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            // The last enabled platform stays on.
                            .disabled(!themeManager.surfaces.canDisablePlatform(platform) && isEnabled)
                            .help(t("在专注岛与菜单栏显示并刷新此平台", "Show and poll this platform"))
                            .accessibilityLabel(t("启用 \(platform.fullName)", "Enable \(platform.fullName)"))
                        }
                        if usageOn, isEnabled, !snap.state.isConnected, let hint = platformActionHint[platform] {
                            let hintText: String = switch hint {
                            case .claudeNotSignedIn:
                                t(
                                    "未检测到本机 Claude Code 登录。请在终端运行 claude 完成登录后再点「连接」。",
                                    "No local Claude Code sign-in found. Run claude in Terminal to sign in, then click Connect."
                                )
                            case .agyNotInstalled:
                                t(
                                    "本机未找到 agy 命令。请先安装 Antigravity / agy CLI，或在运行 Antigravity 后重试。",
                                    "agy CLI not found on this Mac. Install Antigravity (agy CLI) or open Antigravity first."
                                )
                            case .chatgptNotSignedIn:
                                t(
                                    "未检测到本机 ChatGPT / Codex 登录（~/.codex/auth.json）。请在 ChatGPT 应用登录后再点「连接」。",
                                    "No local ChatGPT / Codex sign-in found (~/.codex/auth.json). Sign in to the ChatGPT app, then click Connect."
                                )
                            }
                            Label(hintText, systemImage: "info.circle")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 28)
                        }
                        if platform == .claude, usageOn, isEnabled {
                            ClaudeWebBackupRow(
                                usageCoordinator: usageCoordinator,
                                language: themeManager.resolvedLanguage,
                                appearance: themeManager.theme.appearance
                            )
                            ClaudeBridgeSetupRow(language: themeManager.resolvedLanguage)
                        }
                    }
                    .padding(.vertical, 6)
                }
                }
            } header: {
                Text(t("平台连接", "Platform Connections"))
            } footer: {
                footnote(t(
                    "关闭某个平台后，它会从专注岛与菜单栏隐藏，并停止刷新配额。AI 用量监控开启时至少保留一个平台。",
                    "Turning a platform off hides it from the island and menu bar and stops polling it. At least one platform stays on while AI Usage Monitor is on."
                ))
            }
            .disabled(!usageOn)

            Section(t("刷新", "Refresh")) {
                Picker(t("自动刷新间隔", "Refresh Interval"), selection: $themeManager.surfaces.usageRefreshIntervalSeconds) {
                    ForEach(refreshIntervalOptions, id: \.self) { seconds in
                        Text(refreshIntervalLabel(seconds)).tag(seconds)
                    }
                }
            }
            .disabled(!usageOn)

            Section {
                Picker(t("用量显示", "Show Usage As"), selection: $themeManager.surfaces.usageDisplayMode) {
                    ForEach(UsageDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.displayName(language: themeManager.resolvedLanguage)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(t("显示方式", "Display"))
            } footer: {
                footnote(
                    themeManager.surfaces.usageDisplayMode == .remaining
                        ? t(
                            "所有界面显示剩余配额：数字与进度条随配额消耗而减少，如「剩余 89%」。",
                            "Every surface shows what is left: numbers and bars go down as quota is used, e.g. “89% left”."
                        )
                        : t(
                            "所有界面显示已用配额：数字与进度条随配额消耗而增加。",
                            "Every surface shows what is used: numbers and bars go up as quota is used."
                        )
                )
            }
            .disabled(!usageOn)

            Section {
                // Same single-row layout as Platform Connections: the platforms, their dividers and
                // the reset button all sit inside one rounded card.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(themeManager.surfaces.enabledOrderedPlatforms.enumerated()), id: \.element.id) { index, platform in
                        if index > 0 {
                            Divider()
                        }
                        let current = themeManager.surfaces.thresholds(for: platform)
                        // Shown and typed in the display mode (remaining: `≤ 25%` for 75% used);
                        // stored as used %, so switching modes never changes a threshold.
                        let mode = themeManager.surfaces.usageDisplayMode
                        let shown = mode.displayedThresholds(current)
                        HStack(alignment: .center, spacing: 10) {
                            PlatformIconView(platform: platform, size: 15)
                            Text(platform.displayName)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            ThresholdPercentField(
                                label: t("黄", "Warn") + " " + mode.thresholdComparisonSymbol,
                                tint: .orange,
                                value: shown.warning,
                                range: mode.warningThresholdInputRange
                            ) { newWarn in
                                let existing = themeManager.surfaces.thresholds(for: platform)
                                themeManager.surfaces.setThresholds(
                                    UsageAlertThresholds(warningPercent: mode.usedPercent(forDisplayedPercent: newWarn), criticalPercent: existing.criticalPercent),
                                    for: platform
                                )
                            }
                            ThresholdPercentField(
                                label: t("红", "Crit") + " " + mode.thresholdComparisonSymbol,
                                tint: .red,
                                value: shown.critical,
                                range: mode.criticalThresholdInputRange
                            ) { newCrit in
                                let existing = themeManager.surfaces.thresholds(for: platform)
                                themeManager.surfaces.setThresholds(
                                    UsageAlertThresholds(warningPercent: existing.warningPercent, criticalPercent: mode.usedPercent(forDisplayedPercent: newCrit)),
                                    for: platform
                                )
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    Divider()
                    HStack {
                        Spacer()
                        let defaults = themeManager.surfaces.usageDisplayMode.displayedThresholds(.default)
                        Button(t("恢复默认", "Reset Defaults") + " (\(defaults.warning)% / \(defaults.critical)%)") {
                            themeManager.surfaces.customAlertThresholds.removeAll()
                        }
                        .controlSize(.small)
                        .disabled(themeManager.surfaces.customAlertThresholds.isEmpty)
                    }
                    .padding(.vertical, 6)
                }
            } header: {
                Text(t("警戒阈值与菜单栏红点", "Alert Thresholds"))
            } footer: {
                if themeManager.surfaces.usageDisplayMode == .remaining {
                    footnote(t(
                        "按剩余比例填写：剩余配额降到黄色阈值或以下时变黄，降到红色阈值或以下时变红。任一已连接平台达到阈值时，菜单栏角标与卡片会同步变色。",
                        "Entered as remaining %: a platform turns yellow when what is left drops to the Warn value or below, and red at the Crit value or below. When any connected platform crosses one, both its card and the menu bar badge alert."
                    ))
                } else {
                    footnote(t(
                        "任一已连接平台达到黄色或红色阈值时，菜单栏角标与卡片会同步变色。",
                        "When any connected platform crosses its warning or critical threshold, both its card and the menu bar badge alert."
                    ))
                }
            }
            .disabled(!usageOn)

            Section(t("连接说明", "How Each Platform Connects")) {
                VStack(alignment: .leading, spacing: 5) {
                    footnote(t(
                        "• Claude：自动读取本机 Claude Code 的 Keychain 凭据。",
                        "• Claude: Reads local Claude Code credentials from Keychain."
                    ))
                    footnote(t(
                        "• Antigravity：自动探测本地运行中的 Antigravity 或 agy CLI。",
                        "• Antigravity: Detects a running Antigravity app or the local agy CLI."
                    ))
                    footnote(t(
                        "• Gemini：通过内置安全窗口登录一次 gemini.google.com/usage。",
                        "• Gemini: Signs in once to gemini.google.com/usage in the built-in window."
                    ))
                    footnote(t(
                        "• ChatGPT：只读检测本机 ~/.codex/auth.json 凭据并查询官方 5h / 7d 配额。",
                        "• ChatGPT: Reads local ~/.codex/auth.json credentials (read-only) and queries the official 5h / 7d quota."
                    ))
                    footnote(t(
                        "• Muse：通过内置安全窗口登录一次 muse.ai，读取 Settings › General 中的周配额。",
                        "• Muse: Signs in once to muse.ai in the built-in window and reads the weekly quota in Settings › General."
                    ))
                    footnote(t(
                        "• Grok Bot：通过浏览器 PKCE OAuth 登录，凭据保存在系统钥匙串。",
                        "• Grok Bot: Signs in via browser PKCE OAuth and stores tokens in Keychain."
                    ))
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ThresholdPercentField: View {
    let label: String
    let tint: Color
    let value: Int
    let range: ClosedRange<Int>
    let onCommit: (Int) -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(label: String, tint: Color, value: Int, range: ClosedRange<Int>, onCommit: @escaping (Int) -> Void) {
        self.label = label
        self.tint = tint
        self.value = value
        self.range = range
        self.onCommit = onCommit
        _text = State(initialValue: "\(value)")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
                .fixedSize()
            HStack(alignment: .center, spacing: 2) {
                TextField("", text: $text)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 26)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    .onChange(of: isFocused) { _, focused in
                        if !focused { commit() }
                    }
                    .onChange(of: value) { _, newValue in
                        if !isFocused { text = "\(newValue)" }
                    }
                    .onAppear { text = "\(value)" }
                Text("%")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor : Color.primary.opacity(0.18),
                        lineWidth: isFocused ? 1.5 : 0.75
                    )
            )
        }
    }

    private func commit() {
        let digits = text.filter(\.isNumber)
        guard let parsed = Int(digits) else {
            text = "\(value)"
            return
        }
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        text = "\(clamped)"
        onCommit(clamped)
    }
}
