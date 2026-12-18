import AppKit
import TokenisleCore

// MARK: - Pointer / Touch Input, Hover, and Dismissal Monitors

extension DynamicIslandPanelController {
    func beginPress(at point: CGPoint) {
        pendingPressWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingPressWorkItem = nil
            self.showContextMenu(at: point)
        }
        pendingPressWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longPressSeconds, execute: item)
    }

    func endPress(at point: CGPoint) {
        if let item = pendingPressWorkItem {
            item.cancel()
            pendingPressWorkItem = nil
            openPreferredCard()
            return
        }
        // A finger tap on the island can arrive as a release with no press: the press went to the
        // system's own island window before this panel started taking events. A release on the
        // collapsed island is still a tap on it.
        let now = Date()
        guard !islandVM.state.isCard,
              themeManager.surfaces.showDynamicIsland,
              now.timeIntervalSince(lastCollapsedAt) > 0.35,
              now.timeIntervalSince(lastMenuClosedAt) > 0.6,
              currentHitRectInScreen().contains(point) else {
            return
        }
        openPreferredCard()
    }

    func installMouseMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.queueMousePassThroughUpdate()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.queueMousePassThroughUpdate()
            return event
        }
        // Backstop for a click that landed on the island's spot but was routed to another app.
        // Never act when the system island process took it: that means an expanded system card
        // is covering us and the click was meant for it.
        strayClickMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let targetWindowNumber = event.windowNumber
            let isRight = (event.type == .rightMouseDown)
            let point = Self.screenPoint(of: event)
            Task { @MainActor [weak self] in
                self?.handleStrayCollapsedClick(targetWindowNumber: targetWindowNumber, isRight: isRight, at: point)
            }
        }
        pressReleaseMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            let point = Self.screenPoint(of: event)
            Task { @MainActor [weak self] in
                guard let self, self.pendingPressWorkItem != nil || !self.islandVM.state.isCard else { return }
                self.endPress(at: point)
            }
        }
        pressReleaseMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            if let self, event.window === self.collapsedHitPanel {
                return event
            }
            let point = Self.screenPoint(of: event)
            let isPanelRelease = (self?.panel != nil && event.window === self?.panel)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.pendingPressWorkItem != nil {
                    self.endPress(at: point)
                } else if isPanelRelease,
                          (self.islandVM.state == .compact || self.islandVM.state == .expanded),
                          Date().timeIntervalSince(self.lastExpandedAt) > 0.25,
                          !self.currentHitRectInScreen().contains(point),
                          !self.hasOpenAuxiliaryPopoverOrMenu(at: point) {
                    self.collapse()
                }
            }
            return event
        }
        // While a card is open the panel takes clicks on its canvas, and clicks on other app windows
        // (such as Settings or FloatingHUD) also arrive locally here rather than at the global monitor.
        cardOutsideClickMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if self.dismissBackdropPanels.contains(where: { $0 === event.window }) {
                return event
            }
            let isDismissible = (self.islandVM.state == .compact || self.islandVM.state == .expanded)
            guard isDismissible,
                  Date().timeIntervalSince(self.lastExpandedAt) > 0.18 else {
                return event
            }
            let pt = Self.screenPoint(of: event)
            if self.hasOpenAuxiliaryPopoverOrMenu(at: pt) {
                return event
            }
            if event.window === self.panel {
                if !self.currentHitRectInScreen().contains(pt) {
                    Task { @MainActor [weak self] in self?.collapse() }
                    return nil
                }
                return event
            }
            Task { @MainActor [weak self] in self?.collapse() }
            return event
        }
    }

    /// Event monitors run on the main thread; this coalesces a burst of pointer moves into a single
    /// `updateMousePassThrough` instead of one Task per event.
    ///
    /// Global pointer moves arrive for the whole desktop, so the common case (island collapsed,
    /// pointer nowhere near the top edge) returns before any `Task` is created, and the rest is
    /// limited to about 30 updates a second while nothing is hovered or open.
    private func queueMousePassThroughUpdate() {
        guard !passThroughUpdateQueued else { return }
        if !islandVM.state.isCard && !islandVM.isHovering {
            if !themeManager.surfaces.effectiveIslandExpandOnHover && !mediaMonitor.needsTopEdgeMouseTracking {
                return
            }
            let mouseY = NSEvent.mouseLocation.y
            if cachedPreferredScreenFrame.height > 0 && (cachedPreferredScreenFrame.maxY - mouseY) > 84 {
                return
            }
            let now = Date()
            if now.timeIntervalSince(lastMousePassThroughAt) < 0.032 {
                return
            }
            lastMousePassThroughAt = now
        }
        passThroughUpdateQueued = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.passThroughUpdateQueued = false
            self.updateMousePassThrough()
        }
    }

    private func handleStrayCollapsedClick(targetWindowNumber: Int, isRight: Bool = false, at point: CGPoint) {
        guard !islandVM.state.isCard,
              themeManager.surfaces.showDynamicIsland,
              currentHitRectInScreen().contains(point) else {
            return
        }
        if islandVM.slotMode == .centerPrimary
            || (islandVM.presentationStyle == .legacyNotch && !islandVM.slotMode.isNotchYieldBubble) {
            // No system island exists while we hold the center (and never on a classic notch,
            // whatever the slot says), so nothing of the system's can be covering us. Clicks over
            // the camera cutout are routed to the system's cutout shape rather than to this panel;
            // they are still meant for the island.
            if isRight { showContextMenu(at: point) } else { beginPress(at: point) }
            return
        }
        // Beside a system island: its expanded card may be on top of us, and then the click was
        // meant for the card.
        guard let owner = Self.ownerName(ofWindowNumber: targetWindowNumber),
              owner != Self.systemIslandOwnerName else {
            return
        }
        if isRight { showContextMenu(at: point) } else { beginPress(at: point) }
    }

    private static func ownerName(ofWindowNumber number: Int) -> String? {
        guard number > 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]],
              let info = list.first else {
            return nil
        }
        return info[kCGWindowOwnerName as String] as? String
    }

    func updateMousePassThrough() {
        mediaMonitor.handleMousePositionChanged()
        guard let panel, themeManager.surfaces.showDynamicIsland else { return }
        let mouse = NSEvent.mouseLocation
        let inside: Bool
        if islandVM.state.isCard {
            // The card sits apart from the shape that opened it; see `hoverKeepAliveRectInPanel`.
            inside = currentHoverKeepAliveRectInScreen().contains(mouse)
                || hasOpenAuxiliaryPopoverOrMenu(at: mouse)
        } else {
            inside = currentHitRectInScreen().contains(mouse)
        }
        let hasOpenPopover = hasOpenAuxiliaryPopoverOrMenu()

        // Visual panel is always click-through when collapsed (collapsedHitPanel handles collapsed
        // mouse and touch input). When a card is open, the panel takes all canvas events.
        // Runs on every pointer move: only touch the window when the value really changes.
        let shouldIgnore = !(islandVM.state.isCard || hasOpenPopover)
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }

        if islandVM.isHovering != inside {
            islandVM.isHovering = inside
            handleHoverTransition(inside)
        }
    }

    private func handleHoverTransition(_ hovering: Bool) {
        hoverExpandWorkItem?.cancel()
        guard themeManager.surfaces.effectiveIslandExpandOnHover else { return }
        if hovering && islandVM.state == .collapsed {
            // Right after a hover-collapse the pointer may still be passing over the trigger.
            guard Date().timeIntervalSince(lastHoverCollapsedAt) >= 0.30 else { return }
            let item = DispatchWorkItem { [weak self] in
                self?.openPreferredCard()
            }
            hoverExpandWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        } else if !hovering && (islandVM.state == .compact || islandVM.state == .expanded) {
            guard !hasOpenAuxiliaryPopoverOrMenu() else { return }
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                // The pointer may have come back, or a popover opened, during the delay.
                guard !self.currentHoverKeepAliveRectInScreen().contains(NSEvent.mouseLocation),
                      !self.hasOpenAuxiliaryPopoverOrMenu() else {
                    return
                }
                self.lastHoverCollapsedAt = Date()
                self.collapse()
            }
            hoverExpandWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: item)
        }
    }

    /// Opening a card under the pointer must not read as "hover exited" on its first frame.
    func primeHoverForOpenedCard() {
        guard themeManager.surfaces.effectiveIslandExpandOnHover,
              currentHoverKeepAliveRectInScreen().contains(NSEvent.mouseLocation) else {
            return
        }
        islandVM.isHovering = true
    }

    // MARK: - Dismissal Monitors

    func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .otherMouseDown]
        ) { [weak self] event in
            guard let self else { return }
            let targetWindowNumber = event.windowNumber
            let loc = Self.screenPoint(of: event)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.islandVM.state == .compact || self.islandVM.state == .expanded else { return }
                let elapsed = Date().timeIntervalSince(self.lastExpandedAt)
                let owner = Self.ownerName(ofWindowNumber: targetWindowNumber)
                let insideCard = self.currentHitRectInScreen().contains(loc)
                let hasPopup = self.hasOpenAuxiliaryPopoverOrMenu(at: loc)
                if OutsideDismissPolicy.shouldCollapseOnGlobalEvent(
                    elapsedSinceOpen: elapsed,
                    targetOwnerName: owner,
                    systemIslandOwnerName: Self.systemIslandOwnerName,
                    pointInsideCard: insideCard,
                    hasOpenPopup: hasPopup
                ) {
                    self.collapse()
                }
            }
        }
    }

    func removeClickOutsideMonitor() {
        if let m = clickOutsideMonitor {
            NSEvent.removeMonitor(m)
            clickOutsideMonitor = nil
        }
    }

    /// Escape, or a two-finger swipe up over the card, puts it away like the system cards.
    func installCardDismissMonitors() {
        removeCardDismissMonitors()
        cardKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.keyCode == 53, self.islandVM.state.isCard,
                  event.window === self.panel else {
                return event
            }
            Task { @MainActor [weak self] in
                self?.collapse()
            }
            return nil
        }
        swipeUpAccumulated = 0
        cardScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self, self.islandVM.state.isCard, event.window === self.panel,
                  event.hasPreciseScrollingDeltas else {
                return event
            }
            if event.phase == .began {
                self.swipeUpAccumulated = 0
            }
            // Momentum after the fingers lift does not count as a new gesture.
            guard event.momentumPhase.isEmpty else { return event }
            let fingerUp = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            self.swipeUpAccumulated += fingerUp
            if self.swipeUpAccumulated > 36 {
                self.swipeUpAccumulated = 0
                Task { @MainActor [weak self] in
                    self?.collapse()
                }
            }
            return event
        }
    }

    func removeCardDismissMonitors() {
        if let m = cardKeyMonitor {
            NSEvent.removeMonitor(m)
            cardKeyMonitor = nil
        }
        if let m = cardScrollMonitor {
            NSEvent.removeMonitor(m)
            cardScrollMonitor = nil
        }
    }
}
