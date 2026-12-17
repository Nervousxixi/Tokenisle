import AppKit
import SwiftUI
import Combine
import TokenisleCore

/// The menu bar entry point: a status item whose left click opens the dashboard popover and whose
/// right click opens a context menu. The icon gets a small alert dot when usage crosses a threshold.
@MainActor
final class MenuBarController: NSObject {
    private let timerStore: TimerStore
    private let themeManager: ThemeManager
    private let usageCoordinator: UsageCoordinator
    private let mediaMonitor: SystemMediaMonitor
    private let updateChecker: UpdateChecker
    private let onOpenSettings: () -> Void
    private let onConnectPlatform: (AIPlatform) -> Void
    private let onOpenHistory: () -> Void
    private let onToggleFullScreenFocus: () -> Void
    private let onOpenUpdate: (UpdateInfo) -> Void

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()

    init(
        timerStore: TimerStore,
        themeManager: ThemeManager,
        usageCoordinator: UsageCoordinator,
        mediaMonitor: SystemMediaMonitor,
        updateChecker: UpdateChecker,
        onOpenSettings: @escaping () -> Void,
        onConnectPlatform: @escaping (AIPlatform) -> Void,
        onOpenHistory: @escaping () -> Void = {},
        onToggleFullScreenFocus: @escaping () -> Void = {},
        onOpenUpdate: @escaping (UpdateInfo) -> Void = { _ in }
    ) {
        self.timerStore = timerStore
        self.themeManager = themeManager
        self.usageCoordinator = usageCoordinator
        self.mediaMonitor = mediaMonitor
        self.updateChecker = updateChecker
        self.onOpenSettings = onOpenSettings
        self.onConnectPlatform = onConnectPlatform
        self.onOpenHistory = onOpenHistory
        self.onToggleFullScreenFocus = onToggleFullScreenFocus
        self.onOpenUpdate = onOpenUpdate
        super.init()
        setupBindings()
        updateVisibility()
    }

    private func setupBindings() {
        // The status icon only reflects Claude's alert level (and whether AI usage is on at all), so
        // it is redrawn when that changes, not four times a second while the timer runs. The values
        // delivered by the publishers are used directly: `@Published` emits before the property is
        // stored, so reading `themeManager.surfaces` / `usageCoordinator.snapshots` here would only
        // be right because `receive(on:)` happens to defer the sink.
        Publishers.CombineLatest(
            usageCoordinator.$snapshots,
            // Includes the enabled platforms, so switching one off or on re-evaluates the icon at
            // once instead of waiting for the next snapshot.
            themeManager.$surfaces.map { ($0.showUsageModule, $0.customAlertThresholds, $0.enabledOrderedPlatforms) }
        )
        .map { snapshots, config in
            let alerts = config.2.map { platform -> AlertLevel in
                let snap = snapshots[platform] ?? AIUsageSnapshot(platform: platform, state: .loading)
                let thresholds = config.1[platform.rawValue] ?? .default
                return snap.alertLevel(using: thresholds)
            }
            return AlertLevel.effectiveMenuBarAlert(showUsageModule: config.0, platformAlerts: alerts)
        }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] alert in
            self?.renderStatusButton(effectiveAlert: alert)
        }
        .store(in: &cancellables)

        // Hover text of the status icon: the busiest platform, as used % or remaining % following
        // Settings › AI Usage. Recomputed only when the text itself changes.
        Publishers.CombineLatest(usageCoordinator.$snapshots, themeManager.$surfaces)
            .map { snapshots, surfaces in
                Self.usageToolTip(snapshots: snapshots, surfaces: surfaces)
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] text in
                guard let self else { return }
                self.usageToolTip = text
                self.statusItem?.button?.toolTip = text
            }
            .store(in: &cancellables)

        themeManager.$surfaces
            .map(\.showMenuBar)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] show in
                self?.updateVisibility(show: show)
            }
            .store(in: &cancellables)

        // The popover frame and arrow follow the in-app Light / Dark choice, like its content.
        themeManager.$theme
            .map(\.appearance)
            .removeDuplicates()
            .sink { [weak self] appearance in
                self?.popover?.appearance = appearance.nsAppearance
            }
            .store(in: &cancellables)
    }

    private var usageToolTip = "Tokenisle"

    /// `Tokenisle` alone while AI usage is off or nothing is connected; otherwise the connected
    /// platform closest to running out, e.g. `Tokenisle — Claude 89% left`.
    nonisolated static func usageToolTip(
        snapshots: [AIPlatform: AIUsageSnapshot],
        surfaces: SurfaceSettings
    ) -> String {
        let name = "Tokenisle"
        guard surfaces.showUsageModule else { return name }
        let enabled = surfaces.enabledOrderedPlatforms
        guard let headline = UsageHeadline.top(from: enabled.compactMap { snapshots[$0] }, order: enabled) else {
            return name
        }
        let percent = headline.formattedPercent(
            mode: surfaces.usageDisplayMode,
            language: surfaces.language.effectiveLanguage,
            verbose: true
        )
        return "\(name) — \(headline.platform.displayName) \(percent)"
    }

    /// Alert level of the placeholder Claude snapshot `UsageCoordinator.snapshot(for:)` returns
    /// before the first load.
    private static let placeholderClaudeAlert = AIUsageSnapshot(platform: .claude, state: .loading).alertLevel

    private func currentEffectiveAlert() -> AlertLevel {
        let surfaces = themeManager.surfaces
        let alerts = surfaces.enabledOrderedPlatforms.map { platform in
            usageCoordinator.snapshot(for: platform).alertLevel(using: surfaces.thresholds(for: platform))
        }
        return AlertLevel.effectiveMenuBarAlert(
            showUsageModule: surfaces.showUsageModule,
            platformAlerts: alerts
        )
    }

    func updateVisibility(show: Bool? = nil) {
        if show ?? themeManager.surfaces.showMenuBar {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.target = self
                item.button?.action = #selector(handleStatusClick(_:))
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                statusItem = item
            }
            renderStatusButton(effectiveAlert: currentEffectiveAlert())
        } else {
            popover?.performClose(nil)
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    private func renderStatusButton(effectiveAlert: AlertLevel) {
        guard let button = statusItem?.button else { return }

        button.image = Self.makeMenuBarIcon(effectiveAlert: effectiveAlert)
        button.title = ""
        button.toolTip = usageToolTip
    }

    /// The app's own monochrome mark (P1): a Dynamic Island capsule with a bold progress arc on its
    /// right half, plus a small corner dot when usage crosses a threshold.
    ///
    /// Without an alert it is a template image, tinted by the menu bar. With one, the dot needs
    /// its own color, so the image is not a template and the mark's color is picked at draw time
    /// from `NSAppearance.currentDrawing()`: white on a dark menu bar, charcoal on a light one.
    private static func makeMenuBarIcon(effectiveAlert: AlertLevel) -> NSImage {
        let isAlert = effectiveAlert != .normal
        let img = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            let fgColor: NSColor
            if isAlert {
                let isDarkBar = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                fgColor = isDarkBar ? .white : NSColor(white: 0.0, alpha: 0.85)
            } else {
                fgColor = .black
            }

            // Outer capsule track.
            let track = NSBezierPath(
                roundedRect: NSRect(x: 1.5, y: 4.0, width: 15.0, height: 10.0),
                xRadius: 5.0,
                yRadius: 5.0
            )
            track.lineWidth = 1.15
            fgColor.withAlphaComponent(0.32).setStroke()
            track.stroke()

            // Bold progress arc over the right half of the track.
            let arc = NSBezierPath()
            arc.move(to: NSPoint(x: 9.0, y: 14.0))
            arc.appendArc(
                withCenter: NSPoint(x: 11.5, y: 9.0),
                radius: 5.0,
                startAngle: 90,
                endAngle: -90,
                clockwise: true
            )
            arc.line(to: NSPoint(x: 9.0, y: 4.0))
            arc.lineWidth = 1.85
            arc.lineCapStyle = .round
            fgColor.setStroke()
            arc.stroke()

            // Solid inner Dynamic Island pill.
            fgColor.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 4.6, y: 6.7, width: 8.8, height: 4.6),
                xRadius: 2.3,
                yRadius: 2.3
            ).fill()

            if isAlert {
                let dotColor: NSColor = (effectiveAlert == .critical) ? .systemRed : .systemOrange
                dotColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: 14.8, y: 12.6, width: 4.6, height: 4.6)).fill()
            }
            return true
        }
        img.isTemplate = !isAlert
        img.accessibilityDescription = "Tokenisle"
        return img
    }

    @objc private func handleStatusClick(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
            return
        }
        togglePopover(sender)
    }

    private func showContextMenu() {
        guard let item = statusItem, let button = item.button else { return }
        popover?.performClose(nil)
        let lang = themeManager.resolvedLanguage
        func t(_ zh: String, _ english: String) -> String { L10n.t(zh, english, language: lang) }

        let surfaces = themeManager.surfaces
        let menu = NSMenu()
        if let update = updateChecker.available {
            let item = menu.addItem(
                withTitle: t("有新版本 v\(update.version)", "Update available: v\(update.version)"),
                action: #selector(menuOpenUpdatePage),
                keyEquivalent: ""
            )
            item.target = self
            item.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: t("打开主面板", "Open Dashboard"), action: #selector(menuOpenPopover), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: surfaces.showTimerModule ? t("全屏沉浸专注模式", "Full-Screen Focus Mode") : t("全屏 AI 用量看板", "Full-Screen AI Quota Board"), action: #selector(menuOpenFullScreenFocus), keyEquivalent: "")
            .target = self
        if surfaces.menuBarShowsUsageRefresh {
            menu.addItem(withTitle: t("刷新全部 AI 配额", "Refresh AI Usage"), action: #selector(menuRefreshAll), keyEquivalent: "r")
                .target = self
        }

        if surfaces.menuBarShowsIslandPosition(detectedStyle: DynamicIslandGeometry.detectedPresentationStyle()) {
            let slotMenuItem = NSMenuItem(title: t("专注岛位置模式", "Tokenisle Position"), action: nil, keyEquivalent: "")
            let slotSubmenu = NSMenu()
            for mode in IslandSlotOverride.allCases {
                let sub = NSMenuItem(title: mode.displayName(language: lang), action: #selector(menuSelectSlotOverride(_:)), keyEquivalent: "")
                sub.representedObject = mode.rawValue
                sub.state = (mediaMonitor.slotOverride == mode) ? .on : .off
                sub.target = self
                slotSubmenu.addItem(sub)
            }
            slotMenuItem.submenu = slotSubmenu
            menu.addItem(slotMenuItem)
        }

        menu.addItem(withTitle: t("设置...", "Settings…"), action: #selector(menuOpenSettings), keyEquivalent: ",")
            .target = self
        menu.addItem(withTitle: t("检查更新…", "Check for Updates…"), action: #selector(menuCheckForUpdates), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: t("退出 Tokenisle", "Quit Tokenisle"), action: #selector(menuQuitApp), keyEquivalent: "q")
            .target = self

        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    @objc private func menuOpenUpdatePage() {
        guard let update = updateChecker.available else { return }
        onOpenUpdate(update)
    }

    @objc private func menuCheckForUpdates() {
        Task { @MainActor in
            let lang = themeManager.resolvedLanguage
            func t(_ zh: String, _ english: String) -> String { L10n.t(zh, english, language: lang) }
            let result = await updateChecker.checkNow()
            let alert = NSAlert()
            switch result {
            case .updateAvailable(let info):
                onOpenUpdate(info)
                return
            case .upToDate:
                alert.messageText = t("已是最新版本。", "You’re up to date.")
                alert.informativeText = "Tokenisle v\(updateChecker.currentVersion)"
            case .failed:
                alert.messageText = t("暂时无法检查更新，请稍后再试。", "Couldn’t check for updates. Try again later.")
            }
            alert.addButton(withTitle: t("好", "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func menuOpenPopover() {
        togglePopover(nil)
    }

    @objc private func menuOpenFullScreenFocus() {
        onToggleFullScreenFocus()
    }

    @objc private func menuRefreshAll() {
        Task { await usageCoordinator.refreshAll() }
    }

    @objc private func menuSelectSlotOverride(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = IslandSlotOverride(rawValue: raw) {
            // Through the saved settings, like the Settings window does: AppCoordinator forwards it
            // to the monitor. Setting only the monitor was lost on relaunch and reverted by the next
            // change to any other setting.
            themeManager.surfaces.islandSlotOverride = mode
        }
    }

    @objc private func menuOpenSettings() {
        onOpenSettings()
    }

    @objc private func menuQuitApp() {
        NSApp.terminate(nil)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        if let pop = popover, pop.isShown {
            pop.performClose(sender)
            return
        }
        guard let button = statusItem?.button else { return }

        let pop = popover ?? {
            let p = NSPopover()
            p.behavior = .transient
            p.animates = true
            self.popover = p
            return p
        }()
        pop.appearance = themeManager.theme.appearance.nsAppearance

        let rootView = MainDashboardView(
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            style: .liquidGlass,
            isPinned: false,
            showPinButton: false,
            onOpenSettings: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onOpenSettings()
            },
            onConnectPlatform: onConnectPlatform,
            onOpenHistory: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onOpenHistory()
            },
            onOpenFullScreenFocus: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onToggleFullScreenFocus()
            }
        )
        pop.contentViewController = NSHostingController(rootView: rootView)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}
