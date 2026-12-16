import AppKit
import SwiftUI
import TokenisleCore
import Combine

/// Composition root: creates the shared stores and the three desktop entry points (menu bar,
/// island, edge panel), keeps usage polling and global hotkeys in sync with the settings, and owns
/// the auxiliary windows (settings, history, onboarding, Gemini and Muse sign-in).
@MainActor
final class AppCoordinator {
    let timerStore = TimerStore()
    let themeManager = ThemeManager(saveDebounceSeconds: 0.20)
    let usageCoordinator = UsageCoordinator(claudeBridgeLegacyURL: ClaudeStatusLineBridge.legacyDefaultURL(), lastGoodURL: UsageCoordinator.defaultLastGoodURL(), claudeDefaults: .standard)
    let tokenLedgerStore = TokenLedgerStore()
    let mediaMonitor = SystemMediaMonitor()
    let powerMonitor = PowerMonitor()
    let updateChecker = UpdateChecker()
    let appUpdater = AppUpdater()
    /// The coffee cup and "keep awake during focus": one display-sleep assertion at most.
    let keepAwake = KeepAwakeController()
    private var keepAwakeObserver: AnyCancellable?
    private var updateTimer: Timer?

    private var menuBarController: MenuBarController?
    private var dynamicIslandController: DynamicIslandPanelController?
    private var floatingHUDController: FloatingHUDController?
    private var focusStandbyController: FocusStandbyWindowController?

    private var settingsWindow: NSWindow?
    private var updateWindow: NSWindow?
    private let settingsNav = SettingsNavigationModel()
    private var onboardingWindow: NSWindow?
    private var onboardingCloseObserver: NSObjectProtocol?
    private let hotkeys = GlobalHotkeyManager()
    let hotkeyStatus = HotkeyRegistrationStatus()
    private var hotkeySettingObserver: Any?
    private var themeAppearanceObserver: Any?
    private var powerObservers = Set<AnyCancellable>()
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var appliedHotkeyConfig: HotkeyConfigSignature?
    private lazy var geminiSignInController = GeminiSignInWindowController()
    private var isGeminiSignInCreated = false
    private lazy var museSignInController = MuseSignInWindowController()
    private var isMuseSignInCreated = false
    /// The refresh interval the usage coordinator is currently running with.
    private var appliedUsageRefreshInterval: Int?

    func start() {
        menuBarController = MenuBarController(
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            mediaMonitor: mediaMonitor,
            updateChecker: updateChecker,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onConnectPlatform: { [weak self] platform in self?.connectPlatform(platform) },
            onOpenHistory: { [weak self] in self?.openHistory() },
            onToggleFullScreenFocus: { [weak self] in self?.toggleFullScreenFocus() },
            onOpenUpdate: { [weak self] info in self?.presentUpdateWindow(for: info) }
        )
        startUpdateChecks()

        dynamicIslandController = DynamicIslandPanelController(
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            mediaMonitor: mediaMonitor,
            keepAwake: keepAwake,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onConnectPlatform: { [weak self] platform in self?.connectPlatform(platform) },
            onOpenHistory: { [weak self] in self?.openHistory() },
            onToggleFullScreenFocus: { [weak self] in self?.toggleFullScreenFocus() }
        )

        floatingHUDController = FloatingHUDController(
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onConnectPlatform: { [weak self] platform in self?.connectPlatform(platform) },
            onOpenHistory: { [weak self] in self?.openHistory() },
            onToggleFullScreenFocus: { [weak self] in self?.toggleFullScreenFocus() }
        )

        focusStandbyController = FocusStandbyWindowController(
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            keepAwake: keepAwake,
            onWillPresent: { [weak self] in
                self?.dynamicIslandController?.collapse()
                self?.mediaMonitor.setSuspended(true)
            },
            onDidDismiss: { [weak self] in
                self?.mediaMonitor.setSuspended(false)
            }
        )

        // Nothing is fetched (no keychain read, no hidden web page, no `ps`) while the AI usage
        // module is off; turning it back on resumes at once.
        syncUsagePolling(themeManager.surfaces)

        startKeepAwakeSync()
        runLaunchArgumentHooks()
        syncGlobalHotkeys(themeManager.surfaces)
        mediaMonitor.slotOverride = themeManager.surfaces.islandSlotOverride
        mediaMonitor.enhancedLiveActivityEnabled = themeManager.surfaces.effectiveEnhancedLiveActivityDetection
        syncMediaMonitor(themeManager.surfaces)
        syncPowerMode(themeManager.surfaces)
        applyLanguage(language: themeManager.resolvedLanguage)
        hotkeySettingObserver = themeManager.$surfaces
            .sink { [weak self] surfaces in
                guard let self else { return }
                self.syncGlobalHotkeys(surfaces)
                if self.mediaMonitor.slotOverride != surfaces.islandSlotOverride {
                    self.mediaMonitor.slotOverride = surfaces.islandSlotOverride
                }
                let enhanced = surfaces.effectiveEnhancedLiveActivityDetection
                if self.mediaMonitor.enhancedLiveActivityEnabled != enhanced {
                    self.mediaMonitor.enhancedLiveActivityEnabled = enhanced
                }
                self.syncMediaMonitor(surfaces)
                self.syncPowerMode(surfaces)
                // `$surfaces` publishes before the property changes, so read the new value here.
                self.applyLanguage(language: surfaces.language.effectiveLanguage)
                self.syncUsagePolling(surfaces)
            }
        powerMonitor.$source
            .combineLatest(powerMonitor.$isLowPowerMode)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                self.syncPowerMode(self.themeManager.surfaces)
            }
            .store(in: &powerObservers)
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.timerStore.handleSystemWillSleep()
                self?.usageCoordinator.handleSystemWillSleep()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.usageCoordinator.handleSystemDidWake()
                self?.mediaMonitor.invalidatePixelMonitorCache()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncMediaMonitor(self.themeManager.surfaces)
            }
        }
        themeAppearanceObserver = themeManager.$theme
            .map(\.appearance)
            .removeDuplicates()
            .sink { [weak self] appearance in
                guard let self else { return }
                // `$theme` publishes before the property changes, so use the delivered value.
                self.applyWindowAppearance(appearance)
                if self.isGeminiSignInCreated {
                    self.geminiSignInController.appearancePreference = appearance
                }
                if self.isMuseSignInCreated {
                    self.museSignInController.appearancePreference = appearance
                }
            }

        if !themeManager.surfaces.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.presentOnboarding()
            }
        }
    }

    /// Title bars follow the in-app Light / Dark choice like their SwiftUI content does; otherwise
    /// a light-mode Mac shows a white title bar over a dark Settings page (and the reverse).
    private func applyWindowAppearance(_ appearance: AppearancePreference) {
        let nsAppearance = appearance.nsAppearance
        for window in [settingsWindow, onboardingWindow] {
            window?.appearance = nsAppearance
        }
    }

    /// App is quitting: pause/save in-progress timer, stop child processes and system-wide hooks.
    /// Update check at launch, then re-evaluated hourly; the 24 h throttle lives in UpdateChecker.
    private func startUpdateChecks() {
        let run: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            Task { await self.updateChecker.checkIfDue(enabled: self.themeManager.surfaces.autoCheckForUpdates) }
        }
        run()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { run() }
        }
    }

    /// The setting and the timer decide the automatic part; `KeepAwakeController` does the rest.
    /// `@Published` delivers the new value before the property changes, so use what arrives.
    private func startKeepAwakeSync() {
        keepAwakeObserver = timerStore.$settings.map(\.keepAwakeDuringFocus).removeDuplicates()
            .combineLatest(timerStore.$mode, timerStore.$phase, timerStore.$isRunning)
            .map { auto, mode, phase, running in
                (auto, KeepAwakePolicy.isFocusRunning(mode: mode, phase: phase, isRunning: running))
            }
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] auto, focusRunning in
                self?.keepAwake.update(autoDuringFocus: auto, focusRunning: focusRunning)
            }
    }

    func shutdown() {
        updateTimer?.invalidate()
        updateTimer = nil
        keepAwakeObserver?.cancel()
        keepAwakeObserver = nil
        keepAwake.shutdown()
        focusStandbyController?.dismiss(immediate: true)
        timerStore.prepareForTermination()
        // Settings saves are debounced onto a background queue; write anything still pending now.
        themeManager.flushPendingSaves()
        powerMonitor.shutdown()
        mediaMonitor.shutdown()
        hotkeys.unregisterAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func syncMediaMonitor(_ surfaces: SurfaceSettings) {
        let screen = DynamicIslandGeometry.preferredScreen()
        let geometry = screen.map { DynamicIslandGeometry(screen: $0) }
        let presentationStyle = surfaces.effectivePresentationStyle(
            detectedStyle: geometry?.presentationStyle ?? .floatingPill
        )
        let hasCutout = geometry?.hasHardwareCutout ?? false
        let shouldRunHelper = SystemMediaMonitor.shouldRunNowPlayingHelper(
            showDynamicIsland: surfaces.showDynamicIsland,
            presentationStyle: presentationStyle,
            slotOverride: surfaces.islandSlotOverride,
            hasHardwareCutout: hasCutout
        )
        mediaMonitor.setNowPlayingHelperEnabled(shouldRunHelper)
    }

    private func syncPowerMode(_ surfaces: SurfaceSettings) {
        let isEco = PowerMonitor.effectiveIsEco(
            preference: surfaces.powerMode,
            source: powerMonitor.source,
            isLowPowerMode: powerMonitor.isLowPowerMode
        )
        mediaMonitor.setPollInterval(
            PowerMonitor.mediaPollInterval(isEco: isEco),
            tolerance: PowerMonitor.mediaPollTolerance(isEco: isEco)
        )
    }

    private func syncUsagePolling(_ surfaces: SurfaceSettings) {
        let interval = surfaces.usageRefreshIntervalSeconds
        // First, so polling never starts (or continues) with a platform that is switched off.
        usageCoordinator.setEnabledPlatforms(Set(surfaces.enabledOrderedPlatforms))
        // Also before polling: a platform the user disconnected by hand never has its local
        // credentials read, not even by the first refresh.
        usageCoordinator.setDisconnectedPlatforms(Set(AIPlatform.allCases.filter { surfaces.isPlatformDisconnected($0) }))
        if surfaces.showUsageModule {
            if !usageCoordinator.isActive || appliedUsageRefreshInterval != interval {
                appliedUsageRefreshInterval = interval
                usageCoordinator.startPeriodicRefresh(intervalSeconds: interval)
            }
        } else if usageCoordinator.isActive {
            appliedUsageRefreshInterval = nil
            usageCoordinator.stopPeriodicRefresh()
        }
    }

    private func syncGlobalHotkeys(_ surfaces: SurfaceSettings) {
        let signature = HotkeyConfigSignature(
            enabled: surfaces.enableGlobalHotkeys,
            timerModuleEnabled: surfaces.showTimerModule,
            islandEnabled: surfaces.showDynamicIsland,
            toggleTimer: surfaces.hotkeyToggleTimer,
            toggleIsland: surfaces.hotkeyToggleIsland,
            toggleStandby: surfaces.hotkeyToggleStandby
        )
        guard signature != appliedHotkeyConfig else { return }
        appliedHotkeyConfig = signature

        let plan = HotkeyBinding.registrationPlan(
            enabled: surfaces.enableGlobalHotkeys,
            timerModuleEnabled: surfaces.showTimerModule,
            islandEnabled: surfaces.showDynamicIsland,
            toggleTimer: surfaces.hotkeyToggleTimer,
            toggleIsland: surfaces.hotkeyToggleIsland,
            toggleStandby: surfaces.hotkeyToggleStandby
        )
        guard !plan.register.isEmpty else {
            hotkeys.unregisterAll()
            hotkeyStatus.update([:])
            return
        }
        let bindings: [(keyCode: Int, modifiers: Int, action: () -> Void)] = plan.register.map { action, binding in
            switch action {
            case .toggleTimer:
                return (binding.keyCode, binding.modifiers, { [weak self] in self?.dynamicIslandController?.quickTogglePlayPause() })
            case .toggleIsland:
                return (binding.keyCode, binding.modifiers, { [weak self] in self?.dynamicIslandController?.toggleCard() })
            case .toggleStandby:
                return (binding.keyCode, binding.modifiers, { [weak self] in self?.toggleFullScreenFocus() })
            }
        }
        let accepted = hotkeys.register(bindings)
        // Registration failures used to be dropped silently; Settings now says which one is not active.
        var problems: [HotkeyAction: HotkeyProblem] = [:]
        for (index, entry) in plan.register.enumerated() where index < accepted.count && !accepted[index] {
            problems[entry.0] = .unavailable
        }
        for action in plan.duplicates {
            problems[action] = .duplicate
        }
        hotkeyStatus.update(problems)
    }

    // MARK: - Language

    private static func onboardingWindowTitle(language: ResolvedLanguage) -> String {
        L10n.t("欢迎使用 Tokenisle", "Welcome to Tokenisle", language: language)
    }

    /// SwiftUI content follows `themeManager` by itself; AppKit window titles and the system
    /// notification text are pushed from here. The Settings window title is the active page's
    /// name, owned by SwiftUI's `.navigationTitle`, so it is not set here.
    private func applyLanguage(language: ResolvedLanguage) {
        timerStore.preferredLanguage = language
        onboardingWindow?.title = Self.onboardingWindowTitle(language: language)
        if isGeminiSignInCreated {
            geminiSignInController.language = language
        }
        if isMuseSignInCreated {
            museSignInController.language = language
        }
    }

    func presentOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(themeManager: themeManager) { [weak self] in
                self?.onboardingWindow?.close()
            }
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 400),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = Self.onboardingWindowTitle(language: themeManager.resolvedLanguage)
            win.appearance = themeManager.theme.appearance.nsAppearance
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: view)
            onboardingWindow = win
            if let oldObserver = onboardingCloseObserver {
                NotificationCenter.default.removeObserver(oldObserver)
            }
            onboardingCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: win,
                queue: .main
            ) { [weak self, weak win] _ in
                // Synchronous and scoped to the window that closed: "Show Guide" closes the old
                // window and opens a new one in the same turn, and a deferred Task here used to
                // clear the new window and its observer.
                MainActor.assumeIsolated {
                    guard let self, let win, self.onboardingWindow === win else { return }
                    if !self.themeManager.surfaces.hasCompletedOnboarding {
                        self.themeManager.surfaces.hasCompletedOnboarding = true
                    }
                    if let obs = self.onboardingCloseObserver {
                        NotificationCenter.default.removeObserver(obs)
                        self.onboardingCloseObserver = nil
                    }
                    self.onboardingWindow = nil
                }
            }
        }
        onboardingWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Developer launch arguments for checking island states without clicking through the UI (DEBUG builds only).
    private func runLaunchArgumentHooks() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--preview-completion") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.timerStore.triggerPreviewCompletionAlert()
            }
        }
        if args.contains("--compact-island") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.dynamicIslandController?.showCompact()
            }
        }
        if args.contains("--expand-island") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.dynamicIslandController?.expand()
            }
        }
        #endif
    }

    func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(
                timerStore: timerStore,
                themeManager: themeManager,
                usageCoordinator: usageCoordinator,
                tokenLedgerStore: tokenLedgerStore,
                powerMonitor: powerMonitor,
                hotkeyStatus: hotkeyStatus,
                updateChecker: updateChecker,
                nav: settingsNav,
                onConnectPlatform: { [weak self] p in self?.connectPlatform(p) },
                onShowGuide: { [weak self] in
                    // A fresh window each time so the guide starts from its first page.
                    self?.onboardingWindow?.close()
                    self?.onboardingWindow = nil
                    self?.presentOnboarding()
                },
                onOpenUpdate: { [weak self] info in self?.presentUpdateWindow(for: info) }
            )
            // A hosting controller (not a bare hosting view) lets SwiftUI's `NavigationSplitView`
            // put its `.toolbar` and `.navigationTitle` into the window's unified title bar.
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.toolbarStyle = .unified
            win.titleVisibility = .visible
            win.titlebarAppearsTransparent = false
            win.appearance = themeManager.theme.appearance.nsAppearance
            win.setContentSize(NSSize(width: 680, height: 540))
            win.minSize = CGSize(width: 640, height: 480)
            win.contentMinSize = CGSize(width: 640, height: 480)
            win.center()
            win.isReleasedWhenClosed = false
            settingsWindow = win
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openHistory() {
        settingsNav.openStudyHistoryFromOutside()
        openSettings()
    }

    func toggleFullScreenFocus() {
        focusStandbyController?.toggle()
    }

    func presentUpdateWindow(for info: UpdateInfo) {
        if !appUpdater.state.isBusy {
            appUpdater.reset()
        }
        let view = AppUpdateSheetView(
            info: info,
            currentVersion: updateChecker.currentVersion,
            updater: appUpdater,
            themeManager: themeManager,
            onClose: { [weak self] in
                self?.updateWindow?.close()
            },
            onWillTerminate: { [weak self] in
                self?.prepareForUpdateRelaunch()
            }
        )
        if let win = updateWindow {
            win.contentViewController = NSHostingController(rootView: view)
            win.appearance = themeManager.theme.appearance.nsAppearance
            win.makeKeyAndOrderFront(nil)
        } else {
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.title = L10n.t("软件更新", "Software Update", language: themeManager.resolvedLanguage)
            win.styleMask = [.titled, .closable]
            win.appearance = themeManager.theme.appearance.nsAppearance
            win.setContentSize(NSSize(width: 460, height: 380))
            win.center()
            win.isReleasedWhenClosed = false
            updateWindow = win
            win.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func prepareForUpdateRelaunch() {
        focusStandbyController?.dismiss(immediate: true)
        mediaMonitor.shutdown()
        hotkeys.unregisterAll()
    }

    func connectPlatform(_ platform: AIPlatform) {
        // Disconnected by hand in Settings: Connect clears the flag, and the coordinator reads the
        // local credentials again at once (it shows "loading" and fetches).
        if themeManager.surfaces.isPlatformDisconnected(platform) {
            themeManager.surfaces.setPlatformDisconnected(false, for: platform)
            // The `$surfaces` observer normally applies this already; a second call with the same
            // set does nothing.
            syncUsagePolling(themeManager.surfaces)
            return
        }
        // A platform in an error state (network, HTTP 5xx…) is fetched again; only a missing
        // sign-in opens a sign-in window, terminal or browser.
        if usageCoordinator.action(for: platform) == .refresh {
            Task { await usageCoordinator.refresh(platform) }
            return
        }
        switch platform {
        case .gemini:
            isGeminiSignInCreated = true
            geminiSignInController.language = themeManager.resolvedLanguage
            geminiSignInController.appearancePreference = themeManager.theme.appearance
            geminiSignInController.present { [weak self] captured in
                Task {
                    if let captured {
                        self?.usageCoordinator.applyCapturedSnapshot(captured)
                    } else {
                        await self?.usageCoordinator.refresh(.gemini)
                    }
                }
            }
        case .muse:
            isMuseSignInCreated = true
            museSignInController.language = themeManager.resolvedLanguage
            museSignInController.appearancePreference = themeManager.theme.appearance
            museSignInController.present { [weak self] captured in
                Task {
                    if let captured {
                        self?.usageCoordinator.applyCapturedSnapshot(captured)
                    } else {
                        await self?.usageCoordinator.refresh(.muse)
                    }
                }
            }
        case .antigravity:
            let english = themeManager.isEnglish
            Task { await usageCoordinator.connectAntigravity(english: english) }
        case .grokBot:
            Task { _ = await usageCoordinator.connectGrokBot() }
        case .chatgpt:
            // Nothing is signed in from here (~/.codex/auth.json is only ever read): open the
            // ChatGPT app, or its usage page in the browser when the app is not installed.
            let appPath = ChatGPTUsageProvider.chatGPTAppPaths.first { FileManager.default.fileExists(atPath: $0) }
            if let appPath {
                NSWorkspace.shared.open(URL(fileURLWithPath: appPath))
            } else if let url = URL(string: "https://chatgpt.com/codex/settings/usage") {
                NSWorkspace.shared.open(url)
            }
        case .claude:
            Task { await usageCoordinator.refresh(.claude) }
        }
    }
}
