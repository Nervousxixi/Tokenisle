import AppKit
import SwiftUI
import TokenisleCore

// MARK: - State Transitions (compact card, full dashboard, collapse, completion card)

extension DynamicIslandPanelController {
    /// One click: the small control card.
    func showCompact() {
        guard themeManager.surfaces.showDynamicIsland else { return }
        hoverExpandWorkItem?.cancel()
        completionDismissWorkItem?.cancel()
        cardUnmountWorkItem?.cancel()
        islandVM.mountCompactCard = true
        lastExpandedAt = Date()
        panel?.level = cardWindowLevel
        panel?.ignoresMouseEvents = false
        panel?.orderFrontRegardless()
        panel?.makeKey()
        withAnimation(.spring(duration: 0.42, bounce: 0.16)) {
            islandVM.state = .compact
        }
        scheduleCardUnmount(after: 0.45)
        syncCollapsedHitPanel()
        syncDismissBackdrop()
        timerStore.dismissCompletionInfo()
        installClickOutsideMonitor()
        installCardDismissMonitors()
        primeHoverForOpenedCard()
        updateMousePassThrough()
    }

    /// Opens either the full dashboard directly or the compact card first, per user preference.
    func openPreferredCard() {
        if themeManager.surfaces.islandExpandDirectlyToFull {
            expand()
        } else {
            showCompact()
        }
    }

    /// ⌃⌥L: open the preferred card, or put away whatever card is showing.
    func toggleCard() {
        if islandVM.state.isCard {
            collapse()
        } else {
            openPreferredCard()
        }
    }

    func expand() {
        guard themeManager.surfaces.showDynamicIsland else { return }
        hoverExpandWorkItem?.cancel()
        completionDismissWorkItem?.cancel()
        cardUnmountWorkItem?.cancel()
        islandVM.mountExpandedCard = true
        lastExpandedAt = Date()
        panel?.level = cardWindowLevel
        panel?.ignoresMouseEvents = false
        panel?.orderFrontRegardless()
        panel?.makeKey()
        withAnimation(.spring(duration: 0.48, bounce: 0.14)) {
            islandVM.state = .expanded
        }
        scheduleCardUnmount(after: 0.45)
        syncCollapsedHitPanel()
        syncDismissBackdrop()
        // Opening the full dashboard answers the completion card.
        timerStore.dismissCompletionInfo()
        installClickOutsideMonitor()
        installCardDismissMonitors()
        primeHoverForOpenedCard()
        updateMousePassThrough()
    }

    func collapse() {
        lastCollapsedAt = Date()
        hoverExpandWorkItem?.cancel()
        completionDismissWorkItem?.cancel()
        cardUnmountWorkItem?.cancel()
        removeClickOutsideMonitor()
        removeCardDismissMonitors()
        let wasAlert = (islandVM.state == .completionAlert)
        let nextState = desiredCollapsedState()
        withAnimation(.spring(duration: 0.40, bounce: 0.04)) {
            islandVM.state = nextState
        }
        scheduleCardUnmount(after: 0.45)
        syncDismissBackdrop()
        // When yielding to a side bubble, drop under the system island layer right away so we never
        // cover it; when collapsing to centerPrimary, stay above the cutout mask until the 0.40s
        // spring finishes so the shrinking card never slices behind it mid-flight.
        if islandVM.slotMode != .centerPrimary {
            panel?.level = currentCollapsedVisualLevel
        }
        if wasAlert {
            timerStore.dismissCompletionInfo()
        }
        syncCollapsedHitPanel()
        updateMousePassThrough()
    }

    // MARK: - Completion Card

    func presentCompletionAlert() {
        let surfaces = themeManager.surfaces
        guard surfaces.keepsCompletionCard else {
            // No island card will show it, so do not leave it pending (the system banner, when
            // enabled, announces the phase instead).
            timerStore.dismissCompletionInfo()
            return
        }
        if islandVM.state == .expanded {
            // The dashboard is already open and shows the new phase; nothing more to announce.
            timerStore.dismissCompletionInfo()
            return
        }
        hoverExpandWorkItem?.cancel()
        cardUnmountWorkItem?.cancel()
        // The small card may have been open when the phase ended: its click-outside monitor would
        // otherwise close the completion card on the next click in another app.
        removeClickOutsideMonitor()
        pendingPressWorkItem?.cancel()
        pendingPressWorkItem = nil
        lastExpandedAt = Date()
        panel?.level = cardWindowLevel
        panel?.orderFrontRegardless()
        panel?.ignoresMouseEvents = false
        withAnimation(.spring(duration: 0.50, bounce: 0.16)) {
            islandVM.state = .completionAlert
        }
        scheduleCardUnmount(after: 0.45)
        syncCollapsedHitPanel()
        syncDismissBackdrop()
        // No click-outside dismissal here: the user is usually mid-click in another app when a phase
        // ends, and the card must not vanish before they have seen it.
        installCardDismissMonitors()
        scheduleCompletionAutoDismiss()
        updateMousePassThrough()
    }

    private func scheduleCompletionAutoDismiss() {
        completionDismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.islandVM.state == .completionAlert else { return }
            if self.islandVM.isHovering {
                self.scheduleCompletionAutoDismiss()
            } else {
                self.collapse()
            }
        }
        completionDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.completionAutoDismissSeconds, execute: item)
    }

    private func scheduleCardUnmount(after delay: TimeInterval) {
        cardUnmountWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.cardUnmountWorkItem = nil
            if self.islandVM.state != .expanded && self.islandVM.mountExpandedCard {
                self.islandVM.mountExpandedCard = false
            }
            if self.islandVM.state != .compact && self.islandVM.mountCompactCard {
                self.islandVM.mountCompactCard = false
            }
            if !self.islandVM.state.isCard {
                self.panel?.level = self.currentCollapsedVisualLevel
            }
        }
        cardUnmountWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - Quick Toggle

    func quickTogglePlayPause() {
        guard themeManager.surfaces.showTimerModule else {
            // Nothing to start or pause without the timer; open the island instead.
            openPreferredCard()
            return
        }
        timerStore.togglePlayPause()
        islandVM.quickPulse = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.islandVM.quickPulse = false
        }
    }
}
