import AppKit
import SwiftUI
import Combine
import TokenisleCore

/// Owns the windows that make up the top-of-screen island.
///
/// Window stack (all borderless, non-activating, on every Space, allowed over full-screen apps):
/// - `panel`: a fixed 520×780 transparent canvas pinned to the top centre of the screen that draws
///   the island and its cards in SwiftUI. While collapsed it ignores the mouse entirely, so it never
///   blocks the menu bar or windows underneath.
/// - `collapsedHitPanel`: a tiny invisible panel sized exactly to the collapsed pill / side bubble.
///   It always accepts events, so the very first click or touchscreen tap lands without the panel
///   having to become key or wait for `mouseMoved`. Its level follows the slot (see
///   `DynamicIslandGeometry.collapsedHitLayerOffset`).
/// - `dismissBackdropPanels`: full-screen, nearly transparent panels placed under an open card on
///   every screen; any click outside the card collapses it.
///
/// Window levels are expressed relative to `NSWindow.Level.mainMenu` (24):
/// 25 = beside a system island (below the system's island layer 26, so its expanded card wins),
/// 27 = our own open cards and the centre slot (above layer 26, so touches over the cutout reach us).
///
/// The class is split across files by concern:
/// - this file: stored state, window setup, state binding, geometry and hit-rect sync;
/// - `+Input`: pointer / touch / hover handling and the dismissal monitors;
/// - `+Transitions`: compact card, full dashboard, collapse, completion card, quick toggle;
/// - `+ContextMenu`: the right-click / long-press menu.
/// Stored properties are `internal` (not `private`) only so those extensions can reach them.
@MainActor
final class DynamicIslandPanelController: NSObject {
    let timerStore: TimerStore
    let themeManager: ThemeManager
    let usageCoordinator: UsageCoordinator
    let mediaMonitor: SystemMediaMonitor
    let keepAwake: KeepAwakeController
    let onOpenSettings: () -> Void
    let onConnectPlatform: (AIPlatform) -> Void
    let onOpenHistory: () -> Void
    let onToggleFullScreenFocus: () -> Void

    let islandVM = DynamicIslandViewModel()
    var panel: NonActivatingPanel?
    var collapsedHitPanel: NonActivatingPanel?
    var dismissBackdropPanels: [NonActivatingPanel] = []

    var hoverExpandWorkItem: DispatchWorkItem?
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?
    var strayClickMonitorGlobal: Any?
    var clickOutsideMonitor: Any?
    var cardKeyMonitor: Any?
    var cardScrollMonitor: Any?
    var swipeUpAccumulated: CGFloat = 0
    var completionDismissWorkItem: DispatchWorkItem?
    var cardUnmountWorkItem: DispatchWorkItem?
    /// A press on the collapsed island that has not been released yet: release = open the card,
    /// hold = context menu (the touch-screen stand-in for a right-click).
    var pendingPressWorkItem: DispatchWorkItem?
    var pressReleaseMonitorGlobal: Any?
    var pressReleaseMonitorLocal: Any?
    var cardOutsideClickMonitorLocal: Any?
    private var resignKeyObserver: NSObjectProtocol?
    private var workspaceActivateObserver: NSObjectProtocol?
    private var appResignActiveObserver: NSObjectProtocol?
    static let longPressSeconds: TimeInterval = 0.5

    /// Where the event itself happened. A finger on the screen does not move the pointer, so
    /// `NSEvent.mouseLocation` is wrong for touches.
    nonisolated static func screenPoint(of event: NSEvent) -> CGPoint {
        if let cg = event.cgEvent, let primary = NSScreen.screens.first {
            let p = cg.location
            return CGPoint(x: p.x, y: primary.frame.height - p.y)
        }
        return NSEvent.mouseLocation
    }

    var lastCollapsedAt: Date = .distantPast
    var lastMenuClosedAt: Date = .distantPast
    /// When hover-to-expand last closed a card by itself; a hover-enter right after it is ignored
    /// so the closing animation cannot re-trigger an open.
    var lastHoverCollapsedAt: Date = .distantPast

    var lastExpandedAt: Date = .distantPast
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var screenResyncWorkItem: DispatchWorkItem?
    /// Pointer moves arrive far faster than they need handling; one update is queued at a time and
    /// reads the pointer position when it runs.
    var passThroughUpdateQueued = false
    /// Frame of the island's screen as of the last geometry sync; lets the pointer monitor reject
    /// moves far from the top edge without asking `NSScreen` on every event.
    var cachedPreferredScreenFrame: CGRect = .zero
    var lastMousePassThroughAt: Date = .distantPast
    private var cancellables = Set<AnyCancellable>()

    private let fixedCanvasSize = DynamicIslandGeometry.fixedCanvasSize

    /// System MenuBarAgent draws the system islands at layer 26 above the menu bar (layer 24).
    /// Collapsed we sit between the two, so an expanded system card covers us and takes its own
    /// clicks. Our own cards go above it.
    private let collapsedWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    let cardWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    /// `TOKENISLE_YIELD_ABOVE_SYSTEM=1`: real-machine A/B switch for the yield bubble's level on a
    /// pill-cutout display (see `IslandWindowLevelPolicy`).
    let yieldBubbleAboveSystem = IslandWindowLevelPolicy.yieldBubbleAboveSystem(
        environment: ProcessInfo.processInfo.environment
    )
    /// Levels of the collapsed canvas and hit panel for the current screen type and slot
    /// (`IslandWindowLevelPolicy`, shared with the tests). A classic notch draws above the
    /// system's layer-26 window in every slot, the yield bubble included.
    func collapsedLevels(menuBarVisible: Bool? = nil) -> IslandCollapsedLevels {
        IslandWindowLevelPolicy.collapsedLevels(
            presentationStyle: islandVM.presentationStyle,
            slotMode: islandVM.slotMode,
            slotOverride: mediaMonitor.slotOverride,
            yieldBubbleAboveSystem: yieldBubbleAboveSystem,
            menuBarVisible: menuBarVisible ?? mediaMonitor.menuBarVisible
        )
    }
    var currentCollapsedLevels: IslandCollapsedLevels {
        collapsedLevels()
    }
    var currentCollapsedVisualLevel: NSWindow.Level {
        NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + currentCollapsedLevels.canvasOffset)
    }
    static let systemIslandOwnerName = "MenuBarAgent"
    static let completionAutoDismissSeconds: TimeInterval = 20

    init(
        timerStore: TimerStore,
        themeManager: ThemeManager,
        usageCoordinator: UsageCoordinator,
        mediaMonitor: SystemMediaMonitor,
        keepAwake: KeepAwakeController,
        onOpenSettings: @escaping () -> Void,
        onConnectPlatform: @escaping (AIPlatform) -> Void,
        onOpenHistory: @escaping () -> Void = {},
        onToggleFullScreenFocus: @escaping () -> Void = {}
    ) {
        self.timerStore = timerStore
        self.themeManager = themeManager
        self.usageCoordinator = usageCoordinator
        self.mediaMonitor = mediaMonitor
        self.keepAwake = keepAwake
        self.onOpenSettings = onOpenSettings
        self.onConnectPlatform = onConnectPlatform
        self.onOpenHistory = onOpenHistory
        self.onToggleFullScreenFocus = onToggleFullScreenFocus
        super.init()

        setupFixedCanvasPanel()
        bindState()
        installMouseMonitors()
        syncGeometryAndVisibility()
    }

    deinit {
        let backdrops = dismissBackdropPanels
        if !backdrops.isEmpty {
            Task { @MainActor in
                for p in backdrops { p.orderOut(nil) }
            }
        }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        if let workspaceActivateObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivateObserver) }
        if let appResignActiveObserver { NotificationCenter.default.removeObserver(appResignActiveObserver) }
        cardUnmountWorkItem?.cancel()
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let strayClickMonitorGlobal { NSEvent.removeMonitor(strayClickMonitorGlobal) }
        if let pressReleaseMonitorGlobal { NSEvent.removeMonitor(pressReleaseMonitorGlobal) }
        if let pressReleaseMonitorLocal { NSEvent.removeMonitor(pressReleaseMonitorLocal) }
        if let cardOutsideClickMonitorLocal { NSEvent.removeMonitor(cardOutsideClickMonitorLocal) }
        if let clickOutsideMonitor { NSEvent.removeMonitor(clickOutsideMonitor) }
        if let cardKeyMonitor { NSEvent.removeMonitor(cardKeyMonitor) }
        if let cardScrollMonitor { NSEvent.removeMonitor(cardScrollMonitor) }
    }

    private func setupFixedCanvasPanel() {
        if mediaMonitor.notchDiagnosticsOn {
            islandVM.onIslandFrameChange = { [weak self] frame in
                self?.logIslandFrame(frame)
            }
        }
        let p = NonActivatingPanel(
            contentRect: NSRect(origin: .zero, size: fixedCanvasSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.level = currentCollapsedVisualLevel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isMovableByWindowBackground = false
        p.ignoresMouseEvents = true

        let rootContainer = PassThroughIslandView(frame: NSRect(origin: .zero, size: fixedCanvasSize))
        rootContainer.autoresizingMask = [.width, .height]
        rootContainer.activeHitRectProvider = { [weak self] in
            self?.currentHitRectInPanel() ?? .zero
        }
        rootContainer.isCollapsedProvider = { [weak self] in
            self?.islandVM.state.isCard == false
        }
        rootContainer.onPrimaryClick = { [weak self] in
            self?.openPreferredCard()
        }
        rootContainer.onContextMenu = { [weak self] in
            self?.showContextMenu()
        }
        rootContainer.onQuickToggle = { [weak self] in
            self?.quickTogglePlayPause()
        }

        let content = DynamicIslandContentView(
            vm: islandVM,
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            keepAwake: keepAwake,
            onTapCollapsed: { [weak self] in self?.expand() },
            onCollapse: { [weak self] in self?.collapse() },
            onDismissCompletion: { [weak self] in self?.timerStore.dismissCompletionInfo() },
            onOpenSettings: { [weak self] in
                self?.collapse()
                self?.onOpenSettings()
            },
            onConnectPlatform: onConnectPlatform,
            onOpenHistory: { [weak self] in
                self?.collapse()
                self?.onOpenHistory()
            },
            onOpenFullScreenFocus: { [weak self] in
                self?.onToggleFullScreenFocus()
            }
        )
        let host = FirstMouseHostingView(rootView: content)
        host.frame = rootContainer.bounds
        host.autoresizingMask = [.width, .height]
        rootContainer.addSubview(host)

        // The panel's content view (and its subview tree) is retained by the panel itself.
        p.contentView = rootContainer
        p.orderFrontRegardless()

        self.panel = p

        let hitPanel = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 133, height: 42),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        hitPanel.isOpaque = false
        hitPanel.backgroundColor = .clear
        hitPanel.hasShadow = false
        hitPanel.level = cardWindowLevel
        hitPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hitPanel.isMovableByWindowBackground = false
        hitPanel.ignoresMouseEvents = false

        let hitView = CollapsedHitView(frame: hitPanel.contentView?.bounds ?? .zero)
        hitView.autoresizingMask = [.width, .height]
        hitView.onPressDown = { [weak self] point, isOption in
            guard let self, !self.islandVM.state.isCard, self.themeManager.surfaces.showDynamicIsland else { return }
            if isOption {
                self.quickTogglePlayPause()
            } else {
                self.beginPress(at: point)
            }
        }
        hitView.onPressUp = { [weak self] point in
            self?.endPress(at: point)
        }
        hitView.onRightClick = { [weak self] point in
            guard let self, !self.islandVM.state.isCard, self.themeManager.surfaces.showDynamicIsland else { return }
            self.showContextMenu(at: point)
        }
        hitPanel.contentView = hitView
        self.collapsedHitPanel = hitPanel

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: p,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let isDismissible = (self.islandVM.state == .compact || self.islandVM.state == .expanded)
                guard isDismissible,
                      Date().timeIntervalSince(self.lastExpandedAt) >= OutsideDismissPolicy.openGraceSeconds,
                      !self.hasOpenAuxiliaryPopoverOrMenu() else {
                    return
                }
                self.collapse()
            }
        }

        workspaceActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let activated = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard activated?.processIdentifier != NSRunningApplication.current.processIdentifier else { return }
                let isDismissible = (self.islandVM.state == .compact || self.islandVM.state == .expanded)
                guard isDismissible,
                      Date().timeIntervalSince(self.lastExpandedAt) >= OutsideDismissPolicy.openGraceSeconds,
                      !self.hasOpenAuxiliaryPopoverOrMenu() else {
                    return
                }
                self.collapse()
            }
        }

        appResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let isDismissible = (self.islandVM.state == .compact || self.islandVM.state == .expanded)
                guard isDismissible,
                      Date().timeIntervalSince(self.lastExpandedAt) >= OutsideDismissPolicy.openGraceSeconds,
                      !self.hasOpenAuxiliaryPopoverOrMenu() else {
                    return
                }
                self.collapse()
            }
        }
    }

    private func bindState() {
        // The collapsed state only depends on whether a session is active (`desiredCollapsedState`).
        // `elapsedSeconds` changes four times a second while the timer runs; reacting to every
        // tick re-ordered the hit panel to the front four times a second for nothing. The island's
        // own SwiftUI content observes `timerStore` directly and is unaffected.
        Publishers.CombineLatest(timerStore.$isRunning, timerStore.$elapsedSeconds)
            .map { isRunning, elapsed in TimerStore.hasActiveSession(isRunning: isRunning, elapsedSeconds: elapsed) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if !self.islandVM.state.isCard {
                    let desired = self.desiredCollapsedState()
                    if self.islandVM.state != desired { self.islandVM.state = desired }
                    self.syncCollapsedHitPanel()
                }
            }
            .store(in: &cancellables)

        themeManager.$surfaces
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncGeometryAndVisibility()
            }
            .store(in: &cancellables)

        timerStore.$activeCompletionInfo
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] info in
                guard let self else { return }
                if info != nil {
                    self.presentCompletionAlert()
                } else if self.islandVM.state == .completionAlert {
                    self.collapse()
                }
            }
            .store(in: &cancellables)

        // No `receive(on:)`: the monitor publishes on the main actor, and a system notch activity
        // should move the island in the same run loop turn as its signal. `@Published` delivers
        // before the property changes, so the delivered value is used, not the property.
        mediaMonitor.$resolvedSlotMode
            .sink { [weak self] mode in
                self?.applySlotMode(mode)
            }
            .store(in: &cancellables)

        // A card opening from the yield bubble takes the base slot; a card collapsing while a
        // system notch activity is on screen goes to the yield bubble. Runs inside the caller's
        // card animation, so the slot change rides the same spring.
        islandVM.$state
            .map(\.isCard)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] isCard in
                guard let self else { return }
                self.applySlotMode(self.mediaMonitor.resolvedSlotMode, isCard: isCard)
            }
            .store(in: &cancellables)

        mediaMonitor.$slotOverride
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.islandVM.state.isCard else { return }
                self.panel?.level = self.currentCollapsedVisualLevel
                self.syncCollapsedHitPanel()
            }
            .store(in: &cancellables)

        // `@Published` fires in `willSet`, so pass the delivered `visible` value explicitly.
        mediaMonitor.$menuBarVisible
            .removeDuplicates()
            .sink { [weak self] visible in
                guard let self, !self.islandVM.state.isCard,
                      self.themeManager.surfaces.showDynamicIsland else { return }
                let levels = self.collapsedLevels(menuBarVisible: visible)
                self.panel?.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + levels.canvasOffset)
                self.panel?.orderFrontRegardless()
                self.syncCollapsedHitPanel(levelsOverride: levels)
            }
            .store(in: &cancellables)

        mediaMonitor.$yieldBubbleMeasuredRightEdge
            .removeDuplicates()
            .sink { [weak self] edge in
                guard let self else { return }
                let nextOffset = edge.map {
                    MenuBarAgentIslandAnalyzer.yieldBubbleOffsetX(
                        measuredRightEdge: $0,
                        presentationStyle: self.islandVM.presentationStyle
                    )
                }
                guard self.islandVM.yieldBubbleOffsetX != nextOffset else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                    self.islandVM.yieldBubbleOffsetX = nextOffset
                }
                self.syncCollapsedHitPanel()
            }
            .store(in: &cancellables)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenParametersChanged()
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.themeManager.surfaces.showDynamicIsland,
                      !self.islandVM.state.isCard else { return }
                self.panel?.orderFrontRegardless()
                self.syncCollapsedHitPanel()
            }
        }
    }

    /// Display plugged / unplugged or resolution changed. `NSScreen` values can still be settling
    /// when the notification arrives, so geometry is applied now and once more shortly after;
    /// otherwise the canvas, the collapsed hit panel or the dismiss backdrops can stay on the old
    /// layout until something else triggers a sync.
    private func handleScreenParametersChanged() {
        mediaMonitor.invalidatePixelMonitorCache()
        syncGeometryAndVisibility()
        screenResyncWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.syncGeometryAndVisibility()
        }
        screenResyncWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    /// The slot the island should use for a monitor slot: an open card keeps the slot without the
    /// notch-activity yield (it stays where it is; the user is using it) and the island moves to
    /// the yield bubble when the card collapses.
    func islandSlot(forMonitorSlot mode: IslandSlotMode, isCard: Bool) -> IslandSlotMode {
        (isCard && mode.isNotchYieldBubble) ? mediaMonitor.baseSlotMode : mode
    }

    /// Moves the island to `mode` (from the monitor) with the slot spring, and logs the moment
    /// for the notch diagnostics.
    func applySlotMode(_ monitorMode: IslandSlotMode, isCard: Bool? = nil) {
        let isCard = isCard ?? islandVM.state.isCard
        let target = islandSlot(forMonitorSlot: monitorMode, isCard: isCard)
        let previous = islandVM.slotMode
        guard previous != target else { return }
        if target.isNotchYieldBubble {
            // A hover about to open the card from the centre would open it under the system HUD.
            hoverExpandWorkItem?.cancel()
        }
        let logsYield = mediaMonitor.notchDiagnosticsOn && (previous.isNotchYieldBubble || target.isNotchYieldBubble)
        if logsYield { logPanelState(phase: "before") }
        withAnimation(.spring(duration: 0.50, bounce: 0.14)) {
            islandVM.slotMode = target
        }
        mediaMonitor.noteSlotApplied(from: previous, to: target)
        if !isCard {
            panel?.level = currentCollapsedVisualLevel
        }
        syncCollapsedHitPanel()
        updateMousePassThrough()
        if logsYield {
            logPanelState(phase: "after")
            mediaMonitor.logOwnWindows(label: "after-slot \(target.rawValue)")
            // Once the 0.5s spring has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.logPanelState(phase: "settled")
                self.mediaMonitor.logOwnWindows(label: "settled \(self.islandVM.slotMode.rawValue)")
            }
        }
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: the canvas and hit panel frames, levels and visibility.
    func logPanelState(phase: String) {
        guard mediaMonitor.notchDiagnosticsOn, let panel else { return }
        let hit = collapsedHitPanel
        let line = NotchYieldPolicy.panelStateLine(
            timestamp: NotchYieldPolicy.diagnosticTimestamp(Date()),
            phase: phase,
            slot: islandVM.slotMode,
            panelFrame: panel.frame,
            level: panel.level.rawValue,
            isVisible: panel.isVisible,
            alpha: Double(panel.alphaValue),
            screenFrame: panel.screen?.frame ?? cachedPreferredScreenFrame,
            hitFrame: hit?.frame,
            hitLevel: hit?.level.rawValue,
            hitVisible: hit?.isVisible ?? false
        )
        mediaMonitor.appendNotchDiagnostic(line)
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: where SwiftUI laid out the island (reported by the view
    /// whenever that frame changes).
    func logIslandFrame(_ canvasFrame: CGRect) {
        guard mediaMonitor.notchDiagnosticsOn else { return }
        let quartz = panel.map { p in
            NotchYieldPolicy.quartzFrame(
                ofCanvasRect: canvasFrame,
                panelFrame: p.frame,
                primaryScreenHeight: NSScreen.screens.first?.frame.height ?? p.frame.maxY
            )
        }
        let line = NotchYieldPolicy.islandFrameLine(
            timestamp: NotchYieldPolicy.diagnosticTimestamp(Date()),
            slot: islandVM.slotMode,
            state: "\(islandVM.state)",
            canvasFrame: canvasFrame,
            quartzFrame: quartz
        )
        mediaMonitor.appendNotchDiagnostic(line)
    }

    func desiredCollapsedState() -> IslandVisualState {
        guard themeManager.surfaces.showDynamicIsland else { return .hidden }
        // "Hide when idle" is about the timer; with the timer off or single entry point it stays visible.
        if themeManager.surfaces.effectiveHideIslandWhenIdle && !timerStore.hasActiveSession {
            return .hidden
        }
        return .collapsed
    }

    private func syncGeometryAndVisibility() {
        guard let panel else { return }
        let surfaces = themeManager.surfaces
        timerStore.islandPresentsCompletion = surfaces.showDynamicIsland && surfaces.expandIslandOnCompletion
        if !surfaces.showTimerModule && timerStore.isRunning {
            timerStore.pause()
        }
        // A completion card still up when the timer module, the island or the completion card
        // setting goes off is put away: it would offer "Start next phase" for a timer that is no
        // longer there, linger after being turned off, or stay pending with no island to show it.
        // The `$activeCompletionInfo` sink collapses a card that is still showing.
        if !surfaces.keepsCompletionCard && timerStore.activeCompletionInfo != nil {
            timerStore.dismissCompletionInfo()
        }
        let usageOnly = surfaces.isUsageOnly
        let leftWing = DynamicIslandGeometry.primaryLeftWing(usageOnly: usageOnly)
        let rightWing = DynamicIslandGeometry.primaryRightWing(usageOnly: usageOnly)
        if islandVM.usageOnly != usageOnly { islandVM.usageOnly = usageOnly }
        if islandVM.primaryLeftWing != leftWing { islandVM.primaryLeftWing = leftWing }
        if islandVM.primaryRightWing != rightWing { islandVM.primaryRightWing = rightWing }
        if !surfaces.showDynamicIsland {
            // Turned off while a card was open: drop the card and its dismissal monitors too, so no
            // click monitor outlives the island and the card does not reappear on re-enable.
            if islandVM.state.isCard {
                hoverExpandWorkItem?.cancel()
                completionDismissWorkItem?.cancel()
                cardUnmountWorkItem?.cancel()
                pendingPressWorkItem?.cancel()
                pendingPressWorkItem = nil
                removeClickOutsideMonitor()
                removeCardDismissMonitors()
                islandVM.state = .hidden
            }
            islandVM.mountExpandedCard = false
            islandVM.mountCompactCard = false
            collapsedHitPanel?.orderOut(nil)
            syncDismissBackdrop()
            panel.orderOut(nil)
            return
        }
        guard let screen = DynamicIslandGeometry.preferredScreen() else { return }
        cachedPreferredScreenFrame = screen.frame
        let geo = DynamicIslandGeometry(screen: screen)
        let presentationStyle = geo.effectivePresentationStyle(override: surfaces.hardwareStyleOverride)
        // Every `@Published` write below re-renders the whole island, equal value or not; this runs
        // on each settings change (language, hotkeys, …), so only real changes are written.
        if islandVM.presentationStyle != presentationStyle { islandVM.presentationStyle = presentationStyle }
        if islandVM.cutoutStyle != geo.cutoutStyle { islandVM.cutoutStyle = geo.cutoutStyle }
        if islandVM.cutoutWidth != geo.cutoutWidth { islandVM.cutoutWidth = geo.cutoutWidth }
        if islandVM.safeAreaTop != geo.safeAreaTop { islandVM.safeAreaTop = geo.safeAreaTop }
        let compactSize = DynamicIslandGeometry.compactCardSize(
            showTimer: surfaces.showTimerModule,
            showUsage: surfaces.showUsageModule,
            presentationStyle: presentationStyle,
            safeAreaTop: geo.safeAreaTop
        )
        if islandVM.compactSize != compactSize { islandVM.compactSize = compactSize }
        let completionSize = DynamicIslandGeometry.completionCardSize(
            presentationStyle: presentationStyle,
            safeAreaTop: geo.safeAreaTop
        )
        if islandVM.completionSize != completionSize { islandVM.completionSize = completionSize }
        let collapsedSize = geo.collapsedPrimarySize(presentationStyle: presentationStyle, usageOnly: usageOnly)
        if islandVM.collapsedSize != collapsedSize { islandVM.collapsedSize = collapsedSize }

        let canvasRect = geo.fixedCanvasRect(width: fixedCanvasSize.width, height: fixedCanvasSize.height, topMargin: 0)
        if panel.frame != canvasRect {
            panel.setFrame(canvasRect, display: true)
        }
        panel.orderFrontRegardless()

        if !islandVM.state.isCard {
            let desired = desiredCollapsedState()
            if islandVM.state != desired { islandVM.state = desired }
            panel.level = currentCollapsedVisualLevel
        }
        syncCollapsedHitPanel()
        syncDismissBackdrop()
        updateMousePassThrough()
    }

    func syncDismissBackdrop() {
        guard let panel,
              themeManager.surfaces.showDynamicIsland,
              DynamicIslandGeometry.shouldShowDismissBackdrop(for: islandVM.state) else {
            if !dismissBackdropPanels.isEmpty {
                for p in dismissBackdropPanels {
                    p.orderOut(nil)
                }
                dismissBackdropPanels.removeAll()
            }
            return
        }

        let screens = NSScreen.screens
        if dismissBackdropPanels.count != screens.count {
            for p in dismissBackdropPanels { p.orderOut(nil) }
            dismissBackdropPanels = screens.map { screen in
                let p = NonActivatingPanel(
                    contentRect: screen.frame,
                    styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                    backing: .buffered,
                    defer: false
                )
                p.isOpaque = false
                p.backgroundColor = .clear
                p.hasShadow = false
                p.level = cardWindowLevel
                p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                p.isMovableByWindowBackground = false
                p.ignoresMouseEvents = false

                let view = DismissBackdropView(frame: NSRect(origin: .zero, size: screen.frame.size))
                view.autoresizingMask = [.width, .height]
                view.onDismissTap = { [weak self] in
                    self?.handleBackdropDismissTap()
                }
                p.contentView = view
                return p
            }
        }

        for (index, screen) in screens.enumerated() {
            let backdrop = dismissBackdropPanels[index]
            if backdrop.frame != screen.frame {
                backdrop.setFrame(screen.frame, display: false)
            }
            backdrop.level = cardWindowLevel
            backdrop.ignoresMouseEvents = false
            backdrop.order(.below, relativeTo: panel.windowNumber)
        }
    }

    private func handleBackdropDismissTap() {
        guard Date().timeIntervalSince(lastExpandedAt) > 0.16 else { return }
        let popups = NSApp.windows.filter { win in
            guard win !== panel,
                  win !== collapsedHitPanel,
                  !dismissBackdropPanels.contains(where: { $0 === win }),
                  win.isVisible else {
                return false
            }
            let cls = win.className
            return cls.contains("Popover") || cls.contains("Menu") || cls.contains("Sheet")
                || win is NSColorPanel || cls.contains("ColorPanel")
        }
        if !popups.isEmpty {
            for pop in popups { pop.close() }
            return
        }
        collapse()
    }

    /// Keeps the invisible collapsed hit panel exactly over the drawn pill/bubble, at the level
    /// `IslandWindowLevelPolicy` gives it (the same side of the system's layer 26 as what is
    /// drawn wherever it matters, so nothing is visible but unclickable or the other way round),
    /// and hides it whenever a card is open or the island is off (the canvas then handles clicks).
    func syncCollapsedHitPanel(levelsOverride: IslandCollapsedLevels? = nil) {
        guard let hitPanel = collapsedHitPanel else { return }
        guard themeManager.surfaces.showDynamicIsland, !islandVM.state.isCard else {
            hitPanel.orderOut(nil)
            return
        }
        let hitScreen = currentHitRectInScreen()
        guard !hitScreen.isEmpty else {
            hitPanel.orderOut(nil)
            return
        }
        let levels = levelsOverride ?? currentCollapsedLevels
        let targetLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + levels.hitOffset)
        if hitPanel.level != targetLevel {
            hitPanel.level = targetLevel
        }
        if hitPanel.frame != hitScreen {
            hitPanel.setFrame(hitScreen, display: false)
        }
        hitPanel.ignoresMouseEvents = false
        hitPanel.orderFrontRegardless()
    }

    private func currentHitRectInPanel() -> CGRect {
        DynamicIslandGeometry.activeHitRectInPanel(
            presentationStyle: islandVM.presentationStyle,
            cutoutStyle: islandVM.cutoutStyle,
            visualState: islandVM.state,
            slotMode: islandVM.slotMode,
            panelSize: fixedCanvasSize,
            collapsedSize: islandVM.collapsedSize,
            primaryLeftWing: islandVM.primaryLeftWing,
            primaryRightWing: islandVM.primaryRightWing,
            yieldBubbleOffsetX: islandVM.yieldBubbleOffsetX,
            expandedHeight: islandVM.expandedHeight,
            compactSize: islandVM.compactSize,
            completionSize: islandVM.completionSize
        )
    }

    func currentHitRectInScreen() -> CGRect {
        guard let panel else { return .zero }
        let local = currentHitRectInPanel()
        return CGRect(
            x: panel.frame.minX + local.minX,
            y: panel.frame.minY + local.minY,
            width: local.width,
            height: local.height
        )
    }

    /// Card + collapsed trigger + the bridge between them, in screen coordinates. While a card is
    /// open the pointer counts as "still hovering" anywhere in here.
    func currentHoverKeepAliveRectInScreen() -> CGRect {
        guard let panel else { return .zero }
        let local = DynamicIslandGeometry.hoverKeepAliveRectInPanel(
            presentationStyle: islandVM.presentationStyle,
            cutoutStyle: islandVM.cutoutStyle,
            visualState: islandVM.state,
            slotMode: islandVM.slotMode,
            panelSize: fixedCanvasSize,
            collapsedSize: islandVM.collapsedSize,
            primaryLeftWing: islandVM.primaryLeftWing,
            primaryRightWing: islandVM.primaryRightWing,
            yieldBubbleOffsetX: islandVM.yieldBubbleOffsetX,
            expandedHeight: islandVM.expandedHeight,
            compactSize: islandVM.compactSize,
            completionSize: islandVM.completionSize
        )
        return CGRect(
            x: panel.frame.minX + local.minX,
            y: panel.frame.minY + local.minY,
            width: local.width,
            height: local.height
        )
    }

    func hasOpenAuxiliaryPopoverOrMenu(at point: CGPoint? = nil) -> Bool {
        NSApp.windows.contains { win in
            guard win !== panel,
                  win !== collapsedHitPanel,
                  !dismissBackdropPanels.contains(where: { $0 === win }),
                  win.isVisible else { return false }
            let cls = win.className
            // A color panel counts too: picking a color must never collapse the island.
            let isPopup = cls.contains("Popover") || cls.contains("Menu") || cls.contains("Sheet")
                || win is NSColorPanel || cls.contains("ColorPanel")
            guard isPopup else { return false }
            if let point { return win.frame.contains(point) }
            return true
        }
    }
}
