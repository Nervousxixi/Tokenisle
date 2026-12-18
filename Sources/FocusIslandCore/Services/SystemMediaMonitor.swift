import Foundation
import AppKit
import CoreAudio
import CoreMediaIO
import CoreGraphics

/// What the system's Now Playing session looks like right now.
public enum NowPlayingState: Equatable, Sendable {
    /// Something is audibly playing: the system Music island is showing.
    case playing
    /// Paused, but the player still holds a track: the system island lingers for a while.
    case pausedWithItem
    /// Nothing is loaded (player quit or never started): the system island is gone.
    case inactive
}

/// Monitors system audio, camera/microphone capture, and full-screen menu bar visibility
/// so Tokenisle seamlessly acts as:
/// - `.centerPrimary` when idle or in Full-Screen Spaces (where system Music island hides)
/// - `.rightSecondaryMusic` / `.rightSecondaryCamera` (33pt circle, 7.5pt from the system island) when 1 system island is active
/// - `.leftCompactPill` when 2+ system activities (e.g. Camera/Mic + Music) occupy both center and right.
///
/// Signals come from public APIs (CoreAudio "device running somewhere", CoreMediaIO camera state,
/// `CGWindowListCopyWindowInfo` window metadata — names/bounds only, no screen contents) polled
/// once a second, plus the `NowPlayingHelper` child process for the real Now Playing state.
/// Nothing here needs Accessibility or Screen Recording permission.
@MainActor
public final class SystemMediaMonitor: ObservableObject {
    /// Where the collapsed island goes: the slot from the media signals / setting, or
    /// `.rightYieldBubble` while a system notch activity is on screen (see `notchYieldReason`).
    @Published public private(set) var resolvedSlotMode: IslandSlotMode = .centerPrimary
    /// The slot without the notch-activity yield (an open card keeps this one; see the panel).
    /// Always set before `resolvedSlotMode`.
    @Published public private(set) var baseSlotMode: IslandSlotMode = .centerPrimary
    /// Set while the system shows its own activity in the notch (AirPods connecting, other notch
    /// HUDs): the collapsed island moves to the yield bubble until it is `nil` again.
    @Published public private(set) var notchYieldReason: NotchYieldReason?
    /// Opt-in ScreenCaptureKit alpha-strip detection for iPhone Live Activities (phone calls, etc.).
    @Published public var enhancedLiveActivityEnabled: Bool = false {
        didSet {
            guard enhancedLiveActivityEnabled != oldValue else { return }
            if enhancedLiveActivityEnabled {
                triggerPixelProbeIfNeeded(force: true)
            } else {
                clearPixelYield(source: "pixel.disabled")
            }
        }
    }
    /// Measured right edge from cutout center (pt) when `MenuBarAgentPixelMonitor` sees a wide
    /// system Live Activity; nil otherwise.
    @Published public private(set) var yieldBubbleMeasuredRightEdge: CGFloat? = nil
    @Published public var slotOverride: IslandSlotOverride = .automatic {
        didSet {
            // Leaving a fixed position: the probes were skipped meanwhile, so read them fresh now
            // instead of deciding on values up to a whole poll old.
            if Self.slotNeedsSignals(slotOverride) && !Self.slotNeedsSignals(oldValue) {
                applySignals()
            } else {
                recomputeSlotMode()
            }
        }
    }

    @Published public private(set) var menuBarVisible: Bool = true
    private var audioActive: Bool = false
    private var captureActive: Bool = false
    private var explicitPlayerPlaying: Bool = false
    private var fullscreenRevealLatched: Bool = false
    private var lastFullscreenBackdropSeen: Bool = false
    private var lastMouseProbeAt: Date = .distantPast

    /// The window-list, CoreAudio and CoreMediaIO probes are blocking IPC to WindowServer /
    /// coreaudiod / the camera daemon; they run here, never on the main thread.
    private static let probeQueue = DispatchQueue(
        label: "io.github.nervousxixi.Tokenisle.mediaProbe",
        qos: .utility
    )
    /// `.menuBarOnly` (pointer moved) reads just the window list; `.full` (timer, Space change,
    /// player notification) also asks the camera and audio devices.
    private enum ProbeKind: Int { case menuBarOnly = 0, full = 1 }
    /// At most one probe runs at a time; requests arriving meanwhile collapse into one follow-up.
    private var probeInFlight = false
    private var pendingProbeMode: ProbeKind?
    /// Last CoreAudio answer for the default output device, reused by `.menuBarOnly` probes.
    private var outputDeviceRunning: Bool = false
    private var isShutDown = false
    private var isSuspended = false

    /// True while the pointer's distance from the top edge matters (in or just leaving a
    /// Full-Screen Space); otherwise pointer moves need no menu bar probe at all.
    public var needsTopEdgeMouseTracking: Bool { lastFullscreenBackdropSeen || fullscreenRevealLatched }

    /// What the system's own Now Playing state says, reported by `NowPlayingHelper`. `nil` while
    /// the helper has nothing fresh to say; then the CoreAudio heuristic is used instead.
    private var nowPlayingState: NowPlayingState?
    private var nowPlayingHelper: NowPlayingHelper?
    /// The Now Playing state the pending pause debounce was armed for, so a later change
    /// (paused track -> player quit) can re-arm it with the right delay.
    private var pauseDebounceArmedState: NowPlayingState?

    private var distributedObservers: [NSObjectProtocol] = []
    private var spaceObserver: NSObjectProtocol?
    private var pauseDebounceWorkItem: DispatchWorkItem?
    private var captureEndDebounceWorkItem: DispatchWorkItem?
    private var fullscreenHideGraceWorkItem: DispatchWorkItem?
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = SystemMediaMonitor.pollInterval
    private var currentPollTolerance: TimeInterval = SystemMediaMonitor.pollTolerance

    // Notch activity (see `NotchActivityDetector`).
    private var notchDebouncer = NotchYieldDebouncer()
    private var notchFollowUpWorkItem: DispatchWorkItem?
    private let pixelMonitor = MenuBarAgentPixelMonitor()
    private var pixelDebouncer = NotchYieldDebouncer(enterSamples: 1, exitDelay: 0.5)
    private var pixelProbeTask: Task<Void, Never>?
    private var pixelFollowUpWorkItem: DispatchWorkItem?
    private var lastPixelProbeAt: Date = .distantPast
    private var bluetoothYieldUntil: Date?
    private var bluetoothExpiryWorkItem: DispatchWorkItem?
    /// Device list + default output, merged (first signal wins, see `BluetoothConnectMerger`).
    private var bluetoothMerger = BluetoothConnectMerger()
    private var deviceListListener: AudioObjectPropertyListenerBlock?
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private let notchDiagnostics: NotchDiagnosticsLog? = NotchYieldPolicy.diagnosticsEnabled(
        environment: ProcessInfo.processInfo.environment
    ) ? NotchDiagnosticsLog(directory: PersistencePaths().baseDirectory) : nil
    private var lastNotchDiagSignature: String?
    /// The signal that started / ended the current yield and when it fired (for the
    /// "+N ms since trigger" diagnostic line the panel asks for in `noteSlotApplied`).
    private var lastYieldTrigger: (source: String, at: Date)?
    private var lastYieldEndTrigger: (source: String, at: Date)?
    private var distNoteSniffer = DistributedNotificationSniffer()
    private var distNoteSnifferObserver: NSObjectProtocol?

    public init() {
        setupObservers()
        installAudioDeviceListListener()
        installDistributedNotificationSniffer()
        refreshAllSignals()
        schedulePollTimer(interval: Self.pollInterval, tolerance: Self.pollTolerance)
    }

    private func schedulePollTimer(interval: TimeInterval, tolerance: TimeInterval) {
        pollTimer?.invalidate()
        currentPollInterval = interval
        currentPollTolerance = tolerance
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllSignals()
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func setPollInterval(_ interval: TimeInterval, tolerance: TimeInterval) {
        guard abs(interval - currentPollInterval) > 0.01 || abs(tolerance - currentPollTolerance) > 0.01 else { return }
        currentPollInterval = interval
        currentPollTolerance = tolerance
        guard !isSuspended && !isShutDown else { return }
        schedulePollTimer(interval: interval, tolerance: tolerance)
    }

    /// Suspends background menu-bar/media/pixel polling while a Full-Screen Focus overlay covers
    /// the screen, eliminating unnecessary background wakeups and Energy Impact.
    public func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended, !isShutDown else { return }
        isSuspended = suspended
        if suspended {
            pollTimer?.invalidate()
            pollTimer = nil
            cancelPauseDebounce()
            cancelCaptureEndDebounce()
            pendingProbeMode = nil
            pixelProbeTask?.cancel()
            pixelProbeTask = nil
            pixelFollowUpWorkItem?.cancel()
            pixelFollowUpWorkItem = nil
            notchFollowUpWorkItem?.cancel()
            notchFollowUpWorkItem = nil
        } else {
            schedulePollTimer(interval: currentPollInterval, tolerance: currentPollTolerance)
            refreshAllSignals()
        }
    }

    deinit {
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        nowPlayingHelper?.stop()
        pollTimer?.invalidate()
        pauseDebounceWorkItem?.cancel()
        captureEndDebounceWorkItem?.cancel()
        fullscreenHideGraceWorkItem?.cancel()
        notchFollowUpWorkItem?.cancel()
        pixelProbeTask?.cancel()
        pixelFollowUpWorkItem?.cancel()
        bluetoothExpiryWorkItem?.cancel()
        if let distNoteSnifferObserver {
            DistributedNotificationCenter.default().removeObserver(distNoteSnifferObserver)
        }
    }

    /// Called when the app quits: stops the `osascript` helper right away instead of leaving it to
    /// notice the parent is gone, and stops polling. `deinit` never runs for this app-lifetime object.
    public func shutdown() {
        isShutDown = true
        pendingProbeMode = nil
        nowPlayingHelper?.stop()
        pollTimer?.invalidate()
        pollTimer = nil
        cancelPauseDebounce()
        cancelCaptureEndDebounce()
        fullscreenHideGraceWorkItem?.cancel()
        fullscreenHideGraceWorkItem = nil
        notchFollowUpWorkItem?.cancel()
        notchFollowUpWorkItem = nil
        pixelProbeTask?.cancel()
        pixelProbeTask = nil
        pixelFollowUpWorkItem?.cancel()
        pixelFollowUpWorkItem = nil
        bluetoothExpiryWorkItem?.cancel()
        bluetoothExpiryWorkItem = nil
        removeAudioDeviceListListener()
        if let distNoteSnifferObserver {
            DistributedNotificationCenter.default().removeObserver(distNoteSnifferObserver)
            self.distNoteSnifferObserver = nil
        }
    }

    // MARK: - Pure Testable Slot & Menu Bar Evaluators

    public struct MenuBarProbeSnapshot: Equatable, Sendable {
        public let hasFullscreenBackdrop: Bool
        public let hasVisibleFullscreenTitlebarOverlay: Bool
        public let mouseDistanceFromTop: CGFloat?

        public init(
            hasFullscreenBackdrop: Bool,
            hasVisibleFullscreenTitlebarOverlay: Bool,
            mouseDistanceFromTop: CGFloat?
        ) {
            self.hasFullscreenBackdrop = hasFullscreenBackdrop
            self.hasVisibleFullscreenTitlebarOverlay = hasVisibleFullscreenTitlebarOverlay
            self.mouseDistanceFromTop = mouseDistanceFromTop
        }
    }

    /// A Full-Screen Space is only considered settled on this display when its backdrop's center
    /// is within 40pt of the display center (prevents slow mid-swipe transitions from triggering).
    public nonisolated static func isFullscreenBackdropSettled(backdropMidX: CGFloat, screenMidX: CGFloat) -> Bool {
        abs(backdropMidX - screenMidX) < 40
    }

    /// Layer used by macOS `WindowManager` for "Fullscreen Backdrop"
    /// (`kCGDesktopWindowLevel + 1 == -2147483622`; "Wallpaper" sits at `kCGDesktopWindowLevel - 1 == -2147483624`).
    public nonisolated static let fullscreenBackdropWindowLayer: Int = Int(CGWindowLevelForKey(.desktopWindow)) + 1

    /// Whether a window-list entry is the Full-Screen Space backdrop settled on the given screen.
    ///
    /// Without Screen Recording permission the window list leaves out `kCGWindowName` for other
    /// processes' windows, so a missing name falls back to the backdrop's window layer. The bounds
    /// must cover the screen itself (not just line up horizontally), so a backdrop on a display
    /// stacked above or below this one does not count.
    public nonisolated static func isFullscreenBackdropWindow(
        owner: String,
        windowName: String?,
        windowLayer: Int,
        bounds: CGRect,
        screenFrame: CGRect,
        screenTopY: CGFloat
    ) -> Bool {
        guard owner == "WindowManager" else { return false }
        let midX = bounds.origin.x + bounds.size.width * 0.5
        guard isFullscreenBackdropSettled(backdropMidX: midX, screenMidX: screenFrame.midX) else { return false }
        guard abs(bounds.origin.y - screenTopY) < 40,
              abs(bounds.size.width - screenFrame.width) < 40,
              abs(bounds.size.height - screenFrame.height) < 40 else {
            return false
        }
        if let name = windowName, !name.isEmpty {
            return name == "Fullscreen Backdrop"
        }
        return windowLayer == fullscreenBackdropWindowLayer
    }

    /// Top edge of a screen in window-list (Quartz) coordinates, whose origin is the top-left of
    /// the primary display. Only 0 when the screen is the primary one or level with its top.
    public nonisolated static func quartzTopY(ofScreenFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGFloat {
        primaryScreenHeight - frame.maxY
    }

    /// The bar a full-screen app slides down under the menu bar, measured from the screen's own
    /// top edge (an external primary display offset vertically used to break the old `y` test).
    public nonisolated static func isFullscreenTitlebarOverlay(
        windowY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        screenTopY: CGFloat,
        screenWidth: CGFloat
    ) -> Bool {
        let offset = windowY - screenTopY
        return offset >= 35 && offset <= 55
            && height >= 20 && height <= 90
            && width >= screenWidth - 40
    }

    /// Pure state transition for built-in menu bar visibility (handles hysteresis on full-screen top edge).
    public static func evaluateMenuBarVisible(
        snapshot: MenuBarProbeSnapshot,
        previouslyRevealedInFullscreen: Bool
    ) -> (menuBarVisible: Bool, nextFullscreenRevealed: Bool) {
        // Regular Desktop Space (no Fullscreen Backdrop): Menu Bar is ALWAYS visible
        // (immune to horizontal Space-swipe x-offset glitches!).
        guard snapshot.hasFullscreenBackdrop else {
            return (true, false)
        }
        if snapshot.hasVisibleFullscreenTitlebarOverlay {
            return (true, true)
        }
        if let dist = snapshot.mouseDistanceFromTop {
            if dist <= 5 {
                return (true, true)
            }
            if previouslyRevealedInFullscreen && dist <= 54 {
                return (true, true)
            }
        }
        return (false, false)
    }

    /// How long to keep yielding the center after playback stops while the menu bar is visible.
    ///
    /// The system keeps its Music island on screen for a good while after a pause as long as the
    /// player still holds a track, so jumping back to the center early would land underneath it.
    /// Once the player has nothing loaded the island disappears almost at once.
    /// `nil` means the helper has no answer and the CoreAudio guess is in use.
    public static func pauseDebounceInterval(for state: NowPlayingState?) -> TimeInterval {
        switch state {
        case .pausedWithItem: return 12.0
        case .inactive: return 0.8
        case .playing, .none: return 4.0
        }
    }

    /// Whether music counts as playing for the slot. With the Now Playing helper running (pill
    /// cutout) only its answer counts: it is "playing" for whatever app macOS treats as Now Playing
    /// (Music, Spotify, a browser tab such as music.youtube.com, a desktop wrapper or PWA), which is
    /// exactly when the system shows its own music island; there is no per-app list. Audio from an
    /// app with no Now Playing session (a call, a muted-controls video) is not music then. Without
    /// the helper (`nil`), the CoreAudio guess and the Music / Spotify notifications are used.
    public nonisolated static func mediaAudioActive(
        nowPlaying: NowPlayingState?,
        outputDeviceRunning: Bool,
        explicitPlayerPlaying: Bool
    ) -> Bool {
        if let nowPlaying { return nowPlaying == .playing }
        return outputDeviceRunning || explicitPlayerPlaying
    }

    public static func resolveSlot(
        override: IslandSlotOverride,
        menuBarVisible: Bool,
        audioActive: Bool,
        captureActive: Bool
    ) -> IslandSlotMode {
        switch override {
        case .forceCenter:
            return .centerPrimary
        case .forceRightBubble:
            return .rightSecondaryMusic
        case .forceLeftPill:
            return .leftCompactPill
        case .alwaysYieldWhenMediaActive:
            switch (audioActive, captureActive) {
            case (false, false): return .centerPrimary
            case (true, false): return .rightSecondaryMusic
            case (false, true): return .rightSecondaryCamera
            case (true, true): return .leftCompactPill
            }
        case .automatic:
            if !menuBarVisible {
                return captureActive ? .rightSecondaryCamera : .centerPrimary
            }
            switch (audioActive, captureActive) {
            case (false, false): return .centerPrimary
            case (true, false): return .rightSecondaryMusic
            case (false, true): return .rightSecondaryCamera
            case (true, true): return .leftCompactPill
            }
        }
    }

    // MARK: - Signal Collection

    private func setupObservers() {
        let names = [
            "com.spotify.client.PlaybackStateChanged",
            "com.apple.Music.playerInfo",
            "com.apple.iTunes.playerInfo"
        ]
        for name in names {
            let obs = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] notif in
                let stateStr = notif.userInfo?["Player State"] as? String
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let stateStr {
                        self.explicitPlayerPlaying = (stateStr == "Playing")
                    }
                    self.refreshAllSignals()
                }
            }
            distributedObservers.append(obs)
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.lastPixelProbeAt = .distantPast
                self?.invalidatePixelMonitorCache()
                self?.refreshAllSignals()
            }
        }
    }

    /// Strict on-demand policy for the `osascript` Now Playing helper: only runs when the
    /// Dynamic Island is enabled, using the floating pill style on a hardware-cutout screen,
    /// and in an automatic/media-yielding slot mode.
    public nonisolated static func shouldRunNowPlayingHelper(
        showDynamicIsland: Bool,
        presentationStyle: IslandPresentationStyle,
        slotOverride: IslandSlotOverride,
        hasHardwareCutout: Bool
    ) -> Bool {
        showDynamicIsland
            && presentationStyle == .floatingPill
            && slotNeedsSignals(slotOverride)
            && hasHardwareCutout
    }

    public func setNowPlayingHelperEnabled(_ enabled: Bool) {
        if enabled {
            guard nowPlayingHelper == nil else { return }
            let helper = NowPlayingHelper { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, self.nowPlayingState != state else { return }
                    self.nowPlayingState = state
                    self.appendNotchDiagnostic(NowPlayingDiagnostics.line(
                        timestamp: NotchYieldPolicy.diagnosticTimestamp(Date()),
                        state: state
                    ))
                    self.refreshAllSignals()
                }
            }
            helper.start()
            nowPlayingHelper = helper
        } else if let helper = nowPlayingHelper {
            helper.stop()
            nowPlayingHelper = nil
            if nowPlayingState != nil {
                nowPlayingState = nil
                refreshAllSignals()
            }
        }
    }

    public static let pollInterval: TimeInterval = 1.0
    public static let pollTolerance: TimeInterval = 0.1

    /// Whether the slot for this override depends on the menu bar / audio / camera signals at all.
    /// The three fixed positions ignore them (see `resolveSlot`), so the once-a-second window-list,
    /// CoreAudio and camera probes are skipped while one of those is chosen.
    public nonisolated static func slotNeedsSignals(_ override: IslandSlotOverride) -> Bool {
        switch override {
        case .automatic, .alwaysYieldWhenMediaActive: return true
        case .forceCenter, .forceRightBubble, .forceLeftPill: return false
        }
    }

    public func refreshAllSignals() {
        guard !isShutDown, !isSuspended else { return }
        guard Self.slotNeedsSignals(slotOverride) else {
            recomputeSlotMode()
            // A fixed position skips the audio / camera probes, but the island must still get out
            // of the way of a system notch activity: read the window list only.
            applySignals(mode: .menuBarOnly)
            triggerPixelProbeIfNeeded()
            return
        }
        applySignals()
        triggerPixelProbeIfNeeded()
    }

    public func invalidatePixelMonitorCache() {
        Task { await pixelMonitor.invalidateCache() }
    }

    private func clearPixelYield(source: String) {
        pixelProbeTask?.cancel()
        pixelProbeTask = nil
        pixelFollowUpWorkItem?.cancel()
        pixelFollowUpWorkItem = nil
        pixelDebouncer = NotchYieldDebouncer(enterSamples: 1, exitDelay: 0.5)
        if yieldBubbleMeasuredRightEdge != nil {
            yieldBubbleMeasuredRightEdge = nil
        }
        updateNotchYield(source: source)
    }

    private func triggerPixelProbeIfNeeded(force: Bool = false) {
        guard !isShutDown,
              !isSuspended,
              MenuBarAgentPixelMonitor.hasScreenRecordingPermission(),
              pixelProbeTask == nil,
              let screen = DynamicIslandGeometry.preferredScreen() else { return }
        let geo = DynamicIslandGeometry(screen: screen)
        guard MenuBarAgentIslandAnalyzer.shouldRunPixelProbe(
            enhancedEnabled: enhancedLiveActivityEnabled,
            menuBarVisible: menuBarVisible,
            hasHardwareCutout: geo.hasHardwareCutout
        ) else { return }

        if !force {
            let minInterval = MenuBarAgentIslandAnalyzer.pixelProbeInterval(
                isYielding: pixelDebouncer.isYielding,
                pollInterval: currentPollInterval
            )
            guard Date().timeIntervalSince(lastPixelProbeAt) >= minInterval - 0.05 else { return }
        }
        lastPixelProbeAt = Date()

        pixelProbeTask = Task { [weak self, pixelMonitor] in
            let result = await pixelMonitor.sample(cutoutCenterX: geo.cutoutCenterX, cutoutWidth: geo.cutoutWidth)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.pixelProbeTask = nil
                guard !self.isShutDown, self.enhancedLiveActivityEnabled, self.menuBarVisible else { return }

                let now = Date()
                let detected: Bool
                if let m = result, m.hasSystemIsland {
                    switch self.baseSlotMode {
                    case .centerPrimary:
                        detected = true
                    case .rightSecondaryMusic:
                        detected = m.rightEdgeFromCenter > 70 || self.pixelDebouncer.isYielding
                    case .rightSecondaryCamera:
                        detected = m.rightEdgeFromCenter > 85 || self.pixelDebouncer.isYielding
                    case .leftCompactPill, .rightYieldBubble:
                        detected = self.pixelDebouncer.isYielding
                    }
                } else {
                    detected = false
                }

                let wasYielding = self.pixelDebouncer.isYielding
                self.pixelDebouncer.record(detected: detected, at: now)
                if self.pixelDebouncer.isYielding != wasYielding {
                    self.logNotchTrigger(event: wasYielding ? "end" : "start", source: "pixel", at: now)
                }

                if self.pixelDebouncer.isYielding {
                    if let m = result, m.hasSystemIsland {
                        if self.yieldBubbleMeasuredRightEdge != m.rightEdgeFromCenter {
                            self.yieldBubbleMeasuredRightEdge = m.rightEdgeFromCenter
                        }
                    }
                } else if self.yieldBubbleMeasuredRightEdge != nil {
                    self.yieldBubbleMeasuredRightEdge = nil
                }

                self.updateNotchYield(now: now, source: "pixel")

                if (self.pixelDebouncer.isYielding || self.pixelDebouncer.isPendingExit(at: now))
                    && self.pixelFollowUpWorkItem == nil {
                    let item = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.pixelFollowUpWorkItem = nil
                        self.triggerPixelProbeIfNeeded(force: true)
                    }
                    self.pixelFollowUpWorkItem = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
                }
            }
        }
    }

    /// Called on pointer movement so hovering to/away from the top edge in Full-Screen updates
    /// the island immediately instead of waiting for the 1s poll timer.
    public func handleMousePositionChanged() {
        guard !isShutDown, !isSuspended, needsTopEdgeMouseTracking else { return }
        let now = Date()
        guard now.timeIntervalSince(lastMouseProbeAt) >= 0.06 else { return }
        lastMouseProbeAt = now
        applySignals(mode: .menuBarOnly)
    }

    /// What one background probe found. The capture / audio fields are nil for `.menuBarOnly`.
    private struct ProbeResult: Sendable {
        let snapshot: MenuBarProbeSnapshot
        /// Windows at the top centre of the island's screen (for the notch activity check).
        let topWindows: [NotchWindowSample]
        let notchRegion: NotchRegion
        let captureRunning: Bool?
        let outputRunning: Bool?
    }

    /// Starts one probe on `probeQueue` and applies its result back on the main actor. Only cheap
    /// screen metadata is read here; a request made while a probe is running is merged into a
    /// single follow-up (`.full` wins over `.menuBarOnly`).
    private func applySignals(mode: ProbeKind = .full) {
        guard !isShutDown, !isSuspended else { return }
        if probeInFlight {
            pendingProbeMode = (mode == .full || pendingProbeMode == .full) ? .full : .menuBarOnly
            return
        }
        probeInFlight = true

        // The 1512×993 fallback is only used when no screen is available at all.
        let preferredScreen = DynamicIslandGeometry.preferredScreen()
        let preferredScreenFrame = preferredScreen?.frame
            ?? CGRect(x: 0, y: 0, width: 1512, height: 993)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? preferredScreenFrame.maxY
        let mouseLocation = NSEvent.mouseLocation
        let isFull = (mode == .full) && Self.slotNeedsSignals(slotOverride)
        let geo = preferredScreen.map { DynamicIslandGeometry(screen: $0) }
            ?? DynamicIslandGeometry(screenFrame: preferredScreenFrame, safeAreaTop: 0, auxLeftRect: nil, auxRightRect: nil)
        let notchRegion = NotchRegion(
            cutoutRect: NotchRegion.quartzRect(fromAppKit: geo.cutoutRect, primaryScreenHeight: primaryHeight),
            screenRect: NotchRegion.quartzRect(fromAppKit: preferredScreenFrame, primaryScreenHeight: primaryHeight),
            hostsSystemMediaIslands: geo.hasHardwareCutout && geo.presentationStyle == .floatingPill
        )
        let ownPID = ProcessInfo.processInfo.processIdentifier

        Self.probeQueue.async { [weak self] in
            let (snapshot, windows) = SystemMediaMonitor.captureBuiltInMenuBarSnapshot(
                screenFrame: preferredScreenFrame,
                primaryHeight: primaryHeight,
                mouse: mouseLocation
            )
            let topWindows = NotchActivityDetector.topCenterWindows(windows, region: notchRegion, ownPID: ownPID)
            var captureRunning: Bool?
            var outputRunning: Bool?
            if isFull {
                captureRunning = SystemMediaMonitor.isAnyCameraRunning()
                    || SystemMediaMonitor.isAnyInputAudioDeviceRunning()
                outputRunning = SystemMediaMonitor.isAudioDeviceRunning(input: false)
            }
            let result = ProbeResult(
                snapshot: snapshot,
                topWindows: topWindows,
                notchRegion: notchRegion,
                captureRunning: captureRunning,
                outputRunning: outputRunning
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probeInFlight = false
                guard !self.isShutDown else { return }
                self.applyNotchWindows(result.topWindows, region: result.notchRegion)
                self.applyMenuBarVisibility(from: result.snapshot)
                // A fixed position chosen meanwhile ignores the media signals; nothing to apply.
                if Self.slotNeedsSignals(self.slotOverride) {
                    self.applyMediaSignals(result)
                }
                if let next = self.pendingProbeMode {
                    self.pendingProbeMode = nil
                    self.applySignals(mode: Self.slotNeedsSignals(self.slotOverride) ? next : .menuBarOnly)
                }
            }
        }
    }

    private func applyMenuBarVisibility(from probe: MenuBarProbeSnapshot) {
        lastFullscreenBackdropSeen = probe.hasFullscreenBackdrop
        let eval = Self.evaluateMenuBarVisible(
            snapshot: probe,
            previouslyRevealedInFullscreen: fullscreenRevealLatched
        )
        fullscreenRevealLatched = eval.nextFullscreenRevealed
        let rawMenuBarVisible = eval.menuBarVisible

        if rawMenuBarVisible {
            fullscreenHideGraceWorkItem?.cancel()
            fullscreenHideGraceWorkItem = nil
            let becameVisible = !menuBarVisible
            menuBarVisible = true
            if becameVisible {
                triggerPixelProbeIfNeeded(force: true)
            }
        } else if menuBarVisible {
            if !probe.hasFullscreenBackdrop {
                fullscreenHideGraceWorkItem?.cancel()
                fullscreenHideGraceWorkItem = nil
                menuBarVisible = false
                clearPixelYield(source: "fullscreen.menuBarHidden")
            } else if fullscreenHideGraceWorkItem == nil {
                // Match macOS's menu bar slide-up delay (~0.35s) before claiming the center island.
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.fullscreenHideGraceWorkItem = nil
                    self.menuBarVisible = false
                    self.clearPixelYield(source: "fullscreen.menuBarHidden")
                    self.recomputeSlotMode()
                }
                fullscreenHideGraceWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
            }
        }
    }

    private func applyMediaSignals(_ result: ProbeResult) {
        if let outputRunning = result.outputRunning {
            outputDeviceRunning = outputRunning
        }
        // A menu-bar-only probe keeps the capture / audio answers of the last full one.
        let newCapture = result.captureRunning ?? captureActive
        let rawAudio = Self.mediaAudioActive(
            nowPlaying: nowPlayingState,
            outputDeviceRunning: outputDeviceRunning,
            explicitPlayerPlaying: explicitPlayerPlaying
        )

        if newCapture {
            cancelCaptureEndDebounce()
            captureActive = true
        } else if captureActive, captureEndDebounceWorkItem == nil {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.captureEndDebounceWorkItem = nil
                self.captureActive = false
                self.recomputeSlotMode()
            }
            captureEndDebounceWorkItem = item
            DispatchQueue.main.asyncAfter(
                deadline: .now() + Self.captureEndDebounceInterval,
                execute: item
            )
        }

        if rawAudio {
            cancelPauseDebounce()
            audioActive = true
            recomputeSlotMode()
        } else if audioActive {
            // Instant snap-back if menu bar hides (Full-Screen): no system island is on screen
            // there. Otherwise wait as long as the system's own Music island lingers, so a track
            // change or pause does not put us behind it. The wait depends on the Now Playing
            // state, and is re-armed when that state changes underneath a pending wait
            // (a paused track whose player is then quit goes from 12s to 0.8s).
            if !menuBarVisible {
                cancelPauseDebounce()
                audioActive = false
                recomputeSlotMode()
            } else if pauseDebounceWorkItem == nil || pauseDebounceArmedState != nowPlayingState {
                cancelPauseDebounce()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pauseDebounceWorkItem = nil
                    self.pauseDebounceArmedState = nil
                    self.audioActive = false
                    self.recomputeSlotMode()
                }
                pauseDebounceWorkItem = item
                pauseDebounceArmedState = nowPlayingState
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Self.pauseDebounceInterval(for: nowPlayingState),
                    execute: item
                )
            }
        } else {
            recomputeSlotMode()
        }
    }

    public static let captureEndDebounceInterval: TimeInterval = 1.8

    private func cancelPauseDebounce() {
        pauseDebounceWorkItem?.cancel()
        pauseDebounceWorkItem = nil
        pauseDebounceArmedState = nil
    }

    private func cancelCaptureEndDebounce() {
        captureEndDebounceWorkItem?.cancel()
        captureEndDebounceWorkItem = nil
    }

    private func recomputeSlotMode() {
        let base = Self.resolveSlot(
            override: slotOverride,
            menuBarVisible: menuBarVisible,
            audioActive: audioActive,
            captureActive: captureActive
        )
        let next = NotchYieldPolicy.slot(base: base, reason: notchYieldReason, screenHasCutout: Self.preferredScreenHasCutout())
        if baseSlotMode != base {
            baseSlotMode = base
        }
        if resolvedSlotMode != next {
            resolvedSlotMode = next
        }
    }

    private static func preferredScreenHasCutout() -> Bool {
        guard let screen = DynamicIslandGeometry.preferredScreen() else { return true }
        return DynamicIslandGeometry(screen: screen).hasHardwareCutout
    }

    /// The panel calls this the moment it applies a new slot to the island, so the diagnostic
    /// log shows the delay from the signal to the island starting to move.
    public func noteSlotApplied(from: IslandSlotMode, to: IslandSlotMode, at now: Date = Date()) {
        guard let notchDiagnostics, from.isNotchYieldBubble || to.isNotchYieldBubble else { return }
        let trigger = to.isNotchYieldBubble ? lastYieldTrigger : lastYieldEndTrigger
        let line = NotchYieldPolicy.slotAppliedLine(
            timestamp: NotchYieldPolicy.diagnosticTimestamp(now),
            from: from,
            to: to,
            triggerSource: trigger?.source,
            elapsedMs: trigger.map { NotchYieldPolicy.milliseconds(from: $0.at, to: now) }
        )
        Self.probeQueue.async { notchDiagnostics.append(line) }
    }

    /// `TOKENISLE_NOTCH_DIAG=1` is on (the panel only builds its 055 diagnostic lines then).
    public var notchDiagnosticsOn: Bool { notchDiagnostics != nil }

    /// Appends one line built by the panel (055 panel / island-frame lines); no-op unless
    /// `TOKENISLE_NOTCH_DIAG=1`. Same log, cap and rules as every other notch diagnostic line.
    public func appendNotchDiagnostic(_ line: String) {
        guard let notchDiagnostics else { return }
        Self.probeQueue.async { notchDiagnostics.append(line) }
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: logs Tokenisle's own on-screen windows (owner, pid, layer,
    /// alpha, bounds; never titles). Read on the probe queue like the other window-list reads.
    public func logOwnWindows(label: String) {
        guard let notchDiagnostics else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        Self.probeQueue.async {
            var own: [NotchWindowSample] = []
            if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
                for w in list {
                    guard let ownerPID = w[kCGWindowOwnerPID as String] as? Int, Int32(truncatingIfNeeded: ownerPID) == pid,
                          let b = w[kCGWindowBounds as String] as? [String: Double],
                          let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"] else { continue }
                    own.append(NotchWindowSample(
                        ownerName: w[kCGWindowOwnerName as String] as? String ?? "?",
                        ownerPID: pid,
                        layer: w[kCGWindowLayer as String] as? Int ?? -1,
                        alpha: w[kCGWindowAlpha as String] as? Double ?? 0,
                        bounds: CGRect(x: x, y: y, width: width, height: height)
                    ))
                }
            }
            let line = NotchYieldPolicy.ownWindowsLine(
                timestamp: NotchYieldPolicy.diagnosticTimestamp(Date()), label: label, windows: own)
            notchDiagnostics.append(line)
        }
    }

    // MARK: - Notch Activity (AirPods and other system notch HUDs)

    /// Feeds one window-list sample into the debouncer and, while something is pending or the
    /// island is out of the way, probes again soon instead of waiting a whole poll.
    private func applyNotchWindows(_ windows: [NotchWindowSample], region: NotchRegion) {
        let now = Date()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let detected = NotchActivityDetector.activityWindow(in: windows, region: region, ownPID: ownPID) != nil
        let wasYielding = notchDebouncer.isYielding
        notchDebouncer.record(detected: detected, at: now)
        if notchDebouncer.isYielding != wasYielding {
            logNotchTrigger(event: wasYielding ? "end" : "start", source: "window", at: now)
        }
        updateNotchYield(now: now, source: "window")
        logNotchDiagnostics(windows: windows)

        let followUp: TimeInterval?
        if notchDebouncer.isPendingEnter {
            followUp = Self.notchEnterFollowUpDelay
        } else if notchDebouncer.isYielding {
            followUp = Self.notchYieldingFollowUpDelay
        } else {
            followUp = nil
        }
        if let followUp, notchFollowUpWorkItem == nil {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.notchFollowUpWorkItem = nil
                self.applySignals(mode: .menuBarOnly)
            }
            notchFollowUpWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + followUp, execute: item)
        }
    }

    /// Second sighting is checked this soon after the first, so the island hides within ~0.2s
    /// of a HUD appearing instead of after two 1s polls.
    static let notchEnterFollowUpDelay: TimeInterval = 0.2
    /// While yielding the window list is read this often so the island comes back promptly.
    static let notchYieldingFollowUpDelay: TimeInterval = 0.3

    /// Re-reads the yield reason and, when it changes, the slot in the same call, so the panel
    /// moves the island in this run loop turn rather than at the next poll.
    private func updateNotchYield(now: Date = Date(), source: String) {
        let next = NotchYieldPolicy.reason(
            windowYielding: notchDebouncer.isYielding,
            pixelYielding: pixelDebouncer.isYielding,
            bluetoothYieldUntil: bluetoothYieldUntil,
            now: now
        )
        guard notchYieldReason != next else { return }
        if next == nil {
            lastYieldEndTrigger = (source, now)
        } else if notchYieldReason == nil {
            lastYieldTrigger = lastYieldTrigger.flatMap { now.timeIntervalSince($0.at) < 2 ? $0 : nil } ?? (source, now)
        }
        notchYieldReason = next
        logNotchDiagnostics(windows: nil)
        recomputeSlotMode()
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: one line per signal, with the signal's own time.
    private func logNotchTrigger(event: String, source: String, at time: Date, detail: String? = nil) {
        guard let notchDiagnostics else { return }
        let line = NotchYieldPolicy.triggerLine(
            timestamp: NotchYieldPolicy.diagnosticTimestamp(time),
            event: event,
            source: source,
            detail: detail
        )
        Self.probeQueue.async { notchDiagnostics.append(line) }
    }

    private nonisolated static let deviceListAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private nonisolated static let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Two CoreAudio signals for "Bluetooth headphones connected", merged (first one wins):
    /// the device list, and the default output switching to them. Both callbacks note the time
    /// on arrival, read what they need on `probeQueue` and hop to the main actor once.
    /// No IOBluetooth: it would need Bluetooth permission (a system prompt).
    private func installAudioDeviceListListener() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddr = Self.deviceListAddress
        let listBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // Runs on `probeQueue`.
            let firedAt = Date()
            let devices = SystemMediaMonitor.listOutputDevices()
            Task { @MainActor [weak self] in
                self?.handleOutputDeviceList(devices, firedAt: firedAt)
            }
        }
        if AudioObjectAddPropertyListenerBlock(system, &listAddr, Self.probeQueue, listBlock) == noErr {
            deviceListListener = listBlock
        }
        var defaultAddr = Self.defaultOutputAddress
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            let firedAt = Date()
            let device = SystemMediaMonitor.defaultOutputDevice()
            Task { @MainActor [weak self] in
                self?.handleDefaultOutput(device, firedAt: firedAt)
            }
        }
        if AudioObjectAddPropertyListenerBlock(system, &defaultAddr, Self.probeQueue, defaultBlock) == noErr {
            defaultOutputListener = defaultBlock
        }
        // Baseline: headphones already connected at launch are not "new".
        Self.probeQueue.async { [weak self] in
            let devices = SystemMediaMonitor.listOutputDevices()
            Task { @MainActor [weak self] in
                guard let self, self.bluetoothMerger.knownUIDs == nil else { return }
                _ = self.bluetoothMerger.ingestDeviceList(devices, at: Date())
            }
        }
    }

    private func removeAudioDeviceListListener() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        if let block = deviceListListener {
            var addr = Self.deviceListAddress
            AudioObjectRemovePropertyListenerBlock(system, &addr, Self.probeQueue, block)
            deviceListListener = nil
        }
        if let block = defaultOutputListener {
            var addr = Self.defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(system, &addr, Self.probeQueue, block)
            defaultOutputListener = nil
        }
    }

    private func handleOutputDeviceList(_ devices: [AudioOutputDeviceInfo], firedAt: Date) {
        guard !isShutDown else { return }
        let fresh = bluetoothMerger.ingestDeviceList(devices, at: firedAt)
        guard !fresh.isEmpty else { return }
        startBluetoothYield(source: .deviceList, count: fresh.count, firedAt: firedAt)
    }

    private func handleDefaultOutput(_ device: AudioOutputDeviceInfo?, firedAt: Date) {
        guard !isShutDown else { return }
        let fresh = bluetoothMerger.ingestDefaultOutput(device, at: firedAt)
        guard !fresh.isEmpty else { return }
        startBluetoothYield(source: .defaultOutput, count: fresh.count, firedAt: firedAt)
    }

    /// Starts (or extends, never shortens) the Bluetooth yield and moves the island right away.
    private func startBluetoothYield(source: BluetoothConnectSource, count: Int, firedAt: Date) {
        let now = Date()
        logNotchTrigger(
            event: "start",
            source: "bluetooth.\(source.rawValue)",
            at: firedAt,
            detail: "newBluetoothOutputs=\(count) mainActorDelay=\(NotchYieldPolicy.milliseconds(from: firedAt, to: now))ms"
        )
        if notchYieldReason == nil {
            lastYieldTrigger = ("bluetooth.\(source.rawValue)", firedAt)
        }
        let until = BluetoothAudioYield.yieldDeadline(appearedAt: firedAt, existing: bluetoothYieldUntil)
        bluetoothYieldUntil = until
        bluetoothExpiryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.bluetoothExpiryWorkItem = nil
            self.bluetoothYieldUntil = nil
            let end = Date()
            self.logNotchTrigger(event: "end", source: "bluetooth.timer", at: end)
            self.updateNotchYield(now: end, source: "bluetooth.timer")
        }
        bluetoothExpiryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until.timeIntervalSince(now)), execute: item)
        updateNotchYield(now: now, source: "bluetooth.\(source.rawValue)")
        // Look at the window list right away too, so the diagnostic log catches the HUD's window.
        applySignals(mode: .menuBarOnly)
    }

    /// The current default output device with its UID and transport type. Runs on `probeQueue`.
    private nonisolated static func defaultOutputDevice() -> AudioOutputDeviceInfo? {
        var addr = defaultOutputAddress
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return deviceInfo(id)
    }

    /// UID and transport type of one device. Runs on `probeQueue`.
    private nonisolated static func deviceInfo(_ id: AudioDeviceID) -> AudioOutputDeviceInfo {
        var transport: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(id, &transportAddr, 0, nil, &transportSize, &transport)

        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let uidString: String
        if AudioObjectGetPropertyData(id, &uidAddr, 0, nil, &uidSize, &uid) == noErr, let uid {
            uidString = uid.takeRetainedValue() as String
        } else {
            uidString = "device-\(id)"
        }
        return AudioOutputDeviceInfo(uid: uidString, transportType: transport)
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: notes the names (never the contents) of distributed
    /// notifications that look related to Focus, Bluetooth audio or Control Center, so a test run
    /// shows which public signals exist. Capped per launch; see `DistributedNotificationSniffer`.
    private func installDistributedNotificationSniffer() {
        guard notchDiagnostics != nil else { return }
        distNoteSnifferObserver = DistributedNotificationCenter.default().addObserver(
            forName: nil,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let name = note.name.rawValue
            let at = Date()
            Task { @MainActor [weak self] in
                self?.recordDistributedNotification(name, at: at)
            }
        }
    }

    private func recordDistributedNotification(_ name: String, at time: Date) {
        guard let notchDiagnostics, distNoteSniffer.shouldRecord(name, at: time) else { return }
        let line = DistributedNotificationSniffer.line(timestamp: NotchYieldPolicy.diagnosticTimestamp(time), name: name)
        Self.probeQueue.async { notchDiagnostics.append(line) }
    }

    /// Output-capable audio devices with their UID and transport type. Runs on `probeQueue`.
    private nonisolated static func listOutputDevices() -> [AudioOutputDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }

        var result: [AudioOutputDeviceInfo] = []
        for id in ids where id != 0 {
            var streamsAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamsAddr, 0, nil, &streamsSize) == noErr,
                  streamsSize > 0 else { continue }

            result.append(deviceInfo(id))
        }
        return result
    }

    /// `TOKENISLE_NOTCH_DIAG=1` only: writes a line when the top-centre windows or the yield
    /// reason change (owner, pid, layer, alpha, bounds; never window titles).
    private func logNotchDiagnostics(windows: [NotchWindowSample]?) {
        guard let notchDiagnostics else { return }
        let reason = notchYieldReason
        let list = windows ?? []
        let signature = NotchYieldPolicy.diagnosticLine(windows: list, reason: reason, timestamp: "")
        if windows != nil {
            guard signature != lastNotchDiagSignature else { return }
            lastNotchDiagSignature = signature
        }
        let stamp = NotchYieldPolicy.diagnosticTimestamp(Date())
        let line = windows == nil
            ? "\(stamp) yield changed -> \(reason?.rawValue ?? "none")"
            : NotchYieldPolicy.diagnosticLine(windows: list, reason: reason, timestamp: stamp)
        Self.probeQueue.async {
            notchDiagnostics.append(line)
        }
    }

    // MARK: - Low-Level Hardware / Window Probes

    /// Full-screen detection without any special permission: a settled Full-Screen Space shows up
    /// in the window list as a `WindowManager` "Fullscreen Backdrop" window covering the display
    /// (recognised by its window layer when the name is withheld, see `isFullscreenBackdropWindow`).
    /// While in one, the menu bar is hidden unless the app's title bar overlay has slid
    /// down or the pointer is at the very top edge (with hysteresis, see `evaluateMenuBarVisible`).
    ///
    /// Runs on `probeQueue`: the screen frame, primary display height and pointer position are
    /// read on the main actor by the caller and passed in, so nothing here touches `NSScreen` /
    /// `NSEvent` off the main thread.
    private nonisolated static func captureBuiltInMenuBarSnapshot(
        screenFrame: CGRect,
        primaryHeight: CGFloat,
        mouse: CGPoint
    ) -> (MenuBarProbeSnapshot, [NotchWindowSample]) {
        var samples: [NotchWindowSample] = []
        var hasFullscreenBackdrop = false
        var hasVisibleTitlebarOverlay = false
        let screenTopY = Self.quartzTopY(ofScreenFrame: screenFrame, primaryScreenHeight: primaryHeight)

        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            for w in list {
                guard let owner = w[kCGWindowOwnerName as String] as? String,
                      let b = w[kCGWindowBounds as String] as? [String: Double],
                      let x = b["X"], let y = b["Y"],
                      let width = b["Width"], let height = b["Height"] else {
                    continue
                }
                let layer = w[kCGWindowLayer as String] as? Int ?? -1
                let alpha = w[kCGWindowAlpha as String] as? Double ?? 0
                // Same pass collects owner / pid / layer / bounds for the notch activity check
                // (no window titles: those would need Screen Recording permission).
                if y <= screenTopY + 80 {
                    samples.append(NotchWindowSample(
                        ownerName: owner,
                        ownerPID: (w[kCGWindowOwnerPID as String] as? Int).map { Int32(truncatingIfNeeded: $0) } ?? -1,
                        layer: layer,
                        alpha: alpha,
                        bounds: CGRect(x: x, y: y, width: width, height: height)
                    ))
                }
                let midX = x + width * 0.5
                guard Self.isFullscreenBackdropSettled(backdropMidX: midX, screenMidX: screenFrame.midX) else { continue }

                if Self.isFullscreenBackdropWindow(
                    owner: owner,
                    windowName: w[kCGWindowName as String] as? String,
                    windowLayer: layer,
                    bounds: CGRect(x: x, y: y, width: width, height: height),
                    screenFrame: screenFrame,
                    screenTopY: screenTopY
                ) {
                    hasFullscreenBackdrop = true
                }

                if layer == 0, alpha > 0.05,
                   Self.isFullscreenTitlebarOverlay(
                       windowY: y, width: width, height: height,
                       screenTopY: screenTopY, screenWidth: screenFrame.width
                   ) {
                    hasVisibleTitlebarOverlay = true
                }
            }
        }

        let distFromTop: CGFloat? = (mouse.x >= screenFrame.minX && mouse.x <= screenFrame.maxX
            && mouse.y >= screenFrame.minY && mouse.y <= screenFrame.maxY + 2)
            ? max(0, screenFrame.maxY - mouse.y)
            : nil

        let snapshot = MenuBarProbeSnapshot(
            hasFullscreenBackdrop: hasFullscreenBackdrop,
            hasVisibleFullscreenTitlebarOverlay: hasVisibleTitlebarOverlay,
            mouseDistanceFromTop: distFromTop
        )
        return (snapshot, samples)
    }

    private nonisolated static func isAudioDeviceRunning(input: Bool) -> Bool {
        var devID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s1 = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        guard s1 == noErr, devID != 0 else { return false }

        var isRunning: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s2 = AudioObjectGetPropertyData(devID, &runAddr, 0, nil, &size, &isRunning)
        return s2 == noErr && isRunning != 0
    }

    private nonisolated static func isAnyInputAudioDeviceRunning() -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else {
            return isAudioDeviceRunning(input: true)
        }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else {
            return isAudioDeviceRunning(input: true)
        }
        for id in ids where id != 0 {
            var streamsAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamsAddr, 0, nil, &streamsSize) == noErr,
                  streamsSize > 0 else { continue }
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(id, &runAddr, 0, nil, &runSize, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }

    private nonisolated static func isAnyCameraRunning() -> Bool {
        var prop = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, dataSize, &dataUsed, &devices) == noErr else {
            return false
        }
        for dev in devices {
            var runProp = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            var running: UInt32 = 0
            var runUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(dev, &runProp, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runUsed, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }
}

/// Reports whether the system's Now Playing app is actually playing: the thing that puts a media
/// island in the cutout.
///
/// macOS only answers MediaRemote queries from Apple-signed processes, so an ad-hoc signed app
/// always hears "not playing". The query therefore runs inside `/usr/bin/osascript` (Apple-signed),
/// as one long-lived child that prints a line when the state changes plus a heartbeat every 5s.
/// The child exits by itself when this app is gone.
final class NowPlayingHelper: @unchecked Sendable {
    private static let script = """
    ObjC.import("AppKit");
    function run(argv) {
        const parentPid = parseInt(argv[0], 10);
        $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework/").load;
        const Request = $.NSClassFromString("MRNowPlayingRequest");
        let last = null;
        let beats = 0;
        while (true) {
            if ($.NSRunningApplication.runningApplicationWithProcessIdentifier(parentPid).isNil()) { return; }
            let playing = false;
            try { playing = !!Request.localIsPlaying; } catch (e) { console.log("E"); return; }
            let hasItem = false;
            try { hasItem = !Request.localNowPlayingItem.isNil(); } catch (e) { hasItem = false; }
            const state = playing ? "2" : (hasItem ? "1" : "0");
            beats += 1;
            if (state !== last || beats >= 10) { console.log(state); last = state; beats = 0; }
            delay(0.5);
        }
    }
    """

    private let onChange: @Sendable (NowPlayingState?) -> Void
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    /// Exits in a row that came too soon after their launch (see `NowPlayingRestartPolicy`).
    private var quickFailureCount = 0
    private var launchedAt: TimeInterval = 0
    private var pending = Data()

    init(onChange: @escaping @Sendable (NowPlayingState?) -> Void) {
        self.onChange = onChange
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, process == nil else { return }
        launchedAt = ProcessInfo.processInfo.systemUptime

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-l", "JavaScript", "-e", Self.script, String(ProcessInfo.processInfo.processIdentifier)]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardError = pipe // JXA's console.log writes here, unbuffered

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else { return }
            self.consume(chunk)
        }
        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            self?.handleExit()
        }
        do {
            try proc.run()
            process = proc
        } catch {
            onChange(nil)
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        let proc = process
        process = nil
        lock.unlock()
        proc?.terminate()
    }

    private func consume(_ chunk: Data) {
        lock.lock()
        pending.append(chunk)
        let parsed = NowPlayingOutputParser.drain(&pending)
        lock.unlock()
        if let latest = parsed {
            onChange(latest)
        }
    }

    private func handleExit() {
        lock.lock()
        process = nil
        pending.removeAll()
        let uptime = ProcessInfo.processInfo.systemUptime - launchedAt
        quickFailureCount = NowPlayingRestartPolicy.failureCount(afterExitWithUptime: uptime, previous: quickFailureCount)
        let delay = stopped ? nil : NowPlayingRestartPolicy.restartDelay(forConsecutiveFailures: quickFailureCount)
        lock.unlock()
        // Unknown from here on: the monitor falls back to its CoreAudio guess.
        onChange(nil)
        if let delay {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.start()
            }
        }
    }
}

/// 057: `TOKENISLE_NOTCH_DIAG=1` line for each Now Playing state the helper reports, so a
/// "the island does not move aside for player X" report shows whether Tokenisle heard "playing".
/// The helper only answers for whatever app macOS itself treats as Now Playing; there is no
/// per-app list anywhere (the same answer puts the system's own music island in the cutout).
public enum NowPlayingDiagnostics {
    public static func line(timestamp: String, state: NowPlayingState?) -> String {
        let text: String
        switch state {
        case .playing: text = "playing (music bubble)"
        case .pausedWithItem: text = "pausedWithItem (centre after the pause wait)"
        case .inactive: text = "inactive (centre)"
        case .none: text = "unknown (helper not answering; CoreAudio fallback)"
        }
        return "\(timestamp) nowPlaying -> \(text)"
    }
}

/// Turns the helper's stderr into Now Playing states.
public enum NowPlayingOutputParser {
    /// A line longer than this without a newline is garbage; it is dropped rather than buffered.
    public static let maxPendingBytes = 4096

    /// Consumes every complete line in `buffer` (leaving a trailing partial line in place) and
    /// returns the last meaningful report: `.some(state)` for "2"/"1"/"0", `.some(nil)` when the
    /// helper reported an error or printed something unknown, or `nil` when nothing new was said
    /// (only blank lines, or no complete line yet).
    public static func drain(_ buffer: inout Data) -> NowPlayingState?? {
        var latest: NowPlayingState??
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            switch parseLine(lineData) {
            case .blank: continue
            case .state(let state): latest = .some(state)
            case .unknown: latest = .some(nil)
            }
        }
        if buffer.count > maxPendingBytes {
            buffer.removeAll()
            latest = .some(nil)
        }
        return latest
    }

    public enum Line: Equatable {
        case blank
        case state(NowPlayingState)
        case unknown
    }

    public static func parseLine(_ data: Data) -> Line {
        // Invalid UTF-8 decodes lossily instead of failing, so odd bytes never crash or stall parsing.
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch text {
        case "": return .blank
        case "2": return .state(.playing)
        case "1": return .state(.pausedWithItem)
        case "0": return .state(.inactive)
        default: return .unknown
        }
    }
}

/// When to relaunch the Now Playing helper after it exits.
///
/// A helper that ran for a while and then died (killed, system update) is relaunched after a short
/// wait. One that keeps dying right after launch backs off exponentially and is given up on after
/// `maxQuickFailures` attempts, so a broken helper can never spin up `osascript` in a tight loop.
public enum NowPlayingRestartPolicy {
    /// Running at least this long counts as a healthy run and resets the failure count.
    public static let healthyUptime: TimeInterval = 60
    public static let baseDelay: TimeInterval = 5
    public static let maxDelay: TimeInterval = 300
    public static let maxQuickFailures = 6

    public static func failureCount(afterExitWithUptime uptime: TimeInterval, previous: Int) -> Int {
        uptime >= healthyUptime ? 1 : previous + 1
    }

    /// Seconds to wait before the next launch, or nil to stop trying.
    /// 1 -> 5s, 2 -> 10s, 3 -> 20s, 4 -> 40s, 5 -> 80s, 6 -> 160s, then give up.
    public static func restartDelay(forConsecutiveFailures failures: Int) -> TimeInterval? {
        guard failures >= 1, failures <= maxQuickFailures else { return failures < 1 ? baseDelay : nil }
        return min(maxDelay, baseDelay * pow(2, Double(failures - 1)))
    }
}
