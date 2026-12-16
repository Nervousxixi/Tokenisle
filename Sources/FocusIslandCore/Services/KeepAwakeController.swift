import Foundation
import IOKit.pwr_mgt

/// Creates and releases the power assertion that keeps the display from sleeping on idle.
/// Wrapped so tests can count calls with a fake instead of touching the real power manager.
@MainActor
public protocol DisplaySleepAsserting: AnyObject {
    /// Returns the assertion's id, or nil when the system refused it.
    func createAssertion(reason: String) -> UInt32?
    func releaseAssertion(_ id: UInt32)
}

/// The real thing: one public IOKit `PreventUserIdleDisplaySleep` assertion (like Amphetamine or
/// `caffeinate -d`). No entitlement or permission needed; the system drops it if the app exits.
@MainActor
public final class IOKitDisplaySleepAsserter: DisplaySleepAsserting {
    public nonisolated init() {}

    public func createAssertion(reason: String) -> UInt32? {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        return result == kIOReturnSuccess ? id : nil
    }

    public func releaseAssertion(_ id: UInt32) {
        IOPMAssertionRelease(id)
    }
}

/// When the display should be kept awake. Pure, so the rules are tested on their own.
public enum KeepAwakePolicy {
    /// Only a running Pomodoro focus block counts: not a break, not the stopwatch, not paused.
    public static func isFocusRunning(mode: TimerMode, phase: PomodoroPhase, isRunning: Bool) -> Bool {
        isRunning && mode == .pomodoro && phase == .focus
    }

    /// The coffee cup (manual) and full-screen standby always win; the setting adds "while focus is running".
    public static func shouldHold(
        manual: Bool,
        autoDuringFocus: Bool,
        focusRunning: Bool,
        standbyActive: Bool = false
    ) -> Bool {
        manual || standbyActive || (autoDuringFocus && focusRunning)
    }

    /// Which side of the collapsed island the small cup sits on. The right-hand bubble has a
    /// system island on its left, so its cup goes right; every other shape (centre pill, classic
    /// notch, left pill, no-cutout pill, which all draw at the centre or further left) gets it left.
    /// The yield bubble (system notch activity on its left) is drawn on every display style, so
    /// its cup goes right on every style too.
    public static func indicatorOnTrailing(
        slotMode: IslandSlotMode,
        presentationStyle: IslandPresentationStyle,
        cutoutStyle: CutoutStyle
    ) -> Bool {
        if slotMode == .rightYieldBubble { return true }
        if presentationStyle == .legacyNotch { return false }
        if presentationStyle == .floatingPill && cutoutStyle == .none { return false }
        return slotMode.isRightBubble
    }
}

/// Holds at most one display-sleep assertion and keeps it in line with the coffee cup, the
/// "keep awake during focus" setting and the timer. The manual state is never saved: every launch
/// starts with it off.
@MainActor
public final class KeepAwakeController: ObservableObject {
    /// The coffee cup on the island card.
    @Published public private(set) var isManuallyOn = false
    /// An assertion is held right now (manual, or automatic during focus).
    @Published public private(set) var isHolding = false

    public static let assertionReason = "Tokenisle: keep display awake"

    private let asserter: DisplaySleepAsserting
    private var assertionID: UInt32?
    private var autoDuringFocus = false
    private var focusRunning = false
    private var standbyActive = false
    private var isShutDown = false

    public init(asserter: DisplaySleepAsserting = IOKitDisplaySleepAsserter()) {
        self.asserter = asserter
    }

    /// True while the setting alone (not the cup) is what keeps the display awake.
    public var isHoldingAutomaticallyOnly: Bool { isHolding && !isManuallyOn }

    public func toggleManual() {
        setManual(!isManuallyOn)
    }

    public func setManual(_ on: Bool) {
        guard !isShutDown else { return }
        if isManuallyOn != on { isManuallyOn = on }
        reconcile()
    }

    /// Called whenever the setting or the timer changes.
    public func update(autoDuringFocus: Bool, focusRunning: Bool) {
        guard !isShutDown else { return }
        self.autoDuringFocus = autoDuringFocus
        self.focusRunning = focusRunning
        reconcile()
    }

    public func setStandbyActive(_ active: Bool) {
        guard !isShutDown else { return }
        guard standbyActive != active else { return }
        standbyActive = active
        reconcile()
    }

    /// App is quitting: let go whatever is held, and ignore anything that arrives later.
    public func shutdown() {
        isShutDown = true
        releaseIfHeld()
        if isManuallyOn { isManuallyOn = false }
    }

    private func reconcile() {
        let want = KeepAwakePolicy.shouldHold(
            manual: isManuallyOn,
            autoDuringFocus: autoDuringFocus,
            focusRunning: focusRunning,
            standbyActive: standbyActive
        )
        if want {
            if assertionID == nil {
                assertionID = asserter.createAssertion(reason: Self.assertionReason)
            }
        } else {
            releaseIfHeld()
        }
        let holding = assertionID != nil
        if isHolding != holding { isHolding = holding }
    }

    private func releaseIfHeld() {
        if let id = assertionID {
            asserter.releaseAssertion(id)
            assertionID = nil
        }
        if isHolding { isHolding = false }
    }
}
