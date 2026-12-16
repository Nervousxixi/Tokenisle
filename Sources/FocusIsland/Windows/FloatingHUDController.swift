import AppKit
import SwiftUI
import Combine
import QuartzCore
import TokenisleCore

private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingHUDViewModel: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var dockEdge: DockEdge = .bottomLeft
    @Published var isPinned: Bool = false
    @Published var invisibleWhenIdle: Bool = false
    /// How the docked HUD looks while collapsed.
    @Published var style: EdgeHUDStyle = .minimalStrip
    /// Side glass dock: the platform ring whose detail card is showing.
    @Published var hoveredPlatform: AIPlatform?
    /// Side glass dock: slid into the screen edge, only its alert strip showing.
    @Published var isDockTucked: Bool = false
    /// Side glass dock: how far below the window's top the dock is drawn while the window is
    /// still the dashboard's size, so it fades in exactly where it ends up once the window shrinks.
    @Published var dockTopInset: CGFloat = 0
    /// Settings is moving the docked HUD right now: show it even where it would hide (tucked
    /// dock, invisible strip), so the user sees where it goes.
    @Published var isPlacementPreview: Bool = false
    /// Collapsed sidebar or edge strip is currently being dragged directly.
    @Published var isDraggingDock: Bool = false
    /// Collapsed sidebar has peeled off the screen edge into a floating pill.
    @Published var isDetachedDock: Bool = false
}

/// The `SurfaceSettings` fields the edge panel reacts to.
private struct FloatingHUDSurfaceFields: Equatable {
    let show: Bool
    let invisibleEdge: Bool
    let style: EdgeHUDStyle
    let stripWidth: Double
    let side: EdgeDockSide
    let verticalPosition: Double
    /// The rings of the side glass dock; their count sets its height.
    let dockPlatforms: [AIPlatform]
    let dockAutoHide: Bool
    /// Width of the window left on the edge while the dock is tucked (follows the strip's look).
    let tuckedWidth: CGFloat
    /// The strip's length as a share of the dock's height: the tucked window is only that tall.
    let tuckedLengthFraction: Double

    init(_ surfaces: SurfaceSettings) {
        show = surfaces.showFloatingHUD
        invisibleEdge = surfaces.effectiveFloatingHUDInvisibleEdge
        style = surfaces.floatingHUDStyle
        // Clamped (never NaN), so `removeDuplicates` can compare them.
        stripWidth = surfaces.effectiveFloatingHUDStripWidth
        side = surfaces.floatingHUDEdgeSide
        verticalPosition = surfaces.effectiveFloatingHUDVerticalPosition
        dockPlatforms = surfaces.sideDockPlatforms
        dockAutoHide = surfaces.effectiveSideDockAutoHide
        tuckedWidth = EdgeSnapGeometry.sideDockTuckedWidth(style: surfaces.tuckedStripStyle, size: surfaces.tuckedStripSize)
        tuckedLengthFraction = surfaces.tuckedStripLength.fraction
    }
}

private struct HUDCardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct FloatingHUDContainerView: View {
    @ObservedObject var vm: FloatingHUDViewModel
    // Passed through only: `MainDashboardView`, `EdgeStripView` and `SideGlassDockView` observe
    // these themselves, so the container does not re-render on every timer tick or settings change.
    let timerStore: TimerStore
    let themeManager: ThemeManager
    let usageCoordinator: UsageCoordinator

    let onTogglePin: () -> Void
    let onOpenSettings: () -> Void
    let onConnectPlatform: (AIPlatform) -> Void
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void
    let onOpenHistory: () -> Void
    let onOpenFullScreenFocus: () -> Void
    let onMeasuredHeight: (CGFloat) -> Void
    let onOpenDashboard: () -> Void
    let onHoverPlatform: (AIPlatform, CGFloat) -> Void
    let onCollapsedDragChanged: () -> Void
    let onCollapsedDragEnded: () -> Void

    var body: some View {
        let showCard = vm.isExpanded || vm.dockEdge == .none
        // The side glass dock's dashboard is top-aligned with the dock (the strip's grows up from
        // the bottom), so the dock is laid out from the top while the window is still large.
        let topAligned = vm.style.isSideDock && vm.dockEdge.isDocked
        let alignment: Alignment = vm.dockEdge.isLeftSide
            ? (topAligned ? .topLeading : .bottomLeading)
            : (topAligned ? .topTrailing : .bottomTrailing)
        let anchor: UnitPoint = vm.dockEdge.isLeftSide
            ? (topAligned ? .topLeading : .bottomLeading)
            : (topAligned ? .topTrailing : .bottomTrailing)

        ZStack(alignment: alignment) {
            if showCard {
                MainDashboardView(
                    timerStore: timerStore,
                    themeManager: themeManager,
                    usageCoordinator: usageCoordinator,
                    style: .liquidGlass,
                    includeShadowPadding: true,
                    isPinned: vm.isPinned,
                    showPinButton: true,
                    onTogglePin: onTogglePin,
                    onOpenSettings: onOpenSettings,
                    onConnectPlatform: onConnectPlatform,
                    onDragChanged: { _ in onDragChanged() },
                    onDragEnded: onDragEnded,
                    onOpenHistory: onOpenHistory,
                    onOpenFullScreenFocus: onOpenFullScreenFocus
                )
                // The dashboard re-renders only when its own inputs or observed objects change,
                // not when the container does (hover, dock edge, pin).
                .equatable()
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: HUDCardHeightKey.self, value: proxy.size.height)
                    }
                )
                .onPreferenceChange(HUDCardHeightKey.self) { measured in
                    guard measured > 0 else { return }
                    onMeasuredHeight(measured)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: anchor)))
            } else if vm.style.isSideDock {
                // Tucked, the window shrinks to a sliver on the edge: the dock slides out past the
                // edge first, and back in only after the window has grown again (the controller).
                let panelW = EdgeSnapGeometry.sideDockPanelWidth(for: vm.style)
                let slide = vm.dockEdge.isLeftSide ? -panelW : panelW
                ZStack(alignment: alignment) {
                    SideGlassDockView(
                        timerStore: timerStore,
                        themeManager: themeManager,
                        usageCoordinator: usageCoordinator,
                        edge: vm.dockEdge,
                        hoveredPlatform: vm.hoveredPlatform,
                        isDragging: vm.isDraggingDock,
                        isDetached: vm.isDetachedDock,
                        dockStyle: vm.style,
                        onOpenDashboard: onOpenDashboard,
                        onHoverPlatform: onHoverPlatform
                    )
                    .offset(x: vm.isDockTucked ? slide : 0)
                    .opacity(vm.isDockTucked ? 0 : 1)
                    .allowsHitTesting(!vm.isDockTucked)

                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { _ in onCollapsedDragChanged() }
                        .onEnded { _ in onCollapsedDragEnded() }
                )
                .padding(.top, vm.dockTopInset)
                .transition(.opacity)
            } else {
                EdgeStripView(
                    timerStore: timerStore,
                    themeManager: themeManager,
                    edge: vm.dockEdge,
                    invisibleWhenIdle: vm.invisibleWhenIdle && !vm.isPlacementPreview
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { _ in onCollapsedDragChanged() }
                        .onEnded { _ in onCollapsedDragEnded() }
                )
                .transition(.opacity)
            }
        }
        // `minWidth: 0`: the tucked dock's window is a few points wide while the dock it slid out of
        // is still laid out at full width. Without it that width became the root's minimum, the
        // hosting view laid the content out from its left edge, and the strip on the right ended
        // up outside the window (it flashed during the slide, then vanished).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: alignment)
        // Centred in the window, not laid out with the dock: tucked, the window is only as tall
        // as the strip and centred on the dock, so the strip stays put when it shrinks.
        .overlay(alignment: vm.dockEdge.isLeftSide ? .leading : .trailing) {
            if !showCard, vm.style.isSideDock {
                SideDockTuckedStrip(themeManager: themeManager, usageCoordinator: usageCoordinator, edge: vm.dockEdge)
                    .opacity(vm.isDockTucked ? 1 : 0)
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { _ in onCollapsedDragChanged() }
                            .onEnded { _ in onCollapsedDragEnded() }
                    )
                    .allowsHitTesting(vm.isDockTucked)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: showCard)
    }
}

/// The screen-edge entry point: a floating panel that can be dragged anywhere, or docked to the
/// left/right edge where it shrinks and comes back on demand. Docked, it is either a thin strip
/// that slides the dashboard out on hover (`.minimalStrip`), or a frosted dock with one usage ring
/// per AI platform (`.sideGlassDock`): hovering a ring shows that platform's detail card in a
/// second small panel, clicking the top badge opens the dashboard.
///
/// Its position, docked edge, pin state and docked display are saved to `hud_state.json` (see
/// `PersistedHUDState` and `EdgeSnapGeometry` in TokenisleCore). The docked side and vertical
/// position are mirrored into `SurfaceSettings` so Settings can show and change them.
@MainActor
final class FloatingHUDController: NSObject {
    private let timerStore: TimerStore
    private let themeManager: ThemeManager
    private let usageCoordinator: UsageCoordinator
    private let paths: PersistencePaths
    private let onOpenSettings: () -> Void
    private let onConnectPlatform: (AIPlatform) -> Void
    private let onOpenHistory: () -> Void
    private let onToggleFullScreenFocus: () -> Void

    private let vm = FloatingHUDViewModel()
    private var panel: FloatingHUDPanel?

    private var anchorRatio: CGFloat = 0.0
    private var freeOrigin: CGPoint? = nil
    /// Where a docked HUD lives; without it a HUD docked on an external display jumped back to
    /// the built-in one the moment it was released.
    private var dockScreenID: String?
    private enum SidebarMotionPhase {
        case idle
        case dragging
        case settling
    }

    private var isDragging: Bool = false
    private var dragStartMouse: CGPoint?
    private var dragStartWindowOrigin: CGPoint?
    private var pushedDragCursor: Bool = false
    private var didJustFinishDockDrag: Bool = false
    private var motionPhase: SidebarMotionPhase = .idle
    private var dragDisplayLink: CADisplayLink?
    private var lastDisplayLinkTimestamp: CFTimeInterval = 0
    private var dragGrabOffset: CGPoint = .zero
    private var dragPanelSize: CGSize = .zero
    private var springPosition: CGPoint = .zero
    private var springVelocity: CGPoint = .zero
    private var settleTarget: CGPoint = .zero
    private var lastMouseSample: CGPoint = .zero
    private var pointerVelocity: CGPoint = .zero

    private var collapseWorkItem: DispatchWorkItem?
    private var shrinkWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    private var cardSize = CGSize(width: EdgeSnapGeometry.expandedHUDWidth, height: 540)

    // Side glass dock
    /// The platforms the dock shows a ring for, top to bottom.
    private var dockPlatforms: [AIPlatform] = []
    private var tuckedWidth: CGFloat = EdgeSnapGeometry.sideDockTuckedWidth
    private var tuckedLengthFraction: Double = TuckedStripLength.medium.fraction
    /// The platform whose detail card is showing or fading in (nil once it starts to hide).
    private var detailShownPlatform: AIPlatform?
    /// The platform detail card's own small window, beside the hovered ring. Created on first use.
    private var detailPanel: FloatingHUDPanel?
    private var detailHost: FirstMouseHostingView<SidePlatformDetailCard>?
    private var detailDismissWorkItem: DispatchWorkItem?
    private var detailOrderOutWorkItem: DispatchWorkItem?
    private var hudSaveWorkItem: DispatchWorkItem?
    private var dockTuckWorkItem: DispatchWorkItem?
    private var dockTuckShrinkWorkItem: DispatchWorkItem?
    /// Ends the placement preview (`previewDockPlacement`) once Settings stops moving the HUD.
    private var placementPreviewWorkItem: DispatchWorkItem?
    /// The window is the sliver on the edge (set once the dock has slid out; `vm.isDockTucked`
    /// drives the slide itself).
    private var isDockWindowTucked = false

    init(
        timerStore: TimerStore,
        themeManager: ThemeManager,
        usageCoordinator: UsageCoordinator,
        paths: PersistencePaths = PersistencePaths(),
        onOpenSettings: @escaping () -> Void,
        onConnectPlatform: @escaping (AIPlatform) -> Void,
        onOpenHistory: @escaping () -> Void = {},
        onToggleFullScreenFocus: @escaping () -> Void = {}
    ) {
        self.timerStore = timerStore
        self.themeManager = themeManager
        self.usageCoordinator = usageCoordinator
        self.paths = paths
        self.onOpenSettings = onOpenSettings
        self.onConnectPlatform = onConnectPlatform
        self.onOpenHistory = onOpenHistory
        self.onToggleFullScreenFocus = onToggleFullScreenFocus
        super.init()

        loadHUDState()
        vm.invisibleWhenIdle = themeManager.surfaces.effectiveFloatingHUDInvisibleEdge
        vm.style = themeManager.surfaces.floatingHUDStyle
        dockPlatforms = themeManager.surfaces.sideDockPlatforms
        let initialFields = FloatingHUDSurfaceFields(themeManager.surfaces)
        tuckedWidth = initialFields.tuckedWidth
        tuckedLengthFraction = initialFields.tuckedLengthFraction
        if vm.isPinned || vm.dockEdge == .none {
            vm.isExpanded = true
        }
        // Where the HUD was last docked wins at launch: an existing `hud_state.json` must not be
        // overridden by the default side / position of settings that never held them.
        pushDockPlacementToSettings()
        setupPanel()
        bindState()
        applyCurrentPanelFrame()
    }

    private func setupPanel() {
        let p = makePanel(contentRect: NSRect(x: 0, y: 77, width: EdgeSnapGeometry.hitZoneThickness, height: EdgeSnapGeometry.hitZoneLength))

        let tracker = HUDTrackingView(frame: p.contentView?.bounds ?? .zero)
        tracker.autoresizingMask = [.width, .height]
        tracker.onHoverChanged = { [weak self] hovering in
            self?.handleHover(hovering)
        }
        tracker.onPointerMoved = { [weak self] distanceFromTop in
            self?.handleDockPointer(distanceFromTop: distanceFromTop)
        }

        let root = FloatingHUDContainerView(
            vm: vm,
            timerStore: timerStore,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            onTogglePin: { [weak self] in self?.togglePin() },
            onOpenSettings: onOpenSettings,
            onConnectPlatform: onConnectPlatform,
            onDragChanged: { [weak self] in self?.handleDragChanged() },
            onDragEnded: { [weak self] in self?.handleDragEnded() },
            onOpenHistory: onOpenHistory,
            onOpenFullScreenFocus: onToggleFullScreenFocus,
            onMeasuredHeight: { [weak self] measured in self?.handleMeasuredCardHeight(measured) },
            onOpenDashboard: { [weak self] in self?.openDashboardFromDock() },
            // The ring's centre is not needed: the dock's layout is fixed, so the controller works
            // it out from the platform's index (same numbers, `EdgeSnapGeometry.sideDockItemMidY`).
            onHoverPlatform: { [weak self] platform, _ in self?.showDetail(for: platform) },
            onCollapsedDragChanged: { [weak self] in self?.handleCollapsedDragChanged() },
            onCollapsedDragEnded: { [weak self] in self?.handleCollapsedDragEnded() }
        )
        // First click counts even while another app is in front (same as the island): a plain
        // NSHostingView spent it on making the panel key, so buttons needed a second click.
        let host = FirstMouseHostingView(rootView: root)
        host.frame = tracker.bounds
        host.autoresizingMask = [.width, .height]
        tracker.addSubview(host)

        // The panel's content view (and its subview tree) is retained by the panel itself.
        p.contentView = tracker
        p.orderFrontRegardless()

        self.panel = p
    }

    private func makePanel(contentRect: NSRect) -> FloatingHUDPanel {
        let p = FloatingHUDPanel(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = false
        return p
    }

    private func bindState() {
        // Only the fields this panel uses; other settings (language, shortcuts, refresh
        // interval…) do not republish the view model or re-order the panel.
        // `DispatchQueue.main` rather than `RunLoop.main`: the latter waits for the default run
        // loop mode, so dragging a Settings slider would only move the HUD on mouse-up.
        themeManager.$surfaces
            .map { FloatingHUDSurfaceFields($0) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fields in
                guard let self else { return }
                if self.vm.invisibleWhenIdle != fields.invisibleEdge {
                    self.vm.invisibleWhenIdle = fields.invisibleEdge
                }
                if self.vm.style != fields.style {
                    self.hideDetailPanel(animated: false)
                    self.vm.style = fields.style
                }
                self.dockPlatforms = fields.dockPlatforms
                let tuckedSizeChanged = self.tuckedWidth != fields.tuckedWidth
                    || self.tuckedLengthFraction != fields.tuckedLengthFraction
                self.tuckedWidth = fields.tuckedWidth
                self.tuckedLengthFraction = fields.tuckedLengthFraction
                if tuckedSizeChanged, self.isDockWindowTucked { self.applyCurrentPanelFrame() }
                if let hovered = self.vm.hoveredPlatform, !fields.dockPlatforms.contains(hovered) {
                    self.hideDetailPanel(animated: false)
                }
                if self.pullDockPlacementFromSettings(side: fields.side, position: fields.verticalPosition) {
                    self.previewDockPlacement()
                }
                if !self.dockAutoHideActive {
                    self.untuckDock()
                }
                self.applyCurrentPanelFrame()
            }
            .store(in: &cancellables)

        // The detail card's height follows its content (one or two quota windows, a sign-in hint).
        usageCoordinator.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.vm.hoveredPlatform != nil, self.detailPanel?.isVisible == true else { return }
                self.layoutDetailPanel()
            }
            .store(in: &cancellables)

        // Display plugged / unplugged or resolution changed: re-anchor to the current screens so the
        // HUD is not left on a display that no longer exists. Screens can still be settling when the
        // notification arrives, so it is applied once more shortly after.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleScreenParametersChanged()
            }
            .store(in: &cancellables)
    }

    private var screenResyncWorkItem: DispatchWorkItem?

    private func handleScreenParametersChanged() {
        guard !isDragging else { return }
        applyCurrentPanelFrame()
        screenResyncWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isDragging else { return }
            self.applyCurrentPanelFrame()
        }
        screenResyncWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    // MARK: - Docked side / vertical position <-> Settings

    /// After a drag (and at launch): writes where the HUD is docked into
    /// `surfaces.floatingHUDEdgeSide` / `floatingHUDVerticalPosition`. Nothing is written when
    /// they already match, so the settings sink does not bounce it back.
    private func pushDockPlacementToSettings() {
        guard let side = EdgeDockSide(dockEdge: vm.dockEdge) else { return }
        let position = EdgeSnapGeometry.verticalPosition(edge: vm.dockEdge, anchorRatio: anchorRatio)
        var surfaces = themeManager.surfaces
        guard surfaces.floatingHUDEdgeSide != side
            || abs(surfaces.floatingHUDVerticalPosition - position) > 0.0005 else { return }
        surfaces.floatingHUDEdgeSide = side
        surfaces.floatingHUDVerticalPosition = position
        themeManager.surfaces = surfaces
    }

    /// Settings changed the side or the position: the docked HUD moves there. A free-floating HUD
    /// stays where the user put it (its next dock writes the settings again).
    /// Returns true when the HUD moved.
    @discardableResult
    private func pullDockPlacementFromSettings(side: EdgeDockSide, position: Double) -> Bool {
        guard motionPhase == .idle, !isDragging, let currentSide = EdgeDockSide(dockEdge: vm.dockEdge) else { return false }
        let currentPosition = EdgeSnapGeometry.verticalPosition(edge: vm.dockEdge, anchorRatio: anchorRatio)
        guard side != currentSide || abs(position - currentPosition) > 0.0005 else { return false }
        // A plain edge, so the position applies (corner edges are pinned to the bottom / top).
        vm.dockEdge = side.dockEdge
        anchorRatio = CGFloat(position)
        scheduleSaveHUDState()
        return true
    }

    /// Settings moved the docked HUD: it shows at its new spot while the side or the slider keeps
    /// changing — the dock slides out of the edge, an invisible strip appears — and goes back to
    /// hiding 1.5 s after the last change (the dock only if the pointer is not on it).
    private func previewDockPlacement() {
        guard themeManager.surfaces.showFloatingHUD, vm.dockEdge.isDocked, !vm.isExpanded else { return }
        if !vm.isPlacementPreview { vm.isPlacementPreview = true }
        if dockAutoHideActive { untuckDock() }
        placementPreviewWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.placementPreviewWorkItem = nil
            self.vm.isPlacementPreview = false
            self.scheduleDockTuck(delay: 0)
        }
        placementPreviewWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    /// A slider drag in Settings changes the position many times a second; the file is written
    /// once it settles.
    private func scheduleSaveHUDState() {
        hudSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveHUDState()
        }
        hudSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    // MARK: - Hover

    /// The collapsed side glass dock is what the panel shows right now.
    private var isShowingDock: Bool {
        themeManager.surfaces.showFloatingHUD
            && vm.style.isSideDock
            && vm.dockEdge.isDocked
            && !vm.isExpanded
            && !vm.isDockTucked
    }

    /// The side glass dock should slide into the edge once the pointer is away from it.
    private var dockAutoHideActive: Bool {
        themeManager.surfaces.effectiveSideDockAutoHide
            && themeManager.surfaces.showFloatingHUD
            && vm.style.isSideDock
            && vm.dockEdge.isDocked
            && !vm.isExpanded
    }

    private func handleHover(_ hovering: Bool) {
        guard motionPhase == .idle, !isDragging else { return }
        collapseWorkItem?.cancel()

        if hovering {
            if vm.isDockTucked {
                untuckDock()
                return
            }
            dockTuckWorkItem?.cancel()
            // The dock does not open on hover: its rings show detail cards (`handleDockPointer`)
            // and its badge opens the dashboard on click. A pending shrink back to the dock's
            // size must still run.
            if vm.style.isSideDock, vm.dockEdge.isDocked, !vm.isExpanded { return }
            shrinkWorkItem?.cancel()
            if !vm.isExpanded {
                // Expand transparent window immediately, then GPU-spring SwiftUI card out
                applyExpandedFrame()
                DispatchQueue.main.async { [weak self] in
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        self?.vm.isExpanded = true
                    }
                }
            }
        } else if isShowingDock {
            scheduleDetailDismiss()
            scheduleDockTuck()
        } else if vm.dockEdge.isDocked && !vm.isPinned {
            scheduleDockedCollapse(deferredForPopover: false)
        }
    }

    /// Folds the docked, unpinned panel back to its strip shortly after the pointer leaves.
    /// A popover opened from the panel (tags, custom minutes, quick colours) or a menu lives in its
    /// own window, so moving into it reads as "left the panel"; while one is open the fold waits,
    /// and runs once it closes unless the pointer is back over the panel.
    private func scheduleDockedCollapse(deferredForPopover: Bool) {
        collapseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isDragging, self.vm.dockEdge.isDocked, !self.vm.isPinned else { return }
            if self.hasOpenAuxiliaryPopoverOrMenu() {
                self.scheduleDockedCollapse(deferredForPopover: true)
                return
            }
            if deferredForPopover, let panel = self.panel, panel.frame.contains(NSEvent.mouseLocation) {
                return
            }
            self.prepareDockForCollapse()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                self.vm.isExpanded = false
            }
            let shrink = DispatchWorkItem { [weak self] in
                self?.applyCurrentPanelFrame()
            }
            self.shrinkWorkItem = shrink
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: shrink)
        }
        collapseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    /// The dashboard is about to fold back into the side glass dock while the window is still the
    /// dashboard's size: draw the dock where its own frame will be, so nothing moves when the
    /// window shrinks to it a moment later.
    private func prepareDockForCollapse() {
        guard vm.style.isSideDock, vm.dockEdge.isDocked, let panel else { return }
        let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
        let inset = EdgeSnapGeometry.sideDockTopInset(windowFrame: panel.frame, dockFrame: dockFrame(in: vis))
        if abs(vm.dockTopInset - inset) > 0.5 { vm.dockTopInset = inset }
    }

    /// A visible popover, menu or sheet window other than this panel (same test as
    /// `DynamicIslandPanelController.hasOpenAuxiliaryPopoverOrMenu`).
    private func hasOpenAuxiliaryPopoverOrMenu() -> Bool {
        NSApp.windows.contains { win in
            guard win !== panel, win !== detailPanel, win.isVisible else { return false }
            let cls = win.className
            return cls.contains("Popover") || cls.contains("Menu") || cls.contains("Sheet")
                || win is NSColorPanel || cls.contains("ColorPanel")
        }
    }

    // MARK: - Side glass dock: auto-hide

    /// Slides the dock into the screen edge shortly after the pointer left it and its detail card.
    /// Re-checked when it fires: a pointer back on the dock or card, or an open popover / menu,
    /// keeps it out (leaving them schedules it again).
    private func scheduleDockTuck(delay: TimeInterval = 0.6) {
        guard dockAutoHideActive, !vm.isDockTucked else { return }
        dockTuckWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.dockTuckWorkItem = nil
            guard self.dockAutoHideActive, !self.vm.isDockTucked, !self.isDragging, let panel = self.panel else { return }
            // Settings is still moving it; the preview's end schedules the tuck again.
            if self.placementPreviewWorkItem != nil { return }
            let mouse = NSEvent.mouseLocation
            if panel.frame.contains(mouse) { return }
            if let detail = self.detailPanel, detail.isVisible, detail.frame.contains(mouse) { return }
            if self.hasOpenAuxiliaryPopoverOrMenu() {
                self.scheduleDockTuck(delay: 0.5)
                return
            }
            self.tuckDock()
        }
        dockTuckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func tuckDock() {
        hideDetailPanel(animated: true)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            vm.isDockTucked = true
        }
        // The window shrinks to the sliver once the dock has slid out of it.
        dockTuckShrinkWorkItem?.cancel()
        let shrink = DispatchWorkItem { [weak self] in
            guard let self, self.vm.isDockTucked else { return }
            self.dockTuckShrinkWorkItem = nil
            self.isDockWindowTucked = true
            self.applyCurrentPanelFrame()
        }
        dockTuckShrinkWorkItem = shrink
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: shrink)
    }

    /// The window grows back to the dock first, then the dock slides out of the edge into it.
    private func untuckDock() {
        dockTuckWorkItem?.cancel()
        dockTuckWorkItem = nil
        dockTuckShrinkWorkItem?.cancel()
        dockTuckShrinkWorkItem = nil
        guard vm.isDockTucked || isDockWindowTucked else { return }
        isDockWindowTucked = false
        if let panel {
            let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
            let dock = dockFrame(in: vis)
            if panel.frame != dock { panel.setFrame(dock, display: true) }
        }
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                self?.vm.isDockTucked = false
            }
        }
    }

    // MARK: - Side glass dock: badge and detail card

    /// The dock's badge was clicked: the dashboard opens in place of the dock and folds back once
    /// the pointer leaves it, like the strip's hover card.
    private func openDashboardFromDock() {
        guard motionPhase == .idle, !isDragging, !didJustFinishDockDrag else { return }
        hideDetailPanel(animated: false)
        collapseWorkItem?.cancel()
        shrinkWorkItem?.cancel()
        guard !vm.isExpanded else { return }
        // The dock fades out where it is, even if the dashboard had to sit higher than it (dock near
        // the bottom of the screen). The inset is set before the window grows: set after it, the
        // resize's synchronous redraw showed the dock one frame at the window's top, then it jumped.
        if vm.style.isSideDock, vm.dockEdge.isDocked {
            let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
            let dock = dockFrame(in: vis)
            let target = EdgeSnapGeometry.sideDockExpandedHUDFrame(dockFrame: dock, edge: vm.dockEdge, cardSize: cardSize, visibleFrame: vis)
            let inset = EdgeSnapGeometry.sideDockTopInset(windowFrame: target, dockFrame: dock)
            if abs(vm.dockTopInset - inset) > 0.5 { vm.dockTopInset = inset }
        }
        applyExpandedFrame()
        prepareDockForCollapse()
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                self?.vm.isExpanded = true
            }
        }
    }

    /// The pointer moved inside the main panel, `distanceFromTop` below its top edge. Tracked in
    /// AppKit because SwiftUI's `onHover` stays silent while another app is active.
    private func handleDockPointer(distanceFromTop: CGFloat) {
        guard isShowingDock, motionPhase == .idle, !isDragging, let panel else { return }
        // Still the dashboard's size while the fold back to the dock is animating.
        guard abs(panel.frame.width - EdgeSnapGeometry.sideDockPanelWidth(for: vm.style)) < 1 else { return }
        if let index = EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: distanceFromTop, platformCount: dockPlatforms.count, style: vm.style),
           dockPlatforms.indices.contains(index) {
            showDetail(for: dockPlatforms[index])
        } else {
            scheduleDetailDismiss()
        }
    }

    private func showDetail(for platform: AIPlatform) {
        guard isShowingDock, motionPhase == .idle, !isDragging, !didJustFinishDockDrag, dockPlatforms.contains(platform) else { return }
        detailDismissWorkItem?.cancel()
        detailDismissWorkItem = nil
        detailOrderOutWorkItem?.cancel()
        detailOrderOutWorkItem = nil

        // Not "alpha is 1": during the 0.14 s fade-in it is below 1, and every mouse move then
        // rebuilt and re-laid out the card.
        let alreadyShown = vm.hoveredPlatform == platform
            && detailPanel?.isVisible == true
            && detailShownPlatform == platform
        guard !alreadyShown else { return }

        if vm.hoveredPlatform != platform {
            vm.hoveredPlatform = platform
        }
        layoutDetailPanel()
        guard let detail = detailPanel else { return }
        if !detail.isVisible {
            detail.alphaValue = 0
            detail.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            detail.animator().alphaValue = 1
        }
        detailShownPlatform = platform
    }

    private func makeDetailCard(platform: AIPlatform, pointerOffsetY: CGFloat) -> SidePlatformDetailCard {
        SidePlatformDetailCard(
            platform: platform,
            themeManager: themeManager,
            usageCoordinator: usageCoordinator,
            side: vm.dockEdge.isLeftSide ? .left : .right,
            pointerOffsetY: pointerOffsetY,
            onConnectPlatform: onConnectPlatform
        )
    }

    /// Sizes the detail panel to its card and puts it on the inner side of the dock, level with
    /// the hovered ring. Creates the panel on first use.
    private func layoutDetailPanel() {
        guard let panel,
              let platform = vm.hoveredPlatform,
              let index = dockPlatforms.firstIndex(of: platform) else { return }
        let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
        // The dock's own frame, not `panel.frame`, which may still be mid-change.
        let dockFrame = dockFrame(in: vis)
        let isLeft = vm.dockEdge.isLeftSide
        let pointerInset = SidePlatformDetailCard.shadowPadding + 20

        let host: FirstMouseHostingView<SidePlatformDetailCard>
        let detail: FloatingHUDPanel
        if let existingHost = detailHost, let existingPanel = detailPanel {
            host = existingHost
            detail = existingPanel
            host.rootView = makeDetailCard(platform: platform, pointerOffsetY: pointerInset)
        } else {
            let newPanel = makePanel(contentRect: NSRect(x: dockFrame.maxX, y: dockFrame.minY, width: 267, height: 180))
            // Above the dock so the card's shadow margin never hides behind it.
            newPanel.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            let tracker = HUDTrackingView(frame: newPanel.contentView?.bounds ?? .zero)
            tracker.autoresizingMask = [.width, .height]
            // Moving from the ring onto the card keeps it open; leaving the card closes it.
            tracker.onHoverChanged = { [weak self] hovering in
                guard let self else { return }
                if hovering {
                    self.detailDismissWorkItem?.cancel()
                    self.detailDismissWorkItem = nil
                } else {
                    self.scheduleDetailDismiss()
                    self.scheduleDockTuck()
                }
            }
            let newHost = FirstMouseHostingView(rootView: makeDetailCard(platform: platform, pointerOffsetY: pointerInset))
            newHost.frame = tracker.bounds
            newHost.autoresizingMask = [.width, .height]
            tracker.addSubview(newHost)
            newPanel.contentView = tracker
            detailPanel = newPanel
            detailHost = newHost
            host = newHost
            detail = newPanel
        }

        host.layoutSubtreeIfNeeded()
        var size = host.fittingSize
        if !(size.width.isFinite && size.height.isFinite) || size.width < 1 || size.height < 1 {
            size = CGSize(width: 267, height: 180)
        }
        let itemMidY = dockFrame.maxY - EdgeSnapGeometry.sideDockItemMidY(index: index, style: vm.style)
        let frame = EdgeSnapGeometry.sideDetailCardFrame(
            dockFrame: dockFrame,
            itemMidY: itemMidY,
            cardSize: size,
            isLeftSide: isLeft,
            visibleFrame: vis
        )
        // The card may have been pushed back onto the screen; the pointer still aims at the ring.
        let pointer = EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: frame, itemMidY: itemMidY, inset: pointerInset)
        host.rootView = makeDetailCard(platform: platform, pointerOffsetY: pointer)
        if detail.frame != frame {
            detail.setFrame(frame, display: true)
        }
    }

    /// Closes the detail card shortly after the pointer left the ring, unless it is on the card by
    /// then. One pending close at a time: pointer movement elsewhere on the dock must not keep
    /// pushing it back.
    private func scheduleDetailDismiss() {
        guard vm.hoveredPlatform != nil, detailDismissWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.detailDismissWorkItem = nil
            if let detail = self.detailPanel, detail.isVisible, detail.frame.contains(NSEvent.mouseLocation) {
                // On the card: its own tracking closes it when the pointer leaves.
                return
            }
            self.hideDetailPanel(animated: true)
        }
        detailDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }

    private func hideDetailPanel(animated: Bool) {
        detailShownPlatform = nil
        detailDismissWorkItem?.cancel()
        detailDismissWorkItem = nil
        detailOrderOutWorkItem?.cancel()
        detailOrderOutWorkItem = nil
        if vm.hoveredPlatform != nil {
            vm.hoveredPlatform = nil
        }
        guard let detail = detailPanel, detail.isVisible else { return }
        guard animated else {
            detail.alphaValue = 0
            detail.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            detail.animator().alphaValue = 0
        }
        let orderOut = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.detailOrderOutWorkItem = nil
            // Hovered again in the meantime: `showDetail` cancelled this, but be safe.
            guard self.vm.hoveredPlatform == nil else { return }
            self.detailPanel?.orderOut(nil)
        }
        detailOrderOutWorkItem = orderOut
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: orderOut)
    }

    // MARK: - Drag and pin

    private func handleDragChanged() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if !isDragging {
            isDragging = true
            dragStartMouse = mouse
            dragStartWindowOrigin = panel.frame.origin
            collapseWorkItem?.cancel()
            shrinkWorkItem?.cancel()
            hideDetailPanel(animated: false)
        }
        guard let startMouse = dragStartMouse, let startOrigin = dragStartWindowOrigin else { return }
        let dx = mouse.x - startMouse.x
        let dy = mouse.y - startMouse.y
        panel.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    private func handleDragEnded() {
        guard let panel else { return }
        isDragging = false
        dragStartMouse = nil
        dragStartWindowOrigin = nil

        let screen = screenContaining(point: NSEvent.mouseLocation) ?? DynamicIslandGeometry.preferredScreen() ?? NSScreen.main
        guard let screen else { return }
        let vis = screen.visibleFrame
        let snapped = EdgeSnapGeometry.evaluateSnap(windowFrame: panel.frame, visibleFrame: vis)

        if snapped.isDocked {
            vm.dockEdge = snapped
            anchorRatio = EdgeSnapGeometry.verticalAnchorRatio(for: panel.frame, visibleFrame: vis)
            freeOrigin = nil
            dockScreenID = Self.displayID(of: screen)
        } else {
            vm.dockEdge = .none
            freeOrigin = panel.frame.origin
            dockScreenID = nil
            vm.isExpanded = true
        }
        hudSaveWorkItem?.cancel()
        saveHUDState()
        // Settings follow the drag (side and bottom-to-top position).
        pushDockPlacementToSettings()
        applyCurrentPanelFrame()
    }

    private func popDragCursorIfNeeded() {
        guard pushedDragCursor else { return }
        pushedDragCursor = false
        NSCursor.pop()
    }

    private func startDragDisplayLink() {
        guard dragDisplayLink == nil, let view = panel?.contentView else { return }
        lastDisplayLinkTimestamp = 0
        let link = view.displayLink(target: self, selector: #selector(handleDragDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        dragDisplayLink = link
    }

    private func stopDragDisplayLink() {
        dragDisplayLink?.invalidate()
        dragDisplayLink = nil
        lastDisplayLinkTimestamp = 0
    }

    private func stopSidebarMotion() {
        stopDragDisplayLink()
        motionPhase = .idle
        isDragging = false
        vm.isDraggingDock = false
        vm.isDetachedDock = false
        popDragCursorIfNeeded()
    }

    private func handleCollapsedDragChanged() {
        guard let panel, !vm.isExpanded, vm.dockEdge.isDocked else { return }
        if motionPhase != .dragging {
            let mouse = NSEvent.mouseLocation
            let wasSettling = (motionPhase == .settling)
            isDragging = true
            motionPhase = .dragging
            vm.isDraggingDock = true
            collapseWorkItem?.cancel()
            shrinkWorkItem?.cancel()
            dockTuckWorkItem?.cancel()
            dockTuckWorkItem = nil
            dockTuckShrinkWorkItem?.cancel()
            dockTuckShrinkWorkItem = nil
            placementPreviewWorkItem?.cancel()
            placementPreviewWorkItem = nil
            vm.isPlacementPreview = false
            hideDetailPanel(animated: false)

            let startVis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
            if !wasSettling {
                if vm.style.isSideDock {
                    if vm.isDockTucked || isDockWindowTucked {
                        isDockWindowTucked = false
                        vm.isDockTucked = false
                    }
                    let dock = dockFrame(in: startVis)
                    if panel.frame != dock {
                        panel.setFrame(dock, display: true)
                    }
                }
                springPosition = panel.frame.origin
                springVelocity = .zero
                vm.isDetachedDock = false
            }

            dragPanelSize = vm.style.isSideDock
                ? CGSize(
                    width: EdgeSnapGeometry.sideDockPanelWidth(for: vm.style),
                    height: EdgeSnapGeometry.sideDockHeight(platformCount: dockPlatforms.count, style: vm.style)
                )
                : panel.frame.size
            dragGrabOffset = CGPoint(
                x: min(max(mouse.x - panel.frame.minX, 0), dragPanelSize.width),
                y: min(max(mouse.y - panel.frame.minY, 0), dragPanelSize.height)
            )
            lastMouseSample = mouse
            pointerVelocity = .zero
            if !pushedDragCursor {
                NSCursor.closedHand.push()
                pushedDragCursor = true
            }
            startDragDisplayLink()
        }
    }

    private func handleCollapsedDragEnded() {
        guard motionPhase == .dragging, panel != nil else { return }
        isDragging = false
        popDragCursorIfNeeded()
        didJustFinishDockDrag = true
        DispatchQueue.main.async { [weak self] in
            self?.didJustFinishDockDrag = false
        }

        let projectedPoint = CGPoint(
            x: springPosition.x + dragPanelSize.width * 0.5 + pointerVelocity.x * 0.16,
            y: springPosition.y + dragPanelSize.height * 0.5 + pointerVelocity.y * 0.10
        )
        guard let screen = screenContaining(point: projectedPoint)
            ?? screenContaining(point: NSEvent.mouseLocation)
            ?? currentTargetScreen()
            ?? NSScreen.main else {
            stopSidebarMotion()
            applyCurrentPanelFrame()
            return
        }

        let placement = EdgeSnapGeometry.sidebarReleaseTarget(
            position: springPosition,
            velocity: pointerVelocity,
            panelSize: dragPanelSize,
            visibleFrame: screen.visibleFrame
        )
        vm.dockEdge = placement.edge
        anchorRatio = placement.anchorRatio
        dockScreenID = Self.displayID(of: screen)
        freeOrigin = nil
        settleTarget = placement.frame.origin
        springVelocity = CGPoint(
            x: min(max(pointerVelocity.x * 0.65 + springVelocity.x * 0.35, -2600), 2600),
            y: min(max(pointerVelocity.y * 0.65 + springVelocity.y * 0.35, -2200), 2200)
        )
        motionPhase = .settling
        hudSaveWorkItem?.cancel()
        saveHUDState()
        pushDockPlacementToSettings()
        startDragDisplayLink()
    }

    @objc private func handleDragDisplayLink(_ link: CADisplayLink) {
        guard let panel else {
            stopSidebarMotion()
            return
        }
        let dt: CGFloat
        if lastDisplayLinkTimestamp == 0 {
            dt = 1.0 / 120.0
        } else {
            dt = min(max(CGFloat(link.timestamp - lastDisplayLinkTimestamp), 1.0 / 240.0), 1.0 / 30.0)
        }
        lastDisplayLinkTimestamp = link.timestamp

        switch motionPhase {
        case .idle:
            stopDragDisplayLink()
        case .dragging:
            let mouse = NSEvent.mouseLocation
            let alpha = min(1, dt * 18)
            let instVx = (mouse.x - lastMouseSample.x) / dt
            let instVy = (mouse.y - lastMouseSample.y) / dt
            pointerVelocity = CGPoint(
                x: pointerVelocity.x + (instVx - pointerVelocity.x) * alpha,
                y: pointerVelocity.y + (instVy - pointerVelocity.y) * alpha
            )
            lastMouseSample = mouse

            guard let screen = screenContaining(point: mouse) ?? currentTargetScreen() ?? NSScreen.main else { return }
            let target = EdgeSnapGeometry.sidebarDragTarget(
                mouseLocation: mouse,
                grabOffset: dragGrabOffset,
                panelSize: dragPanelSize,
                visibleFrame: screen.visibleFrame,
                currentEdge: vm.dockEdge,
                currentlyDetached: vm.isDetachedDock
            )
            let stepped = EdgeSnapGeometry.stepSidebarSpring(
                position: springPosition,
                velocity: springVelocity,
                target: target.origin,
                stiffness: 680,
                damping: 50,
                dt: dt
            )
            springPosition = stepped.position
            springVelocity = stepped.velocity
            if vm.dockEdge != target.edge {
                vm.dockEdge = target.edge
            }
            if vm.isDetachedDock != target.isDetached {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                    vm.isDetachedDock = target.isDetached
                }
            }
            panel.setFrameOrigin(springPosition)
        case .settling:
            let stepped = EdgeSnapGeometry.stepSidebarSpring(
                position: springPosition,
                velocity: springVelocity,
                target: settleTarget,
                stiffness: 300,
                damping: 29,
                dt: dt
            )
            springPosition = stepped.position
            springVelocity = stepped.velocity
            if vm.isDetachedDock && abs(springPosition.x - settleTarget.x) < 36 {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                    vm.isDetachedDock = false
                }
            }
            panel.setFrameOrigin(springPosition)
            if EdgeSnapGeometry.isSidebarSpringSettled(
                position: springPosition,
                velocity: springVelocity,
                target: settleTarget
            ) {
                stopDragDisplayLink()
                motionPhase = .idle
                vm.isDraggingDock = false
                if vm.isDetachedDock {
                    vm.isDetachedDock = false
                }
                applyCurrentPanelFrame()
                if dockAutoHideActive && !panel.frame.contains(NSEvent.mouseLocation) {
                    scheduleDockTuck()
                }
            }
        }
    }

    private func togglePin() {
        vm.isPinned.toggle()
        if vm.isPinned {
            applyExpandedFrame()
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                vm.isExpanded = true
            }
        } else if vm.dockEdge.isDocked {
            prepareDockForCollapse()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                vm.isExpanded = false
            }
            let shrink = DispatchWorkItem { [weak self] in
                self?.applyCurrentPanelFrame()
            }
            shrinkWorkItem = shrink
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: shrink)
        }
        saveHUDState()
    }

    // MARK: - Frames

    /// Set while a resize for a new measured height is queued; later measurements in the same pass
    /// only update `cardSize`.
    private var measuredResizeQueued = false

    /// Called from SwiftUI's `onPreferenceChange`, i.e. in the middle of a layout pass. Resizing the
    /// window right there made AppKit lay the hosting view out again inside that pass ("reentrant
    /// layout"), so the resize runs on the next main-queue turn, once per burst of measurements.
    private func handleMeasuredCardHeight(_ measured: CGFloat) {
        let next = EdgeSnapGeometry.clampedExpandedHUDSize(measuredHeight: measured)
        guard abs(next.height - cardSize.height) > 1 else { return }
        cardSize = next
        guard !measuredResizeQueued else { return }
        measuredResizeQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measuredResizeQueued = false
            if !self.isDragging && (self.vm.isExpanded || self.vm.dockEdge == .none) {
                self.applyExpandedFrame()
            }
        }
    }

    /// The docked, collapsed panel frame for the current style: the strip's hover zone (as wide as
    /// the chosen strip width needs) or the side glass dock, kept tight around what is drawn so
    /// the panel never blocks clicks beside it.
    private func collapsedFrame(in vis: NSRect) -> NSRect {
        let edge: DockEdge = vm.dockEdge.isDocked ? vm.dockEdge : .bottomLeft
        if vm.style.isSideDock {
            let dock = dockFrame(in: vis)
            guard isDockWindowTucked else { return dock }
            return EdgeSnapGeometry.sideDockTuckedFrame(
                dockFrame: dock,
                isLeftSide: edge.isLeftSide,
                visibleFrame: vis,
                width: tuckedWidth,
                height: EdgeSnapGeometry.sideDockTuckedWindowHeight(dockHeight: dock.height, fraction: tuckedLengthFraction)
            )
        } else {
            return EdgeSnapGeometry.collapsedHitZoneFrame(
                edge: edge,
                anchorRatio: anchorRatio,
                visibleFrame: vis,
                stripWidth: CGFloat(themeManager.surfaces.effectiveFloatingHUDStripWidth)
            )
        }
    }

    /// The side glass dock's own frame, whether or not it is tucked away right now.
    private func dockFrame(in vis: NSRect) -> NSRect {
        EdgeSnapGeometry.sideDockFrame(
            edge: vm.dockEdge.isDocked ? vm.dockEdge : .bottomLeft,
            anchorRatio: anchorRatio,
            platformCount: dockPlatforms.count,
            visibleFrame: vis,
            style: vm.style
        )
    }

    private func applyExpandedFrame() {
        guard let panel else { return }
        let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
        let target: NSRect
        if vm.dockEdge == .none, let origin = freeOrigin {
            // The saved spot may be on a display that is gone now.
            let placed = EdgeSnapGeometry.relocatedFreeOrigin(
                origin,
                cardSize: cardSize,
                visibleFrames: NSScreen.screens.map(\.visibleFrame),
                fallback: vis
            )
            if placed != origin { freeOrigin = placed }
            target = NSRect(origin: placed, size: cardSize)
        } else if vm.style.isSideDock, vm.dockEdge.isDocked {
            // Opened by a click on the dock's badge: flush with the edge and level with the dock's
            // top, so that pointer is inside the dashboard and leaving it folds it back.
            target = EdgeSnapGeometry.sideDockExpandedHUDFrame(
                dockFrame: dockFrame(in: vis),
                edge: vm.dockEdge,
                cardSize: cardSize,
                visibleFrame: vis
            )
        } else {
            target = EdgeSnapGeometry.expandedHUDFrame(
                edge: vm.dockEdge.isDocked ? vm.dockEdge : .bottomLeft,
                anchorRatio: anchorRatio,
                cardSize: cardSize,
                visibleFrame: vis
            )
        }
        if panel.frame != target {
            panel.setFrame(target, display: true)
        }
    }

    private func applyCurrentPanelFrame() {
        guard let panel else { return }
        if !themeManager.surfaces.showFloatingHUD {
            stopSidebarMotion()
            hideDetailPanel(animated: false)
            panel.orderOut(nil)
            return
        }
        guard motionPhase == .idle else { return }
        panel.orderFrontRegardless()

        if vm.isExpanded || vm.dockEdge == .none {
            hideDetailPanel(animated: false)
            applyExpandedFrame()
        } else {
            let vis = (currentTargetScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1512, height: 900)
            let collapsed = collapsedFrame(in: vis)
            // The window is the dock's own size from here on: no more room above it. Cleared just
            // before the resize, whose synchronous layout picks it up in the same frame.
            if vm.dockTopInset != 0 { vm.dockTopInset = 0 }
            if panel.frame != collapsed {
                panel.setFrame(collapsed, display: true)
            }
            if !isShowingDock {
                hideDetailPanel(animated: false)
            } else if vm.hoveredPlatform != nil, detailPanel?.isVisible == true {
                // The dock moved (Settings slider, screen change): the card follows its ring.
                layoutDetailPanel()
            }
            // At launch, after the dashboard folds back, or once auto-hide is turned on: the dock
            // tucks away unless the pointer is on it by then.
            if dockAutoHideActive, !vm.isDockTucked, dockTuckWorkItem == nil {
                scheduleDockTuck(delay: 1.0)
            }
        }
    }

    private func currentTargetScreen() -> NSScreen? {
        if let origin = freeOrigin {
            return screenContaining(point: origin) ?? DynamicIslandGeometry.preferredScreen()
        }
        // Docked: the display it was docked on while that display is connected, otherwise the
        // usual one (it comes back by itself when the display is plugged in again).
        let screens = NSScreen.screens
        if let index = EdgeSnapGeometry.dockScreenIndex(savedID: dockScreenID, screenIDs: screens.map(Self.displayID(of:))) {
            return screens[index]
        }
        return DynamicIslandGeometry.preferredScreen()
    }

    /// Stable identity of a display across launches and re-plugging (its CoreGraphics UUID).
    private static func displayID(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })
    }

    // MARK: - Persistence

    private func saveHUDState() {
        hudSaveWorkItem = nil
        let state = PersistedHUDState(
            edge: vm.dockEdge,
            anchorRatio: anchorRatio,
            freeOrigin: freeOrigin,
            isPinned: vm.isPinned,
            dockScreenID: dockScreenID
        )
        state.save(to: paths.hudStateURL)
    }

    private func loadHUDState() {
        guard let state = PersistedHUDState.load(from: paths.hudStateURL) else {
            return
        }
        vm.dockEdge = state.edge
        anchorRatio = state.restoredAnchorRatio
        if let origin = state.restoredFreeOrigin {
            freeOrigin = origin
        }
        vm.isPinned = state.isPinned
        dockScreenID = state.dockScreenID
    }
}

private final class HUDTrackingView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    /// The pointer's distance below this view's top edge, while it is inside the view.
    var onPointerMoved: ((CGFloat) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func reportPointer(_ event: NSEvent) {
        guard let onPointerMoved else { return }
        let point = convert(event.locationInWindow, from: nil)
        onPointerMoved(isFlipped ? point.y : bounds.height - point.y)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        reportPointer(event)
    }

    override func mouseMoved(with event: NSEvent) {
        reportPointer(event)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}
