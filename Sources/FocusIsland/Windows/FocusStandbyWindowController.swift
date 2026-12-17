import AppKit
import Combine
import QuartzCore
import SwiftUI
import TokenisleCore

private final class FocusStandbyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the immersive Full-Screen Focus / Standby overlay window (and optional secondary-screen
/// blackout windows), interruptible `CADisplayLink` physics spring transitions, keyboard
/// shortcuts, auto-hiding HUD chrome, and Keep-Awake coordination.
@MainActor
final class FocusStandbyWindowController: NSObject {
    private let timerStore: TimerStore
    private let themeManager: ThemeManager
    private let usageCoordinator: UsageCoordinator
    private let keepAwake: KeepAwakeController
    private let onWillPresent: (() -> Void)?
    private let onDidDismiss: (() -> Void)?

    private let vm = FocusStandbyViewModel()
    private var spring = StandbyTransitionSpring()
    private var displayLink: CADisplayLink?
    private var lastDisplayTimestamp: CFTimeInterval = 0

    private var primaryWindow: FocusStandbyWindow?
    private var backdropView: StandbyBackdropView?
    private var hostingView: FirstMouseHostingView<FocusStandbyView>?
    private var blackoutWindows: [NSWindow] = []
    private var keyMonitor: Any?
    private var mouseMoveMonitor: Any?
    private var chromeHideWorkItem: DispatchWorkItem?
    private var screenChangeObserver: NSObjectProtocol?
    private var tagColorCancellables: Set<AnyCancellable> = []
    private var activeScreen: NSScreen?

    var isPresented: Bool {
        spring.phase == .entering || spring.phase == .presented
    }

    init(
        timerStore: TimerStore,
        themeManager: ThemeManager,
        usageCoordinator: UsageCoordinator,
        keepAwake: KeepAwakeController,
        onWillPresent: (() -> Void)? = nil,
        onDidDismiss: (() -> Void)? = nil
    ) {
        self.timerStore = timerStore
        self.themeManager = themeManager
        self.usageCoordinator = usageCoordinator
        self.keepAwake = keepAwake
        self.onWillPresent = onWillPresent
        self.onDidDismiss = onDidDismiss
        super.init()
    }

    func toggle() {
        let next = spring.toggle()
        switch next {
        case .entering:
            enterInternal(preferredScreen: nil)
        case .exiting:
            exitInternal()
        case .hidden, .presented:
            break
        }
    }

    func present(on preferredScreen: NSScreen? = nil) {
        if spring.phase == .presented {
            primaryWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        spring.beginEnter()
        enterInternal(preferredScreen: preferredScreen)
    }

    func dismiss(immediate: Bool = false) {
        if immediate {
            stopDisplayLink()
            spring.snapHidden()
            tearDownWindows()
            return
        }
        guard spring.phase != .hidden else { return }
        spring.beginExit()
        exitInternal()
    }

    // MARK: - Transition Orchestration

    private func enterInternal(preferredScreen: NSScreen?) {
        chromeHideWorkItem?.cancel()
        chromeHideWorkItem = nil

        if primaryWindow == nil {
            let targetScreen = preferredScreen
                ?? Self.screenContainingMouse()
                ?? DynamicIslandGeometry.preferredScreen()
                ?? NSScreen.main
                ?? NSScreen.screens.first
            guard let screen = targetScreen else {
                spring.snapHidden()
                return
            }

            onWillPresent?()
            keepAwake.setStandbyActive(true)
            activeScreen = screen

            vm.chromeVisible = true
            vm.showTagPicker = false
            vm.showDurationPicker = false
            vm.hasMultipleScreens = !Self.secondaryScreens(excluding: screen).isEmpty

            let topSafeInset = max(screen.safeAreaInsets.top, 44)
            let origin = Self.islandOriginInWindow(for: screen)

            let win = FocusStandbyWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.appearance = NSAppearance(named: .darkAqua)
            win.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            win.isReleasedWhenClosed = false

            let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            container.autoresizingMask = [.width, .height]
            container.wantsLayer = true
            container.layer?.backgroundColor = NSColor.clear.cgColor

            let backdrop = StandbyBackdropView(frame: container.bounds)
            backdrop.autoresizingMask = [.width, .height]
            backdrop.configure(islandOriginInWindow: origin, accentColor: currentAccentNSColor())
            container.addSubview(backdrop)

            let root = FocusStandbyView(
                vm: vm,
                timerStore: timerStore,
                themeManager: themeManager,
                usageCoordinator: usageCoordinator,
                keepAwake: keepAwake,
                topSafeInset: topSafeInset,
                onExit: { [weak self] in self?.dismiss() },
                onToggleDimOtherScreens: { [weak self] in self?.toggleDimOtherScreens() }
            )
            let hosting = FirstMouseHostingView(rootView: root)
            hosting.frame = container.bounds
            hosting.autoresizingMask = [.width, .height]
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            container.addSubview(hosting)

            win.contentView = container
            win.setFrame(screen.frame, display: false)

            primaryWindow = win
            backdropView = backdrop
            hostingView = hosting

            syncBlackoutWindows(on: screen)
            installMonitors()
            subscribeTagColorUpdates()

            // Render frame 0 (0% opacity) before ordering front so there is zero first-frame flash.
            applyPresentation(progress: spring.progress, settled: false)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            vm.chromeVisible = true
            vm.showTagPicker = false
            vm.showDurationPicker = false
            primaryWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        startDisplayLink()
    }

    private func exitInternal() {
        chromeHideWorkItem?.cancel()
        chromeHideWorkItem = nil
        vm.showTagPicker = false
        vm.showDurationPicker = false

        guard primaryWindow != nil else {
            spring.snapHidden()
            return
        }
        startDisplayLink()
    }

    private func startDisplayLink() {
        guard displayLink == nil, let win = primaryWindow else { return }
        lastDisplayTimestamp = 0
        let link = win.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastDisplayTimestamp = 0
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        let dt: Double
        if lastDisplayTimestamp == 0 {
            dt = 1.0 / 60.0
        } else {
            dt = link.timestamp - lastDisplayTimestamp
        }
        lastDisplayTimestamp = link.timestamp

        let phase = spring.step(dt: dt)
        applyPresentation(progress: spring.progress, settled: phase == .presented)

        switch phase {
        case .presented:
            stopDisplayLink()
            scheduleChromeAutoHide()
        case .hidden:
            stopDisplayLink()
            tearDownWindows()
        case .entering, .exiting:
            break
        }
    }

    private func applyPresentation(progress p: Double, settled: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        backdropView?.apply(progress: p, settled: settled, reduceMotion: reduceMotion)

        if let hostingLayer = hostingView?.layer {
            let contentAlpha = reduceMotion ? min(max(p, 0), 1) : StandbyWaveMath.contentOpacity(for: p)
            hostingLayer.opacity = Float(contentAlpha)

            if settled || reduceMotion {
                hostingLayer.transform = CATransform3DIdentity
            } else {
                let bounds = hostingView?.bounds ?? .zero
                let cx = bounds.midX
                let cy = bounds.midY
                let s = CGFloat(StandbyWaveMath.contentScale(for: p))
                let dy = CGFloat(StandbyWaveMath.contentOffsetY(for: p))

                var t = CATransform3DMakeTranslation(cx, cy - dy, 0)
                t = CATransform3DScale(t, s, s, 1)
                t = CATransform3DTranslate(t, -cx, -cy, 0)
                hostingLayer.transform = t
            }
        }

        let bAlpha = StandbyWaveMath.blackoutAlpha(for: p)
        for b in blackoutWindows {
            b.alphaValue = bAlpha
        }

        CATransaction.commit()
    }

    private func tearDownWindows() {
        chromeHideWorkItem?.cancel()
        chromeHideWorkItem = nil
        removeMonitors()
        tagColorCancellables.removeAll()

        primaryWindow?.orderOut(nil)
        primaryWindow = nil
        backdropView = nil
        hostingView = nil

        for b in blackoutWindows {
            b.orderOut(nil)
        }
        blackoutWindows.removeAll()
        activeScreen = nil
        keepAwake.setStandbyActive(false)
        onDidDismiss?()
    }

    // MARK: - Tag Color & Secondary Screens

    private func currentAccentNSColor() -> NSColor {
        if !themeManager.surfaces.showTimerModule {
            let enabled = themeManager.surfaces.enabledOrderedPlatforms
            let top = UsageHeadline.top(from: enabled.map { usageCoordinator.snapshot(for: $0) }, order: enabled)
            switch top?.alertLevel ?? .normal {
            case .critical: return NSColor(Color(hex: "#F87171"))
            case .warning: return NSColor(Color(hex: "#FBBF24"))
            case .normal: return NSColor(themeManager.activePalette.glow.color)
            }
        }
        let hex = timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex
        return NSColor(Color(hex: hex))
    }

    private func subscribeTagColorUpdates() {
        tagColorCancellables.removeAll()
        timerStore.$selectedTagId
            .combineLatest(timerStore.$tags)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                guard let self, self.primaryWindow != nil else { return }
                self.backdropView?.updateAccentColor(self.currentAccentNSColor(), animated: true)
            }
            .store(in: &tagColorCancellables)

        usageCoordinator.objectWillChange
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self,
                      self.primaryWindow != nil,
                      !self.themeManager.surfaces.showTimerModule else { return }
                self.backdropView?.updateAccentColor(self.currentAccentNSColor(), animated: true)
            }
            .store(in: &tagColorCancellables)
    }

    private func toggleDimOtherScreens() {
        themeManager.surfaces.standbyDimOtherScreens.toggle()
        if let activeScreen {
            syncBlackoutWindows(on: activeScreen)
        }
    }

    private func syncBlackoutWindows(on primaryScreen: NSScreen) {
        for b in blackoutWindows { b.orderOut(nil) }
        blackoutWindows.removeAll()
        guard themeManager.surfaces.standbyDimOtherScreens else { return }

        let currentAlpha = StandbyWaveMath.blackoutAlpha(for: spring.progress)
        for screen in Self.secondaryScreens(excluding: primaryScreen) {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = true
            win.backgroundColor = NSColor(red: 0.01, green: 0.01, blue: 0.015, alpha: 1)
            win.hasShadow = false
            win.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            win.isReleasedWhenClosed = false
            win.alphaValue = currentAlpha
            win.orderFrontRegardless()
            blackoutWindows.append(win)
        }
    }

    // MARK: - Event Monitors & Chrome Auto-Hide

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.primaryWindow != nil else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
        mouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            self?.wakeChrome()
            return event
        }
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let current = self.activeScreen, let win = self.primaryWindow else { return }
                let updated = NSScreen.screens.first { $0.localizedName == current.localizedName }
                    ?? NSScreen.screens.first
                    ?? current
                self.activeScreen = updated
                win.setFrame(updated.frame, display: true)
                self.backdropView?.configure(
                    islandOriginInWindow: Self.islandOriginInWindow(for: updated),
                    accentColor: self.currentAccentNSColor()
                )
                self.vm.hasMultipleScreens = !Self.secondaryScreens(excluding: updated).isEmpty
                self.syncBlackoutWindows(on: updated)
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMoveMonitor {
            NSEvent.removeMonitor(mouseMoveMonitor)
            self.mouseMoveMonitor = nil
        }
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
    }

    private func wakeChrome() {
        if !vm.chromeVisible {
            vm.chromeVisible = true
        }
        scheduleChromeAutoHide()
    }

    private func scheduleChromeAutoHide() {
        chromeHideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self,
                  self.primaryWindow != nil,
                  !self.vm.showTagPicker,
                  !self.vm.showDurationPicker else { return }
            self.vm.chromeVisible = false
        }
        chromeHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: item)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if vm.showDurationPicker {
            if event.keyCode == 53 { // Esc
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    vm.showDurationPicker = false
                }
                wakeChrome()
                return true
            }
            return false
        }

        if !themeManager.surfaces.showTimerModule {
            if event.keyCode == 53 { // Esc
                dismiss()
                return true
            }
            guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
            switch chars {
            case "b":
                if vm.hasMultipleScreens {
                    toggleDimOtherScreens()
                }
                wakeChrome()
                return true
            case "r":
                Task { @MainActor [weak self] in
                    await self?.usageCoordinator.refreshAll()
                }
                wakeChrome()
                return true
            case "m":
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    themeManager.surfaces.usageDisplayMode =
                        themeManager.surfaces.usageDisplayMode == .used ? .remaining : .used
                }
                wakeChrome()
                return true
            default:
                return false
            }
        }

        switch event.keyCode {
        case 53: // Esc
            if vm.showTagPicker {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    vm.showTagPicker = false
                }
                wakeChrome()
                return true
            }
            dismiss()
            return true
        case 49: // Space
            if timerStore.activeCompletionInfo != nil {
                timerStore.startNextPhaseFromCompletion()
            } else {
                timerStore.togglePlayPause()
            }
            wakeChrome()
            return true
        case 123, 124, 125, 126: // Left, Right, Down, Up arrow fine-tuning
            guard !vm.showTagPicker,
                  timerStore.mode == .pomodoro,
                  !timerStore.hasActiveSession else {
                return false
            }
            let step = (event.modifierFlags.contains(.shift) || timerStore.phase != .focus) ? 60 : 300
            let delta = (event.keyCode == 124 || event.keyCode == 126) ? step : -step
            withAnimation(.snappy(duration: 0.22)) {
                timerStore.nudgeCurrentPhaseDuration(deltaSeconds: delta)
            }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            wakeChrome()
            return true
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "1":
            themeManager.surfaces.standbyStyle = .minimalDigits
            wakeChrome()
            return true
        case "2":
            themeManager.surfaces.standbyStyle = .ambientRing
            wakeChrome()
            return true
        case "3":
            themeManager.surfaces.standbyStyle = .flipClock
            wakeChrome()
            return true
        case "u":
            if themeManager.surfaces.showUsageModule {
                themeManager.surfaces.standbyShowUsage.toggle()
            }
            wakeChrome()
            return true
        case "b":
            if vm.hasMultipleScreens {
                toggleDimOtherScreens()
            }
            wakeChrome()
            return true
        case "r":
            timerStore.reset()
            wakeChrome()
            return true
        case "s":
            timerStore.skipPhase()
            wakeChrome()
            return true
        default:
            return false
        }
    }

    private static func islandOriginInWindow(for screen: NSScreen) -> CGPoint {
        let geo = DynamicIslandGeometry(screen: screen)
        return CGPoint(
            x: geo.cutoutRect.midX - screen.frame.minX,
            y: geo.cutoutRect.midY - screen.frame.minY
        )
    }

    private static func secondaryScreens(excluding primary: NSScreen) -> [NSScreen] {
        NSScreen.screens.filter { $0.frame != primary.frame }
    }

    private static func screenContainingMouse() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(loc) }
    }
}
