import Foundation

/// Visual presentation style for Full-Screen Focus / Standby Mode.
public enum FocusStandbyStyle: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case minimalDigits
    case ambientRing
    case flipClock

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .minimalDigits:
            return L10n.t("大数字", "Digits", language: language)
        case .ambientRing:
            return L10n.t("大圆环", "Ring", language: language)
        case .flipClock:
            return L10n.t("翻页", "Flip", language: language)
        }
    }

    public var systemImage: String {
        switch self {
        case .minimalDigits: return "textformat.123"
        case .ambientRing: return "circle.dashed"
        case .flipClock: return "clock"
        }
    }
}

/// Pure formatting helpers for Full-Screen Focus / Standby Mode.
public enum FocusStandbyFormatter {
    public static func flipDigits(forSeconds seconds: Int) -> (hours: String?, minutes: String, seconds: String) {
        let clamped = max(0, seconds)
        if clamped >= 3600 {
            let h = clamped / 3600
            let m = (clamped % 3600) / 60
            let s = clamped % 60
            return (
                hours: String(format: "%02d", h),
                minutes: String(format: "%02d", m),
                seconds: String(format: "%02d", s)
            )
        } else {
            let m = clamped / 60
            let s = clamped % 60
            return (
                hours: nil,
                minutes: String(format: "%02d", m),
                seconds: String(format: "%02d", s)
            )
        }
    }

    public static func estimatedEndTimeText(
        remainingSeconds: TimeInterval,
        now: Date = Date(),
        language: ResolvedLanguage
    ) -> String {
        let end = now.addingTimeInterval(max(0, remainingSeconds))
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let timeStr = formatter.string(from: end)
        return L10n.t("预计 \(timeStr) 结束", "Ends at \(timeStr)", language: language)
    }
}

// MARK: - Interruptible Physics Spring & Wavefront Math

/// Lifecycle phase of the Full-Screen Focus overlay.
public enum StandbyPresentationPhase: Equatable, Sendable {
    case hidden
    case entering
    case presented
    case exiting
}

/// Critically-damped, interruptible 1D physics spring driving Full-Screen Focus transitions.
///
/// Reversing mid-flight preserves current `progress` and `velocity` so rapid hotkey toggling
/// never freezes, snaps, or desyncs window ownership.
public struct StandbyTransitionSpring: Equatable, Sendable {
    public private(set) var phase: StandbyPresentationPhase = .hidden
    public private(set) var progress: Double = 0
    public private(set) var velocity: Double = 0

    public init() {}

    public var target: Double {
        (phase == .entering || phase == .presented) ? 1.0 : 0.0
    }

    public var isAnimating: Bool {
        phase == .entering || phase == .exiting
    }

    public var wantsWindowVisible: Bool {
        phase != .hidden
    }

    public mutating func beginEnter() {
        guard phase != .presented else { return }
        phase = .entering
    }

    public mutating func beginExit() {
        guard phase != .hidden else { return }
        phase = .exiting
    }

    @discardableResult
    public mutating func toggle() -> StandbyPresentationPhase {
        switch phase {
        case .hidden, .exiting:
            beginEnter()
        case .entering, .presented:
            beginExit()
        }
        return phase
    }

    public mutating func snapHidden() {
        phase = .hidden
        progress = 0
        velocity = 0
    }

    public mutating func snapPresented() {
        phase = .presented
        progress = 1
        velocity = 0
    }

    /// Advances the spring by `rawDt` seconds using 2 semi-implicit Euler substeps.
    @discardableResult
    public mutating func step(dt rawDt: Double) -> StandbyPresentationPhase {
        guard isAnimating else { return phase }
        let dt = min(max(rawDt, 0.0005), 1.0 / 30.0)
        let subDt = dt * 0.5

        let stiffness: Double
        let damping: Double
        let goal: Double

        switch phase {
        case .entering:
            stiffness = 130.0
            damping = 22.8
            goal = 1.0
        case .exiting:
            stiffness = 185.0
            damping = 27.2
            goal = 0.0
        case .hidden, .presented:
            return phase
        }

        for _ in 0..<2 {
            let displacement = progress - goal
            let accel = -stiffness * displacement - damping * velocity
            velocity += accel * subDt
            progress += velocity * subDt
        }

        if progress <= 0 {
            progress = 0
            if velocity < 0 { velocity = 0 }
        } else if progress >= 1 {
            progress = 1
            if velocity > 0 { velocity = 0 }
        }

        switch phase {
        case .entering:
            if abs(1.0 - progress) < 0.0012 && abs(velocity) < 0.004 {
                snapPresented()
            }
        case .exiting:
            if progress < 0.0012 && abs(velocity) < 0.004 {
                snapHidden()
            }
        case .hidden, .presented:
            break
        }

        return phase
    }
}

/// Pure, unit-tested math curves mapping spring `progress` (`0...1`) to Core Animation layer
/// transforms and opacities. Continuous through `p = 1.0` so settling never produces a brightness jump.
public enum StandbyWaveMath {
    private static func clamp(_ x: Double) -> Double {
        min(max(x, 0), 1)
    }

    public static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = clamp((x - edge0) / (edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    public static func curtainScale(for progress: Double) -> Double {
        let p = clamp(progress)
        return p <= 0 ? 0.001 : pow(p, 0.88)
    }

    public static func curtainOpacity(for progress: Double) -> Double {
        smoothstep(0.0, 0.08, progress)
    }

    public static func blurAlpha(for progress: Double) -> Double {
        smoothstep(0.0, 0.55, progress) * 0.72
    }

    public static func wavefrontOpacity(for progress: Double) -> Double {
        let p = clamp(progress)
        return pow(sin(p * .pi), 1.15) * 0.52
    }

    public static func echoOpacity(for progress: Double) -> Double {
        let p = clamp(progress)
        return pow(sin(p * .pi), 1.30) * 0.26
    }

    public static func wavefrontRotationRadians(for progress: Double) -> Double {
        (-24.0 + clamp(progress) * 84.0) * .pi / 180.0
    }

    public static func echoRotationRadians(for progress: Double) -> Double {
        (18.0 - clamp(progress) * 56.0) * .pi / 180.0
    }

    public static func islandGlowOpacity(for progress: Double) -> Double {
        let p = clamp(progress)
        guard p > 0 && p < 0.36 else { return 0 }
        return pow(sin((p / 0.36) * .pi), 1.2) * 0.55
    }

    public static func ambientAuraOpacity(for progress: Double) -> Double {
        smoothstep(0.18, 0.94, progress) * 0.56
    }

    public static func contentOpacity(for progress: Double) -> Double {
        smoothstep(0.22, 0.90, progress)
    }

    public static func contentScale(for progress: Double) -> Double {
        0.92 + 0.08 * smoothstep(0.22, 0.94, progress)
    }

    public static func contentOffsetY(for progress: Double) -> Double {
        (1.0 - smoothstep(0.22, 0.94, progress)) * 28.0
    }

    public static func blackoutAlpha(for progress: Double) -> Double {
        smoothstep(0.05, 0.85, progress)
    }

    /// Maximum curtain radius from `origin` (in view coordinates) so the solid inner OLED stop
    /// (`0.68`) covers every corner of `size` at `progress == 1.0`.
    public static func maxCurtainRadius(for size: CGSize, origin: CGPoint) -> CGFloat {
        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: size.width, y: 0),
            CGPoint(x: 0, y: size.height),
            CGPoint(x: size.width, y: size.height)
        ]
        let maxCornerDist = corners.reduce(CGFloat(0)) { best, corner in
            max(best, hypot(corner.x - origin.x, corner.y - origin.y))
        }
        return max(100, maxCornerDist * 1.56)
    }

    /// Adaptive refresh interval (seconds) for the Full-Screen progress ring or beam so motion stays
    /// sub-pixel smooth while minimizing CPU/GPU wakeups during long sessions.
    public static func progressRefreshInterval(totalDurationSeconds: TimeInterval, isRing: Bool) -> TimeInterval {
        let duration = max(1, totalDurationSeconds)
        if isRing {
            return min(max(duration / 6000.0, 1.0 / 20.0), 0.50)
        } else {
            return min(max(duration / 3000.0, 1.0 / 12.0), 0.50)
        }
    }
}
