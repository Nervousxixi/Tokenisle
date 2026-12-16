import SwiftUI
import ServiceManagement
import TokenisleCore

// MARK: - 1. General

/// The last Launch at Login state macOS reported. A page is rebuilt each time its tab is opened,
/// so the toggle starts from this instead of asking `backgroundtaskmanagementd` synchronously;
/// the real state is then read off the main thread and applied when it arrives.
@MainActor
private enum LaunchAtLoginCache {
    static var isEnabled = false
    static var issue: SettingsView.LaunchAtLoginIssue?
}

/// Its own view so power-source and hotkey-status publishes re-render this page only.
struct GeneralSettingsPage: View, SettingsPageSupport {
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var powerMonitor: PowerMonitor
    @ObservedObject var hotkeyStatus: HotkeyRegistrationStatus
    @ObservedObject var updateChecker: UpdateChecker
    var onShowGuide: () -> Void
    var onOpenUpdate: (UpdateInfo) -> Void

    @State private var launchAtLogin: Bool
    @State private var launchAtLoginIssue: SettingsView.LaunchAtLoginIssue?
    /// Set while the toggle is moved back to the real state, so that move is not applied again.
    @State private var isSyncingLaunchAtLogin = false
    /// Which shortcut button is recording; at most one, none while global shortcuts are off.
    @State private var hotkeyRecorder = HotkeyRecorderState()
    @State private var isCheckingUpdates = false
    @State private var updateStatusNote: String?

    init(
        themeManager: ThemeManager,
        powerMonitor: PowerMonitor,
        hotkeyStatus: HotkeyRegistrationStatus,
        updateChecker: UpdateChecker,
        onShowGuide: @escaping () -> Void,
        onOpenUpdate: @escaping (UpdateInfo) -> Void = { _ in }
    ) {
        self.themeManager = themeManager
        self.powerMonitor = powerMonitor
        self.hotkeyStatus = hotkeyStatus
        self.updateChecker = updateChecker
        self.onShowGuide = onShowGuide
        self.onOpenUpdate = onOpenUpdate
        _launchAtLogin = State(initialValue: LaunchAtLoginCache.isEnabled)
        _launchAtLoginIssue = State(initialValue: LaunchAtLoginCache.issue)
    }

    /// Shown only when that shortcut did not register (taken elsewhere, or same as the other one).
    @ViewBuilder
    private func hotkeyProblemLine(_ action: HotkeyAction) -> some View {
        if themeManager.surfaces.enableGlobalHotkeys, let problem = hotkeyStatus.problems[action] {
            Label(problem.text(english: en), systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    /// Registers / unregisters, then shows what macOS actually did: a failure used to be swallowed
    /// and the switch stayed on although nothing was registered. The XPC calls run off the main
    /// thread.
    private func applyLaunchAtLogin(_ enabled: Bool) {
        guard !isSyncingLaunchAtLogin else {
            isSyncingLaunchAtLogin = false
            return
        }
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (status: SMAppService.Status, failed: Bool) in
                var failed = false
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    failed = true
                }
                return (SMAppService.mainApp.status, failed)
            }.value
            applyLaunchAtLoginStatus(result.status, afterFailure: result.failed)
        }
    }

    /// Reads the status on a background thread; switching to General never waits on the XPC call.
    private func refreshLaunchAtLoginState() async {
        let status = await Task.detached(priority: .userInitiated) {
            SMAppService.mainApp.status
        }.value
        applyLaunchAtLoginStatus(status)
    }

    private func applyLaunchAtLoginStatus(_ status: SMAppService.Status, afterFailure failed: Bool = false) {
        let actual = (status == .enabled)
        let issue: SettingsView.LaunchAtLoginIssue?
        if status == .requiresApproval {
            issue = .needsApproval
        } else if failed {
            issue = .failed
        } else {
            issue = nil
        }
        LaunchAtLoginCache.isEnabled = actual
        LaunchAtLoginCache.issue = issue
        if launchAtLoginIssue != issue {
            launchAtLoginIssue = issue
        }
        if launchAtLogin != actual {
            isSyncingLaunchAtLogin = true
            launchAtLogin = actual
        }
    }

    /// Style, side, position and strip width of the docked edge panel. The side and position are
    /// the same values dragging the panel writes, so either way of moving it shows here.
    @ViewBuilder
    private var floatingHUDControls: some View {
        let lang = themeManager.resolvedLanguage

        Picker(t("浮窗样式", "Panel Style"), selection: $themeManager.surfaces.floatingHUDStyle) {
            ForEach(EdgeHUDStyle.allCases, id: \.self) { style in
                Text(style.displayName(language: lang)).tag(style)
            }
        }

        Text(t(
            "直接拖动侧边栏即可上下调整位置，向内拉脱可切换到屏幕另一侧。",
            "Drag the sidebar directly up/down to reposition, or pull inward to switch screen edges."
        ))
        .font(.caption)
        .foregroundStyle(.secondary)

        if themeManager.surfaces.floatingHUDStyle == .minimalStrip {
            HStack(spacing: 10) {
                Text(t("呼吸条宽度", "Strip Width"))
                Slider(
                    value: $themeManager.surfaces.floatingHUDStripWidth,
                    in: SurfaceSettings.floatingHUDStripWidthRange,
                    step: 1
                )
                .labelsHidden()
                Text("\(Int(themeManager.surfaces.effectiveFloatingHUDStripWidth.rounded())) pt")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
        }

        if themeManager.surfaces.floatingHUDStyle.isSideDock {
            Toggle(
                t("鼠标离开时自动收进屏幕边缘", "Auto-Hide When Not Hovered"),
                isOn: $themeManager.surfaces.sideDockAutoHide
            )
            .help(t(
                "收起后只留一条细条，鼠标碰到细条即滑出。",
                "Tucked away, it leaves a thin strip. Touch the strip to slide the dock back out."
            ))

            if themeManager.surfaces.sideDockAutoHide {
                tuckedStripControls
            }
        }
    }

    /// The tucked dock's strip: style, color, thickness, length, opacity, with a live preview.
    @ViewBuilder
    private var tuckedStripControls: some View {
        let lang = themeManager.resolvedLanguage

        Picker(t("收起后的样子", "Tucked Look"), selection: $themeManager.surfaces.tuckedStripStyle) {
            ForEach(TuckedStripStyle.allCases, id: \.self) { style in
                Text(style.displayName(language: lang)).tag(style)
            }
        }

        Picker(t("细条颜色", "Strip Color"), selection: $themeManager.surfaces.tuckedStripColor) {
            ForEach(TuckedStripColor.allCases, id: \.self) { source in
                Text(source.displayName(language: lang)).tag(source)
            }
        }
        if themeManager.surfaces.tuckedStripColor == .custom {
            InlineColorPicker(
                title: t("自选颜色", "Custom"),
                color: $themeManager.surfaces.tuckedStripCustomColor,
                language: lang
            )
        }

        Picker(t("细条警示", "Alerts on the Strip"), selection: $themeManager.surfaces.tuckedStripAlerts) {
            ForEach(TuckedStripAlerts.allCases, id: \.self) { mode in
                Text(mode.displayName(language: lang)).tag(mode)
            }
        }
        .help(t(
            "配额快用完时，细条要不要变成橙色或红色。停靠栏本身一律会显示警示。",
            "Whether the strip turns orange or red as usage runs low. The dock itself always shows alerts."
        ))

        Picker(t("粗细", "Thickness"), selection: $themeManager.surfaces.tuckedStripSize) {
            ForEach(TuckedStripSize.allCases, id: \.self) { size in
                Text(size.displayName(language: lang)).tag(size)
            }
        }
        .pickerStyle(.segmented)

        Picker(t("长度", "Length"), selection: $themeManager.surfaces.tuckedStripLength) {
            ForEach(TuckedStripLength.allCases, id: \.self) { length in
                Text(length.displayName(language: lang)).tag(length)
            }
        }
        .pickerStyle(.segmented)

        HStack(spacing: 10) {
            Text(t("不透明度", "Opacity"))
            Slider(value: $themeManager.surfaces.tuckedStripOpacity, in: SurfaceSettings.tuckedStripOpacityRange)
                .labelsHidden()
            Text("\(Int((themeManager.surfaces.effectiveTuckedStripOpacity * 100).rounded()))%")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }

        TuckedStripPreview(
            look: TuckedStripLook(themeManager.surfaces),
            platformCount: themeManager.surfaces.sideDockPlatforms.count,
            accent: themeManager.activePalette.accent.color,
            isLeftSide: themeManager.surfaces.floatingHUDEdgeSide == .left,
            language: lang
        )
    }

    var body: some View {
        Form {
            Section(t("电源与节能模式", "Power & Eco Mode")) {
                Picker(t("运行策略", "Power Policy"), selection: $themeManager.surfaces.powerMode) {
                    ForEach(PowerModePreference.allCases, id: \.self) { mode in
                        Text(mode.displayName(language: themeManager.resolvedLanguage)).tag(mode)
                    }
                }
                let isEco = PowerMonitor.effectiveIsEco(
                    preference: themeManager.surfaces.powerMode,
                    source: powerMonitor.source,
                    isLowPowerMode: powerMonitor.isLowPowerMode
                )
                HStack(spacing: 6) {
                    Image(systemName: powerMonitor.source == .acPower ? "bolt.fill" : "battery.75")
                        .foregroundStyle(isEco ? .green : .accentColor)
                    Text(powerMonitor.source.displayName(language: themeManager.resolvedLanguage))
                        .font(.caption)
                    Spacer()
                    Text(isEco
                         ? t("当前：节能模式 (媒体检测 2.5s)", "Active: Eco (2.5s media poll)")
                         : t("当前：高性能 (媒体检测 1s)", "Active: Performance (1s media poll)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(t("语言", "Language")) {
                Picker(t("界面语言", "App Language"), selection: $themeManager.surfaces.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(language.displayName(language: themeManager.resolvedLanguage)).tag(language)
                    }
                }
                .pickerStyle(.menu)
            }

            Section {
                Toggle(t("学习计时器", "Study Timer"), isOn: Binding(
                    get: { themeManager.surfaces.showTimerModule },
                    set: { on in
                        themeManager.surfaces = themeManager.surfaces.settingTimerModule(on)
                    }
                ))
                Toggle(t("AI 用量监控", "AI Usage Monitor"), isOn: Binding(
                    get: { themeManager.surfaces.showUsageModule },
                    set: { on in
                        themeManager.surfaces = themeManager.surfaces.settingUsageModule(on)
                    }
                ))
            } header: {
                Text(t("功能模块", "Modules"))
            } footer: {
                footnote(t("至少保留一个。", "At least one module must remain enabled."))
            }

            Section {
                Toggle(t("菜单栏图标", "Menu Bar Icon"), isOn: $themeManager.surfaces.showMenuBar)
                Toggle(t("专注岛", "Tokenisle"), isOn: $themeManager.surfaces.showDynamicIsland)
                Toggle(isOn: $themeManager.surfaces.showFloatingHUD) {
                    titled(t("屏幕边缘磁吸浮窗", "Screen-Edge Panel"), .floatingEdgeHUD)
                }
                if themeManager.surfaces.showFloatingHUD {
                    floatingHUDControls
                }
                Toggle(
                    t("贴边空闲时完全隐身（隐藏呼吸条）", "Hide Edge Strip When Idle"),
                    isOn: $themeManager.surfaces.floatingHUDInvisibleEdge
                )
                .disabled(!themeManager.surfaces.floatingHUDInvisibleEdgeControlEnabled)
            } header: {
                Text(t("桌面入口", "Entry Points"))
            } footer: {
                if themeManager.surfaces.showFloatingHUD && !themeManager.surfaces.showTimerModule {
                    footnote(t(
                        "仅开启 AI 用量时，边缘浮窗保持可见以免找不到入口。",
                        "In AI Usage Only mode, the edge strip stays visible so you never lose access."
                    ))
                } else if themeManager.surfaces.showFloatingHUD && themeManager.surfaces.enabledEntryCount <= 1 {
                    footnote(t(
                        "仅剩唯一入口时会自动禁用闲置隐身，避免找不到 App。",
                        "Hidden-when-idle is disabled while only one entry point remains."
                    ))
                } else {
                    footnote(t(
                        "任选，至少保留一个；全部关闭时会自动保留菜单栏。",
                        "Choose at least one. If all are turned off, the Menu Bar icon stays enabled."
                    ))
                }
            }

            Section(t("全局快捷键", "Global Shortcuts")) {
                Toggle(
                    t("启用全局快捷键（在任何 app 里都有效）", "Enable Global Shortcuts"),
                    isOn: $themeManager.surfaces.enableGlobalHotkeys
                )
                .onChange(of: themeManager.surfaces.enableGlobalHotkeys) { _, enabled in
                    // The rows below turn disabled, so a recording button could not be clicked
                    // to cancel and would keep swallowing every key press.
                    hotkeyRecorder.sync(globalShortcutsEnabled: enabled)
                }
                HStack {
                    Text(t("开始 / 暂停", "Start / Pause"))
                    Spacer()
                    HotkeyRecorderButton(
                        action: .toggleTimer,
                        binding: $themeManager.surfaces.hotkeyToggleTimer,
                        recorder: $hotkeyRecorder,
                        isEnglish: en
                    )
                }
                .disabled(!themeManager.surfaces.enableGlobalHotkeys || !themeManager.surfaces.showTimerModule)
                hotkeyProblemLine(.toggleTimer)
                HStack {
                    Text(t("打开 / 收起专注岛", "Show / Hide Tokenisle"))
                    Spacer()
                    HotkeyRecorderButton(
                        action: .toggleIsland,
                        binding: $themeManager.surfaces.hotkeyToggleIsland,
                        recorder: $hotkeyRecorder,
                        isEnglish: en
                    )
                }
                .disabled(!themeManager.surfaces.enableGlobalHotkeys || !themeManager.surfaces.showDynamicIsland)
                hotkeyProblemLine(.toggleIsland)
                HStack {
                    Text(t("全屏专注模式", "Full-Screen Focus"))
                    Spacer()
                    HotkeyRecorderButton(
                        action: .toggleStandby,
                        binding: $themeManager.surfaces.hotkeyToggleStandby,
                        recorder: $hotkeyRecorder,
                        isEnglish: en
                    )
                }
                .disabled(!themeManager.surfaces.enableGlobalHotkeys || !themeManager.surfaces.showTimerModule)
                hotkeyProblemLine(.toggleStandby)
                HStack {
                    Text(t("点按钮后按下新的组合键，Esc 取消。", "Click a button, then press a new shortcut. Press Esc to cancel."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(t("恢复默认", "Reset Defaults")) {
                        themeManager.surfaces.hotkeyToggleTimer = .defaultToggleTimer
                        themeManager.surfaces.hotkeyToggleIsland = .defaultToggleIsland
                        themeManager.surfaces.hotkeyToggleStandby = .defaultToggleStandby
                    }
                    .controlSize(.small)
                }
            }

            Section(t("系统", "System")) {
                Toggle(t("开机自动启动", "Launch at Login"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        applyLaunchAtLogin(enabled)
                    }
                    // The window is reused; pick up changes made in System Settings meanwhile.
                    .task { await refreshLaunchAtLoginState() }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        Task { await refreshLaunchAtLoginState() }
                    }
                if let issue = launchAtLoginIssue {
                    HStack {
                        Text(issue == .needsApproval
                             ? t("需要在「系统设置 › 通用 › 登录项」里允许 Tokenisle。", "Allow Tokenisle in System Settings › General › Login Items.")
                             : t("系统没有接受开机启动设置（例如 App 不在「应用程序」文件夹）。", "Couldn’t enable Launch at Login (make sure Tokenisle is in the Applications folder)."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(t("打开登录项设置", "Open Login Items")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                        .controlSize(.small)
                    }
                }
                Toggle(t("自动检查更新", "Automatically check for updates"), isOn: $themeManager.surfaces.autoCheckForUpdates)
                Text(t("启动时检查，之后最多每天一次，只向 GitHub 询问最新版本，不发送任何个人信息。", "Asks GitHub for a newer version at launch and at most once a day. Nothing about you is sent."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("软件更新（当前 v\(updateChecker.currentVersion)）", "Software Update (v\(updateChecker.currentVersion))"))
                        if let note = updateStatusNote {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let available = updateChecker.available {
                        Button(t("立即更新至 v\(available.version)…", "Update to v\(available.version)…")) {
                            onOpenUpdate(available)
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button(isCheckingUpdates ? t("检查中…", "Checking…") : t("检查更新…", "Check for Updates…")) {
                            guard !isCheckingUpdates else { return }
                            isCheckingUpdates = true
                            updateStatusNote = nil
                            Task { @MainActor in
                                let result = await updateChecker.checkNow()
                                isCheckingUpdates = false
                                switch result {
                                case .updateAvailable(let info):
                                    updateStatusNote = nil
                                    onOpenUpdate(info)
                                case .upToDate:
                                    updateStatusNote = t("已是最新版本。", "You’re up to date.")
                                case .failed:
                                    updateStatusNote = t("暂时无法检查更新，请稍后再试。", "Couldn’t check for updates.")
                                }
                            }
                        }
                        .controlSize(.small)
                        .disabled(isCheckingUpdates)
                    }
                }
                HStack {
                    Text(t("新手引导", "Welcome Guide"))
                    Spacer()
                    Button(t("重新查看…", "Show Guide…")) { onShowGuide() }
                        .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }
}
