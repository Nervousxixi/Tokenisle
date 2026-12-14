import Foundation

/// What the big play / pause button does right now, and how it is labelled.
///
/// A timer that has progress but is not running (paused part-way, or restored paused after a
/// relaunch) is resumed, not started: the button says "Resume" there and "Start" only for a fresh
/// timer with nothing on it. Decided from the store's real state (`isRunning`, `elapsedSeconds`),
/// the same values `hasActiveSession` uses, so pomodoro focus / breaks and the stopwatch agree.
public enum TimerPrimaryAction: Equatable, Sendable, CaseIterable {
    case start
    case resume
    case pause

    public static func resolve(isRunning: Bool, elapsedSeconds: TimeInterval) -> TimerPrimaryAction {
        if isRunning { return .pause }
        return elapsedSeconds > 0 ? .resume : .start
    }

    public func title(language: ResolvedLanguage) -> String {
        switch self {
        case .start: return L10n.t("开始", "Start", language: language)
        case .resume: return L10n.t("继续", "Resume", language: language)
        case .pause: return L10n.t("暂停", "Pause", language: language)
        }
    }

    public var systemImage: String {
        self == .pause ? "pause.fill" : "play.fill"
    }
}

public extension TimerStore {
    /// The play / pause button's action for the current state (see `TimerPrimaryAction`).
    var primaryAction: TimerPrimaryAction {
        TimerPrimaryAction.resolve(isRunning: isRunning, elapsedSeconds: elapsedSeconds)
    }
}
