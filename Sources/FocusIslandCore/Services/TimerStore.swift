import Foundation
import AppKit
@preconcurrency import UserNotifications

/// Snapshot of a just-finished Pomodoro phase, shown as the island completion card.
public struct PhaseCompletionInfo: Equatable, Sendable {
    public let id: UUID
    public let completedPhase: PomodoroPhase
    public let nextPhase: PomodoroPhase
    public let nextPhaseMinutes: Int
    public let tagName: String
    public let tagColorHex: String
    public let completedMinutes: Int
    public let todaySummary: String
    public let completedAt: Date
}

/// What a finished phase plays and sends.
public struct PhaseCompletionAlertPlan: Equatable, Sendable {
    public let playAppSound: Bool
    public let sendBanner: Bool
    /// The banner's own sound; always off when app sound is disabled so silent mode is truly silent,
    /// and off when app sound already played so there is only one chime.
    public let bannerSound: Bool

    public static func make(soundEnabled: Bool, notificationsEnabled: Bool, islandPresentsCompletion: Bool) -> PhaseCompletionAlertPlan {
        let banner = notificationsEnabled && !islandPresentsCompletion
        return PhaseCompletionAlertPlan(playAppSound: soundEnabled, sendBanner: banner, bannerSound: false)
    }
}

/// How to get a banner out given the current notification permission.
public enum NotificationPermissionStep: Equatable, Sendable {
    case post
    /// Never asked yet: ask now (the first time a banner is needed), post if granted.
    case askThenPost
    /// The user said no: do not ask again.
    case skip

    public static func next(for status: UNAuthorizationStatus) -> NotificationPermissionStep {
        switch status {
        case .notDetermined: return .askThenPost
        case .denied: return .skip
        case .authorized, .provisional, .ephemeral: return .post
        @unknown default: return .post
        }
    }
}

/// Which stretch of recorded sessions the history viewer shows.
public enum HistoryRange: String, CaseIterable, Equatable, Sendable {
    case today
    /// Today plus the six calendar days before it.
    case last7Days
    case all

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .today: return L10n.t("今日", "Today", language: language)
        case .last7Days: return L10n.t("近 7 天", "7 Days", language: language)
        case .all: return L10n.t("全部", "All", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

/// One tag's share of the time recorded in a `HistoryRange`.
public struct TagSummary: Identifiable, Equatable, Sendable {
    public var id: String { tagName }
    public let tagName: String
    public let colorHex: String
    public let totalSeconds: Int
    public let sessionCount: Int
    /// Share of the range's total time, in [0, 1].
    public let fraction: Double

    public init(tagName: String, colorHex: String, totalSeconds: Int, sessionCount: Int, fraction: Double) {
        self.tagName = tagName
        self.colorHex = colorHex
        self.totalSeconds = totalSeconds
        self.sessionCount = sessionCount
        self.fraction = fraction
    }
}

/// Pure math of the draggable focus-length dial on the progress ring.
///
/// The ring reads like a clock face: 0 at 12 o'clock, growing clockwise, one turn = 60 minutes
/// (3 o'clock = 15 min, 6 o'clock = 30 min). Dragging snaps to 5-minute detents, like the
/// iPhone's sleep-schedule dial; each further turn adds an hour, up to three hours. Finer lengths
/// (down to 30 s) are typed or picked on the wheels in the duration popover.
public enum TimerDialMath {
    /// The shortest length the dial snaps to.
    public static let minSeconds = 300
    public static let maxSeconds = 10800
    public static let secondsPerTurn = 3600
    public static let stepSeconds = 300
    public static let maxTurnOffset = maxSeconds / secondsPerTurn - 1
    /// The shortest length the app allows at all (shown on the ring, but only typed).
    static let displayMinSeconds = 30

    /// Continuous position in turns (0 = 12 o'clock, 1.25 = one hour and a quarter) to the
    /// snapped length.
    public static func seconds(forTurns turns: Double) -> Int {
        guard turns.isFinite else { return minSeconds }
        let raw = turns * Double(secondsPerTurn)
        let snapped = Int((raw / Double(stepSeconds)).rounded()) * stepSeconds
        return min(max(snapped, minSeconds), maxSeconds)
    }

    public static func seconds(forNormalizedAngle t: Double, turnOffset: Int = 0) -> Int {
        let angle = t.isFinite ? t - t.rounded(.down) : 0
        return seconds(forTurns: Double(max(0, turnOffset)) + angle)
    }

    /// Where `seconds` sits, in turns: the knob's rotation. Continuous across 12 o'clock, so
    /// an animation from 0:59 to 1:00 moves the knob a few degrees, not back around the ring.
    public static func turns(forSeconds seconds: Int) -> Double {
        Double(min(max(seconds, displayMinSeconds), maxSeconds)) / Double(secondsPerTurn)
    }

    /// How many full turns lie below `seconds` (0 up to one hour, 1 up to two, 2 up to three).
    public static func turnOffset(forSeconds seconds: Int) -> Int {
        let clamped = min(max(seconds, displayMinSeconds), maxSeconds)
        return min((clamped - 1) / secondsPerTurn, maxTurnOffset)
    }

    /// Where the knob sits within its turn, in `[0, 1)`. A full hour sits at the very end of its
    /// turn, just short of 12 o'clock.
    public static func normalizedAngle(forSeconds seconds: Int) -> Double {
        normalizedAngle(forTurns: turns(forSeconds: seconds))
    }

    /// The arc to draw for a position in turns: the part of the current turn, with whole hours
    /// drawn as a full ring rather than an empty one.
    public static func normalizedAngle(forTurns turns: Double) -> Double {
        guard turns.isFinite, turns > 0 else { return 0 }
        let fraction = turns - turns.rounded(.down)
        if fraction < 1e-9 { return 1.0.nextDown }
        return min(fraction, 1.0.nextDown)
    }
}

/// The Pomodoro / stopwatch engine and the study history, persisted to `timer_state.json`.
///
/// Elapsed time is measured on a monotonic clock (`systemMonotonicNow`), not the wall clock, so
/// changing the system time cannot freeze or jump a running timer; wall-clock dates are only used
/// to stamp recorded sessions. Clocks are injectable for tests.
@MainActor
public final class TimerStore: ObservableObject {
    public struct PersistedState: Codable, Sendable {
        public var mode: TimerMode
        public var phase: PomodoroPhase
        public var settings: TimerSettings
        public var tags: [StudyTag]
        public var selectedTagId: UUID?
        public var sessions: [CompletedSession]
        /// Optional in-progress elapsed seconds and locked Pomodoro phase duration for pause-on-quit restore.
        public var savedElapsedSeconds: TimeInterval?
        public var savedLockedPhaseDuration: TimeInterval?
        /// Entries that had to be skipped while decoding (not saved). Non-zero means the file on
        /// disk holds something this build could not read, so a copy is kept before it is rewritten.
        public private(set) var droppedEntryCount: Int = 0

        private enum CodingKeys: String, CodingKey {
            case mode, phase, settings, tags, selectedTagId, sessions, savedElapsedSeconds, savedLockedPhaseDuration
        }

        init(
            mode: TimerMode,
            phase: PomodoroPhase,
            settings: TimerSettings,
            tags: [StudyTag],
            selectedTagId: UUID?,
            sessions: [CompletedSession],
            savedElapsedSeconds: TimeInterval? = nil,
            savedLockedPhaseDuration: TimeInterval? = nil
        ) {
            self.mode = mode
            self.phase = phase
            self.settings = settings
            self.tags = tags
            self.selectedTagId = selectedTagId
            self.sessions = sessions
            self.savedElapsedSeconds = savedElapsedSeconds
            self.savedLockedPhaseDuration = savedLockedPhaseDuration
        }

        /// Every field is optional on read: an older file, a missing field or one unreadable entry
        /// must never cost the user the rest of their history.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var dropped = 0
            mode = c.lenient(TimerMode.self, forKey: .mode) ?? .pomodoro
            phase = c.lenient(PomodoroPhase.self, forKey: .phase) ?? .focus
            settings = c.lenient(TimerSettings.self, forKey: .settings) ?? TimerSettings()
            selectedTagId = c.lenient(UUID.self, forKey: .selectedTagId)
            savedElapsedSeconds = c.lenient(TimeInterval.self, forKey: .savedElapsedSeconds)
            savedLockedPhaseDuration = c.lenient(TimeInterval.self, forKey: .savedLockedPhaseDuration)

            if let lossy = c.lenient(LossyArray<StudyTag>.self, forKey: .tags) {
                tags = lossy.elements
                dropped += lossy.droppedCount
            } else {
                tags = []
                if c.contains(.tags), (try? c.decodeNil(forKey: .tags)) != true { dropped += 1 }
            }
            if let lossy = c.lenient(LossyArray<CompletedSession>.self, forKey: .sessions) {
                sessions = lossy.elements
                dropped += lossy.droppedCount
            } else {
                sessions = []
                if c.contains(.sessions), (try? c.decodeNil(forKey: .sessions)) != true { dropped += 1 }
            }
            droppedEntryCount = dropped
        }
    }

    @Published public var mode: TimerMode = .pomodoro
    @Published public var phase: PomodoroPhase = .focus
    @Published public var settings: TimerSettings = TimerSettings()
    @Published public var tags: [StudyTag] = StudyTag.defaultTags
    @Published public var selectedTagId: UUID?
    @Published public var sessions: [CompletedSession] = []

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var elapsedSeconds: TimeInterval = 0

    /// Non-nil from the moment a Pomodoro phase completes until the user acts on it or it times out.
    @Published public private(set) var activeCompletionInfo: PhaseCompletionInfo?
    /// Set by the island while it can show the completion card, so the system banner is not sent twice.
    public var islandPresentsCompletion: Bool = false
    /// Language of the system notification banner and today summary; kept in sync with the in-app language.
    public var preferredLanguage: ResolvedLanguage = .zhHans
    public var prefersEnglish: Bool {
        get { preferredLanguage == .english }
        set { preferredLanguage = newValue ? .english : .zhHans }
    }

    /// Where the saved state file was moved because it could not be read, or where a copy was kept
    /// because some entries in it had to be skipped. Nil when the last load was clean.
    public private(set) var loadBackupURL: URL?

    /// Monotonic reading when the current run started. Elapsed time is measured on this clock, so
    /// changing the system time neither freezes nor jumps a running timer. The clock keeps counting
    /// through sleep, the same as the wall clock did before.
    private var runStartMonotonic: TimeInterval?
    private var accumulatedSeconds: TimeInterval = 0
    /// Locked duration of the active Pomodoro segment so Settings edits apply starting next segment.
    private var lockedPhaseDuration: TimeInterval?
    private var ticker: Timer?
    private let paths: PersistencePaths
    public let soundPlayer: TimerSoundPlayer
    private let enableSystemAlerts: Bool
    private let monotonicNow: () -> TimeInterval
    private let wallNow: () -> Date

    /// Seconds on a clock that is unaffected by changes to the system time and keeps running while
    /// the Mac sleeps (`CLOCK_MONOTONIC` on Darwin).
    public nonisolated static func systemMonotonicNow() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    public init(
        paths: PersistencePaths = PersistencePaths(),
        enableSystemAlerts: Bool = true,
        monotonicNow: @escaping () -> TimeInterval = TimerStore.systemMonotonicNow,
        wallNow: @escaping () -> Date = { Date() }
    ) {
        self.paths = paths
        self.soundPlayer = TimerSoundPlayer(paths: paths)
        self.enableSystemAlerts = enableSystemAlerts
        self.monotonicNow = monotonicNow
        self.wallNow = wallNow
        loadState()
        if selectedTagId == nil {
            selectedTagId = tags.first?.id
        }
        // Notification permission is no longer asked for at launch (it popped up before the
        // first-run guide, with no context, even for usage-only users). It is asked for the first
        // time a banner is actually about to be sent; see `notifyPhaseCompletion`.
    }

    // MARK: - Computed Properties

    public var currentTag: StudyTag? {
        if let id = selectedTagId, let match = tags.first(where: { $0.id == id }) {
            return match
        }
        return tags.first
    }

    public var configuredPhaseDuration: TimeInterval {
        switch mode {
        case .pomodoro:
            switch phase {
            case .focus: return TimeInterval(max(30, settings.effectiveFocusDurationSeconds))
            case .shortBreak: return TimeInterval(max(1, settings.shortBreakMinutes) * 60)
            case .longBreak: return TimeInterval(max(1, settings.longBreakMinutes) * 60)
            }
        case .stopwatch:
            return TimeInterval(max(1, settings.stopwatchCycleMinutes) * 60)
        }
    }

    public var totalPhaseDuration: TimeInterval {
        if mode == .pomodoro, hasActiveSession, let locked = lockedPhaseDuration {
            return locked
        }
        return configuredPhaseDuration
    }

    public var remainingSeconds: TimeInterval {
        switch mode {
        case .pomodoro:
            return max(0, totalPhaseDuration - elapsedSeconds)
        case .stopwatch:
            return elapsedSeconds
        }
    }

    /// Exact completed fraction in [0, 1].
    /// In Pomodoro: elapsed / totalDuration (e.g. 50m done of 100m -> 0.50).
    /// In Stopwatch: wraps smoothly every stopwatchCycleMinutes (default 60m).
    public var completedFraction: Double {
        let total = max(1, totalPhaseDuration)
        switch mode {
        case .pomodoro:
            return min(max(elapsedSeconds / total, 0), 1)
        case .stopwatch:
            let mod = elapsedSeconds.truncatingRemainder(dividingBy: total)
            if elapsedSeconds > 0 && mod == 0 { return 1.0 }
            return min(max(mod / total, 0), 1)
        }
    }

    /// Continuous monotonic elapsed seconds for smooth sub-second progress rendering (e.g. Full-Screen Focus).
    /// Falls back to `elapsedSeconds` when paused.
    public var liveElapsedSeconds: TimeInterval {
        guard isRunning, let start = runStartMonotonic else {
            return elapsedSeconds
        }
        let live = accumulatedSeconds + max(0, monotonicNow() - start)
        switch mode {
        case .pomodoro:
            return min(live, totalPhaseDuration)
        case .stopwatch:
            return live
        }
    }

    /// Continuous sub-second completed fraction in [0, 1] driven by `liveElapsedSeconds`.
    public var liveCompletedFraction: Double {
        let total = max(1, totalPhaseDuration)
        let live = liveElapsedSeconds
        switch mode {
        case .pomodoro:
            return min(max(live / total, 0), 1)
        case .stopwatch:
            let mod = live.truncatingRemainder(dividingBy: total)
            if live > 0 && mod == 0 { return 1.0 }
            return min(max(mod / total, 0), 1)
        }
    }

    public var hasActiveSession: Bool {
        Self.hasActiveSession(isRunning: isRunning, elapsedSeconds: elapsedSeconds)
    }

    /// Pure form of `hasActiveSession`, for publishers that receive the values before they are
    /// stored on the store.
    public nonisolated static func hasActiveSession(isRunning: Bool, elapsedSeconds: TimeInterval) -> Bool {
        isRunning || elapsedSeconds > 0
    }

    public var formattedTime: String {
        let secs = Int(mode == .pomodoro ? ceil(remainingSeconds) : floor(elapsedSeconds))
        let minutes = secs / 60
        let seconds = secs % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Compact clock string for the collapsed Dynamic Island / notch ears:
    /// - Below 60 minutes (`< 3600s`): exact `MM:SS` (`59:59`, `25:00`, `00:00`).
    /// - 60 minutes and above (`>= 3600s`): compact hours + minutes (`1h00m`, `2h20m`, dropping
    ///   trailing `m` at `>= 10h` -> `10h05` so even a 10h+ stopwatch never truncates in the 36pt wing).
    /// Pomodoro rounds partial minutes up (`ceil`), Stopwatch rounds down (`floor`), matching
    /// `compactSideBubbleText`. Expanded cards keep `formattedTime` with full seconds.
    public static func collapsedIslandTimeText(
        mode: TimerMode,
        remainingSeconds: TimeInterval,
        elapsedSeconds: TimeInterval
    ) -> String {
        let secs: Int
        switch mode {
        case .pomodoro:
            secs = max(0, Int(ceil(remainingSeconds)))
        case .stopwatch:
            secs = max(0, Int(floor(elapsedSeconds)))
        }
        if secs < 3600 {
            return String(format: "%02d:%02d", secs / 60, secs % 60)
        }
        let totalMinutes: Int
        switch mode {
        case .pomodoro:
            totalMinutes = (secs + 59) / 60
        case .stopwatch:
            totalMinutes = secs / 60
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return hours < 10
            ? String(format: "%dh%02dm", hours, minutes)
            : String(format: "%dh%02d", hours, minutes)
    }

    public var collapsedIslandTimeText: String {
        Self.collapsedIslandTimeText(
            mode: mode,
            remainingSeconds: remainingSeconds,
            elapsedSeconds: elapsedSeconds
        )
    }

    /// Whole minutes for the small round side island: minutes left (rounded up) on a Pomodoro,
    /// minutes done (rounded down) on the stopwatch, so a stopwatch one second in reads 0, not 1.
    public var compactMinutes: Int {
        switch mode {
        case .pomodoro: return Int(ceil(remainingSeconds / 60))
        case .stopwatch: return Int(floor(elapsedSeconds / 60))
        }
    }

    /// Time-with-unit string for the 33pt circular side bubble (`45m`, switching to `36s` under 1 min).
    public static func compactSideBubbleText(
        mode: TimerMode,
        remainingSeconds: TimeInterval,
        elapsedSeconds: TimeInterval
    ) -> String {
        switch mode {
        case .pomodoro:
            let secs = max(0, Int(ceil(remainingSeconds)))
            if secs < 60 { return "\(secs)s" }
            return "\(Int(ceil(remainingSeconds / 60)))m"
        case .stopwatch:
            let secs = max(0, Int(floor(elapsedSeconds)))
            if secs < 60 { return "\(secs)s" }
            return "\(secs / 60)m"
        }
    }

    public var compactSideBubbleText: String {
        Self.compactSideBubbleText(mode: mode, remainingSeconds: remainingSeconds, elapsedSeconds: elapsedSeconds)
    }

    public var todaySessions: [CompletedSession] {
        // A session belongs to the local calendar day it ended on (see `sessions(in:now:calendar:)`).
        let cal = Calendar.current
        let now = wallNow()
        return sessions.filter { cal.isDate($0.endedAt, inSameDayAs: now) }
    }

    public var todayTotalSeconds: Int {
        todayTotals.totalSeconds
    }

    public var todaySessionCount: Int {
        todayTotals.count
    }

    /// Today's total and count in a single pass over `sessions`, without building the filtered
    /// array. The summary line is redrawn several times a second while the timer runs and used
    /// to scan the whole history twice per redraw.
    public var todayTotals: (totalSeconds: Int, count: Int) {
        Self.dayTotals(of: sessions, sameDayAs: wallNow(), calendar: .current)
    }

    /// Pure form of `todayTotals`: same rule as `todaySessions` (the local day a session ended on).
    public nonisolated static func dayTotals(
        of sessions: [CompletedSession],
        sameDayAs day: Date,
        calendar: Calendar
    ) -> (totalSeconds: Int, count: Int) {
        var total = 0
        var count = 0
        for session in sessions where calendar.isDate(session.endedAt, inSameDayAs: day) {
            total += session.durationSeconds
            count += 1
        }
        return (total, count)
    }

    public func todayFormatted(language: ResolvedLanguage) -> String {
        let totals = todayTotals
        let total = totals.totalSeconds
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let duration = hours > 0 ? "\(hours)h \(mins)m" : "\(mins)m"
        let count = totals.count
        switch language {
        case .english:
            return "Today \(duration) · \(count) \(count == 1 ? "session" : "sessions")"
        case .zhHans, .zhHant:
            return "今日 \(duration) · \(count) 段"
        case .japanese:
            return "今日 \(duration) · \(count) セッション"
        case .french:
            return "Aujourd’hui \(duration) · \(count) \(count == 1 ? "session" : "sessions")"
        case .spanish:
            return "Hoy \(duration) · \(count) \(count == 1 ? "sesión" : "sesiones")"
        case .korean:
            return "오늘 \(duration) · \(count)회"
        }
    }

    public func todayFormatted(english: Bool) -> String {
        todayFormatted(language: english ? .english : .zhHans)
    }

    // MARK: - History

    /// Color shown for sessions whose tag has since been deleted.
    public static let orphanTagColorHex = "#94A3B8"

    /// Recorded sessions that ended inside `range`, newest first.
    ///
    /// Days are local calendar days of `calendar` (the user's time zone by default). A session is
    /// counted whole on the day it ended, so one running from 23:30 to 00:10 is part of the new day.
    /// Day boundaries come from the calendar, so a 23- or 25-hour daylight-saving day is handled.
    public func sessions(in range: HistoryRange, now: Date = Date(), calendar: Calendar = .current) -> [CompletedSession] {
        let cal = calendar
        let filtered: [CompletedSession]
        switch range {
        case .all:
            filtered = sessions
        case .today, .last7Days:
            let startOfToday = cal.startOfDay(for: now)
            let daysBack = (range == .today) ? 0 : 6
            let start = cal.date(byAdding: .day, value: -daysBack, to: startOfToday) ?? startOfToday
            let end = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            filtered = sessions.filter { $0.endedAt >= start && $0.endedAt < end }
        }
        return filtered.sorted { $0.endedAt > $1.endedAt }
    }

    /// The tag's current color; a renamed tag is still found by id, a deleted one turns gray.
    public func tagColorHex(tagId: UUID?, tagName: String) -> String {
        if let tagId, let match = tags.first(where: { $0.id == tagId }) {
            return match.colorHex
        }
        if let match = tags.first(where: { $0.name == tagName }) {
            return match.colorHex
        }
        return Self.orphanTagColorHex
    }

    /// Time per tag inside `range`, largest share first.
    public func tagSummaries(in range: HistoryRange, now: Date = Date(), calendar: Calendar = .current) -> [TagSummary] {
        let list = sessions(in: range, now: now, calendar: calendar)
        let grandTotal = list.reduce(0) { $0 + $1.durationSeconds }
        var order: [String] = []
        var buckets: [String: (seconds: Int, count: Int, colorHex: String)] = [:]
        for session in list {
            if var bucket = buckets[session.tagName] {
                bucket.seconds += session.durationSeconds
                bucket.count += 1
                buckets[session.tagName] = bucket
            } else {
                order.append(session.tagName)
                buckets[session.tagName] = (
                    seconds: session.durationSeconds,
                    count: 1,
                    colorHex: tagColorHex(tagId: session.tagId, tagName: session.tagName)
                )
            }
        }
        return order
            .compactMap { name -> TagSummary? in
                guard let bucket = buckets[name] else { return nil }
                return TagSummary(
                    tagName: name,
                    colorHex: bucket.colorHex,
                    totalSeconds: bucket.seconds,
                    sessionCount: bucket.count,
                    fraction: grandTotal > 0 ? Double(bucket.seconds) / Double(grandTotal) : 0
                )
            }
            .sorted { lhs, rhs in
                if lhs.totalSeconds != rhs.totalSeconds { return lhs.totalSeconds > rhs.totalSeconds }
                return lhs.tagName < rhs.tagName
            }
    }

    public func deleteSession(id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        sessions.removeAll { $0.id == id }
        saveState()
    }

    public func clearAllSessions() {
        guard !sessions.isEmpty else { return }
        sessions.removeAll()
        saveState()
    }

    // MARK: - Controls

    public func togglePlayPause() {
        isRunning ? pause() : start()
    }

    public func start() {
        guard !isRunning else { return }
        clearCompletionInfo()
        if mode == .pomodoro && lockedPhaseDuration == nil {
            lockedPhaseDuration = configuredPhaseDuration
        }
        runStartMonotonic = monotonicNow()
        isRunning = true
        startTicker()
    }

    public func pause() {
        guard isRunning else { return }
        syncElapsed()
        accumulatedSeconds = elapsedSeconds
        runStartMonotonic = nil
        isRunning = false
        stopTicker()
        saveState()
    }

    /// System is about to sleep / lid closed: pause any running timer so sleep time is never counted.
    public func handleSystemWillSleep() {
        guard isRunning else { return }
        pause()
    }

    /// App is quitting: pause and persist any in-progress elapsed seconds so next launch resumes paused.
    public func prepareForTermination() {
        if isRunning {
            pause()
        } else if elapsedSeconds > 0 {
            saveState()
        }
    }

    public func reset() {
        // Up to one tick (1s) may have passed since the last refresh; count it before logging.
        if isRunning { syncElapsed() }
        stopTicker()
        if mode == .stopwatch && elapsedSeconds >= 60 {
            recordSession(durationSeconds: Int(elapsedSeconds))
        }
        setIfChanged(\.isRunning, false)
        runStartMonotonic = nil
        lockedPhaseDuration = nil
        accumulatedSeconds = 0
        setIfChanged(\.elapsedSeconds, 0)
        saveState()
    }

    public func skipPhase() {
        if isRunning { syncElapsed() }
        stopTicker()
        if mode == .pomodoro {
            if phase == .focus && elapsedSeconds >= 60 {
                recordSession(durationSeconds: Int(elapsedSeconds))
            }
            advancePomodoroPhase()
        } else {
            if elapsedSeconds >= 60 {
                recordSession(durationSeconds: Int(elapsedSeconds))
            }
        }
        isRunning = false
        runStartMonotonic = nil
        lockedPhaseDuration = nil
        accumulatedSeconds = 0
        elapsedSeconds = 0
        saveState()
    }

    public func setMode(_ newMode: TimerMode) {
        guard mode != newMode else { return }
        pause()
        // Leaving the stopwatch keeps what was timed, the same as Reset / Finish do; it used to be
        // dropped without a trace.
        if mode == .stopwatch && elapsedSeconds >= 60 {
            recordSession(durationSeconds: Int(elapsedSeconds))
        }
        lockedPhaseDuration = nil
        accumulatedSeconds = 0
        elapsedSeconds = 0
        mode = newMode
        saveState()
    }

    /// Allowed ranges, the same as the Settings steppers.
    public static let focusMinutesRange = 1...300
    public static let shortBreakMinutesRange = 1...60
    public static let longBreakMinutesRange = 1...90
    public static let stopwatchCycleMinutesRange = 5...240

    /// Exact focus length in seconds: 30 s up to the same 300 min as `focusMinutesRange`.
    /// 1 s ... 5 h. (Was 30 s; shorter lengths were asked for, e.g. for quick tests and drills.)
    public static let focusDurationSecondsRange = 1...18000

    /// Whole minutes shown for a focus length in seconds (`90` -> 2, `30` -> 1).
    public nonisolated static func roundedFocusMinutes(forSeconds seconds: Int) -> Int {
        max(1, Int((Double(seconds) / 60.0).rounded()))
    }

    public func setCustomFocusMinutes(_ minutes: Int) {
        let clamped = min(max(minutes, Self.focusMinutesRange.lowerBound), Self.focusMinutesRange.upperBound)
        // Choosing the length already in effect assigns nothing, so it publishes nothing.
        if settings.focusMinutes != clamped || settings.effectiveFocusDurationSeconds != clamped * 60 {
            var copy = settings
            copy.focusMinutes = clamped
            copy.focusDurationSeconds = clamped * 60
            settings = copy
        }
        restartIdleFocusBlock()
        saveState()
    }

    /// Sub-minute precision for the focus length (dial, `1.5` / `1:30` input). `focusMinutes` is
    /// kept in step, rounded, for everything that still reads whole minutes.
    public func setCustomFocusDuration(seconds: Int) {
        let range = Self.focusDurationSecondsRange
        let clamped = min(max(seconds, range.lowerBound), range.upperBound)
        var copy = settings
        copy.focusDurationSeconds = clamped
        copy.focusMinutes = Self.roundedFocusMinutes(forSeconds: clamped)
        // The dial calls this on every drag step: an unchanged length neither publishes nor saves.
        guard Self.clamped(copy) != settings else { return }
        restartIdleFocusBlock()
        updateSettings(copy)
    }

    /// Sets the duration of the active Pomodoro phase (`focus`, `shortBreak`, or `longBreak`)
    /// when no session is currently in progress.
    public func setCurrentPhaseDuration(seconds: Int) {
        guard mode == .pomodoro, !hasActiveSession else { return }
        switch phase {
        case .focus:
            setCustomFocusDuration(seconds: seconds)
        case .shortBreak:
            let mins = min(max(Self.roundedFocusMinutes(forSeconds: seconds), Self.shortBreakMinutesRange.lowerBound), Self.shortBreakMinutesRange.upperBound)
            var copy = settings
            copy.shortBreakMinutes = mins
            guard copy != settings else { return }
            updateSettings(copy)
        case .longBreak:
            let mins = min(max(Self.roundedFocusMinutes(forSeconds: seconds), Self.longBreakMinutesRange.lowerBound), Self.longBreakMinutesRange.upperBound)
            var copy = settings
            copy.longBreakMinutes = mins
            guard copy != settings else { return }
            updateSettings(copy)
        }
    }

    /// Nudges the current Pomodoro phase duration by `deltaSeconds` when idle.
    public func nudgeCurrentPhaseDuration(deltaSeconds: Int) {
        guard mode == .pomodoro, !hasActiveSession else { return }
        let current = Int(configuredPhaseDuration.rounded())
        setCurrentPhaseDuration(seconds: current + deltaSeconds)
    }

    /// Puts `seconds` (clamped to 30 s ... 5 h) into quick length `index` and saves it. If another
    /// chip already has that length the two become one (the earlier one stays).
    public func setFocusPreset(at index: Int, seconds: Int) {
        guard settings.focusPresetSeconds.indices.contains(index) else { return }
        var presets = settings.focusPresetSeconds
        presets[index] = seconds
        setFocusPresets(presets)
    }

    /// Saves a whole new list of quick lengths (a reorder from dragging, say), normalized.
    public func setFocusPresets(_ presets: [Int]) {
        var copy = settings
        copy.focusPresetSeconds = TimerSettings.normalizedFocusPresets(presets)
        guard copy != settings else { return }
        updateSettings(copy)
    }

    /// Whether there is room for one more quick length.
    public var canAddFocusPreset: Bool {
        settings.focusPresetSeconds.count < TimerSettings.maxFocusPresets
    }

    /// Adds `seconds` as the last quick length; nothing happens when the row is full or a chip
    /// already has that length.
    public func addFocusPreset(seconds: Int) {
        guard canAddFocusPreset else { return }
        setFocusPresets(settings.focusPresetSeconds + [seconds])
    }

    /// Removes quick length `index`; the last one left stays.
    public func removeFocusPreset(at index: Int) {
        var presets = settings.focusPresetSeconds
        guard presets.count > 1, presets.indices.contains(index) else { return }
        presets.remove(at: index)
        setFocusPresets(presets)
    }

    /// Moves quick length `from` to position `to` (both indices into the current list).
    public func moveFocusPreset(from: Int, to: Int) {
        var presets = settings.focusPresetSeconds
        guard presets.indices.contains(from), presets.indices.contains(to), from != to else { return }
        let value = presets.remove(at: from)
        presets.insert(value, at: to)
        setFocusPresets(presets)
    }

    /// The out-of-the-box quick lengths (25 / 45 / 60 / 100 min) again.
    public func resetFocusPresets() {
        setFocusPresets(TimerSettings.defaultFocusPresetSeconds)
    }

    /// A new focus length while a focus block is not running starts that block over at the new
    /// length (also dropping the length locked in by a paused one).
    private func restartIdleFocusBlock() {
        guard mode == .pomodoro && phase == .focus && !isRunning else { return }
        accumulatedSeconds = 0
        lockedPhaseDuration = nil
        setIfChanged(\.elapsedSeconds, 0)
    }

    /// Finishes the stopwatch: logs what was timed (anything from one second up) and returns to
    /// zero. Does nothing in Pomodoro mode.
    public func finishStopwatchSession() {
        guard mode == .stopwatch else { return }
        if isRunning { syncElapsed() }
        stopTicker()
        if elapsedSeconds >= 1 {
            recordSession(durationSeconds: max(1, Int(elapsedSeconds.rounded())))
        }
        setIfChanged(\.isRunning, false)
        runStartMonotonic = nil
        lockedPhaseDuration = nil
        accumulatedSeconds = 0
        setIfChanged(\.elapsedSeconds, 0)
        saveState()
    }

    /// Reads a focus length typed by the user and returns it in seconds, clamped to
    /// `focusDurationSecondsRange`, or nil when it is not a length:
    /// `25` / `1.5` (minutes), `1:30` (MM:SS), `1:30:00` (H:MM:SS), `90s` (seconds), `2m`
    /// (minutes), `2h` / `1.5h` (hours), `1h30m` / `1h30` (hours and minutes).
    public nonisolated static func parseDurationInput(_ raw: String) -> Int? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        text = text.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: ",", with: ".")
        text = text.replacingOccurrences(of: " ", with: "")
        guard !text.isEmpty else { return nil }

        /// Digits with at most one decimal point; no signs, exponents, "nan" or "inf".
        func number(_ s: String) -> Double? {
            guard !s.isEmpty,
                  s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
                  s.filter({ $0 == "." }).count <= 1,
                  s.contains(where: { $0.isNumber }),
                  let value = Double(s), value.isFinite else { return nil }
            return value
        }
        func wholeNumber(_ s: String) -> Int? {
            guard !s.isEmpty, s.count <= 6, s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(s)
        }

        /// One number with an optional unit (minutes when it has none): `25`, `1.5m`, `90s`, `2h`.
        func singleUnit(_ part: String) -> Double? {
            var unitSeconds = 60.0
            var digits = part
            // Longest spellings first: "mins" must not be read as "min" + a seconds "s", nor
            // "hours" as "hour" + "s".
            let suffixes: [(String, Double)] = [
                ("hours", 3600), ("hour", 3600), ("hrs", 3600), ("hr", 3600), ("小时", 3600), ("小時", 3600),
                ("时", 3600), ("時", 3600), ("h", 3600),
                ("minutes", 60), ("mins", 60), ("min", 60), ("分钟", 60), ("分鐘", 60), ("分", 60), ("m", 60),
                ("seconds", 1), ("secs", 1), ("sec", 1), ("秒", 1), ("s", 1)
            ]
            if let match = suffixes.first(where: { digits.hasSuffix($0.0) }) {
                digits = String(digits.dropLast(match.0.count))
                unitSeconds = match.1
            }
            guard let value = number(digits) else { return nil }
            return value * unitSeconds
        }

        let totalSeconds: Double
        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 3 {
                // H:MM:SS
                guard let hours = wholeNumber(parts[0].isEmpty ? "0" : parts[0]),
                      let minutes = wholeNumber(parts[1]), minutes < 60,
                      let seconds = wholeNumber(parts[2]), seconds < 60 else { return nil }
                totalSeconds = Double(hours * 3600 + minutes * 60 + seconds)
            } else {
                // M:SS
                guard parts.count == 2,
                      let minutes = wholeNumber(parts[0].isEmpty ? "0" : parts[0]),
                      let seconds = wholeNumber(parts[1]),
                      seconds < 60 else { return nil }
                totalSeconds = Double(minutes * 60 + seconds)
            }
        } else if let marker = ["hours", "hour", "hrs", "hr", "小时", "小時", "时", "時", "h"]
                    .compactMap({ m in text.range(of: m).map { (m, $0) } }).first,
                  marker.1.upperBound < text.endIndex {
            // Hours followed by more: `1h30m`, `1h30` (minutes), `1小时30分`.
            guard let hours = number(String(text[..<marker.1.lowerBound])),
                  let rest = singleUnit(String(text[marker.1.upperBound...])) else { return nil }
            totalSeconds = (hours * 3600 + rest).rounded()
        } else {
            guard let value = singleUnit(text) else { return nil }
            totalSeconds = value.rounded()
        }
        guard totalSeconds.isFinite, totalSeconds > 0 else { return nil }
        // Same bounds as `focusDurationSecondsRange` (1 s ... 300 min).
        return Int(min(max(totalSeconds, 1), 18000))
    }

    /// A length in minutes only, as Settings shows every duration (the unit is written once, after
    /// the row): `25`, `100`, `1:30` and `100:30` (M:SS) when it is not whole minutes.
    /// `parseDurationInput` reads it back to the same length.
    public nonisolated static func minutesFieldText(forSeconds seconds: Int) -> String {
        let s = max(0, seconds)
        if s % 60 == 0 { return "\(s / 60)" }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The text `parseDurationInput` reads back to the same length, matching the hour wheel
    /// from an hour up: `25`, `1:30` (M:SS) under an hour; `2h`, `1h40m`, `1:40:30` (H:MM:SS).
    public nonisolated static func durationInputText(forSeconds seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 3600 {
            if s % 60 == 0 { return "\(s / 60)" }
            return String(format: "%d:%02d", s / 60, s % 60)
        }
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if sec != 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return m == 0 ? "\(h)h" : "\(h)h\(m)m"
    }

    /// The custom-duration scroll wheels: hours, minutes and seconds, as in the Clock app's timer.
    public nonisolated static let durationWheelHourRange = 0...5
    public nonisolated static let durationWheelMinuteRange = 0...59
    public nonisolated static let durationWheelSecondRange = 0...59

    /// A focus length (clamped to 1 s ... 5 h) as the wheels' hours, minutes and seconds.
    public nonisolated static func durationWheelComponents(forSeconds seconds: Int) -> (hours: Int, minutes: Int, seconds: Int) {
        let s = min(max(seconds, 1), 18000)
        return (s / 3600, (s % 3600) / 60, s % 60)
    }

    /// What the wheels add up to, clamped to 1 s ... 5 h (0:00:00 → 0:00:01, 5:00:20 → 5:00:00).
    public nonisolated static func durationWheelTotalSeconds(hours: Int, minutes: Int, seconds: Int) -> Int {
        func clamp(_ v: Int, _ r: ClosedRange<Int>) -> Int { min(max(v, r.lowerBound), r.upperBound) }
        let total = clamp(hours, durationWheelHourRange) * 3600
            + clamp(minutes, durationWheelMinuteRange) * 60
            + clamp(seconds, durationWheelSecondRange)
        return min(max(total, 1), 18000)
    }

    public func updateSettings(_ newSettings: TimerSettings) {
        settings = Self.clamped(newSettings)
        if !settings.soundEnabled {
            soundPlayer.stop()
        }
        saveState()
    }

    public func removeCustomSound(fileName: String) throws {
        try soundPlayer.deleteCustomSound(fileName: fileName)
        var updated = settings
        var changed = false
        if updated.focusEndSound == .custom(fileName) {
            updated.focusEndSound = .defaultFocusEnd
            changed = true
        }
        if updated.breakEndSound == .custom(fileName) {
            updated.breakEndSound = .defaultBreakEnd
            changed = true
        }
        if changed {
            updateSettings(updated)
        }
    }

    public static func clamped(_ s: TimerSettings) -> TimerSettings {
        func clamp(_ v: Int, _ r: ClosedRange<Int>) -> Int { min(max(v, r.lowerBound), r.upperBound) }
        var c = s
        c.focusMinutes = clamp(s.focusMinutes, focusMinutesRange)
        if let seconds = s.focusDurationSeconds {
            let exact = clamp(seconds, focusDurationSecondsRange)
            // The exact length only stands while it agrees with `focusMinutes`. A caller that
            // changed the minutes alone (or a hand-edited file) means the minutes.
            c.focusDurationSeconds = roundedFocusMinutes(forSeconds: exact) == c.focusMinutes ? exact : nil
        }
        c.shortBreakMinutes = clamp(s.shortBreakMinutes, shortBreakMinutesRange)
        c.longBreakMinutes = clamp(s.longBreakMinutes, longBreakMinutesRange)
        c.stopwatchCycleMinutes = clamp(s.stopwatchCycleMinutes, stopwatchCycleMinutesRange)
        c.focusPresetSeconds = TimerSettings.normalizedFocusPresets(s.focusPresetSeconds)
        c.soundVolume = TimerSettings.clampSoundVolume(s.soundVolume)
        return c
    }

    // MARK: - Completion Card

    public func dismissCompletionInfo() {
        clearCompletionInfo()
    }

    public func startNextPhaseFromCompletion() {
        clearCompletionInfo()
        start()
    }

    /// `@Published` sends `objectWillChange` on every assignment, even of an equal value, and
    /// every view observing the store then re-renders. Clearing an already-clear completion card
    /// (each Start, each dismissal) or resetting an idle timer used to do exactly that.
    private func clearCompletionInfo() {
        if activeCompletionInfo != nil {
            activeCompletionInfo = nil
            soundPlayer.stop()
        }
    }

    private func setIfChanged<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<TimerStore, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    /// Shows a sample completion card without touching the running timer (Settings preview button).
    public func triggerPreviewCompletionAlert() {
        let tag = currentTag
        activeCompletionInfo = PhaseCompletionInfo(
            id: UUID(),
            completedPhase: .focus,
            nextPhase: .shortBreak,
            nextPhaseMinutes: settings.shortBreakMinutes,
            tagName: tag?.name ?? L10n.t("学习", "Study", language: preferredLanguage),
            tagColorHex: tag?.colorHex ?? StudyTag.defaultColorHex,
            completedMinutes: settings.focusMinutes,
            todaySummary: todayFormatted(language: preferredLanguage),
            completedAt: Date()
        )
    }

    private func minutes(for phase: PomodoroPhase) -> Int {
        switch phase {
        case .focus: return settings.focusMinutes
        case .shortBreak: return settings.shortBreakMinutes
        case .longBreak: return settings.longBreakMinutes
        }
    }

    // MARK: - Custom Tag CRUD

    public func selectTag(id: UUID?) {
        if selectedTagId != id { selectedTagId = id }
        saveState()
    }

    @discardableResult
    public func addTag(name: String, colorHex: String) -> StudyTag? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tag = StudyTag(name: trimmed, colorHex: colorHex)
        tags.append(tag)
        selectedTagId = tag.id
        saveState()
        return tag
    }

    public func renameTag(id: UUID, name: String, colorHex: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = tags.firstIndex(where: { $0.id == id }) else { return }
        tags[idx].name = trimmed
        if let colorHex {
            tags[idx].colorHex = colorHex
        }
        saveState()
    }

    public func deleteTag(id: UUID) {
        guard tags.count > 1 else { return }
        tags.removeAll { $0.id == id }
        if selectedTagId == id {
            selectedTagId = tags.first?.id
        }
        saveState()
    }

    // MARK: - Testing & Tick

    public func tick() {
        guard isRunning, let start = runStartMonotonic else { return }
        elapsedSeconds = accumulatedSeconds + max(0, monotonicNow() - start)
        if mode == .pomodoro && elapsedSeconds >= totalPhaseDuration {
            completePomodoroPhase()
        }
    }

    /// Deterministic helper for unit tests to simulate elapsed seconds without sleeping.
    public func simulateElapsed(_ seconds: TimeInterval) {
        accumulatedSeconds = max(0, seconds)
        elapsedSeconds = accumulatedSeconds
        if isRunning {
            runStartMonotonic = monotonicNow()
        }
        if mode == .pomodoro && elapsedSeconds >= totalPhaseDuration {
            completePomodoroPhase()
        }
    }

    // MARK: - Internals

    private func syncElapsed() {
        guard let start = runStartMonotonic else { return }
        elapsedSeconds = accumulatedSeconds + max(0, monotonicNow() - start)
    }

    private func completePomodoroPhase() {
        stopTicker()
        isRunning = false
        runStartMonotonic = nil
        let completedDuration = Int(totalPhaseDuration)
        let finishedPhase = phase
        let tag = currentTag
        if finishedPhase == .focus {
            recordSession(durationSeconds: completedDuration)
        }
        notifyPhaseCompletion(completedPhase: finishedPhase)
        advancePomodoroPhase()
        lockedPhaseDuration = nil
        accumulatedSeconds = 0
        elapsedSeconds = 0
        activeCompletionInfo = PhaseCompletionInfo(
            id: UUID(),
            completedPhase: finishedPhase,
            nextPhase: phase,
            nextPhaseMinutes: minutes(for: phase),
            tagName: tag?.name ?? L10n.t("学习", "Study", language: preferredLanguage),
            tagColorHex: tag?.colorHex ?? StudyTag.defaultColorHex,
            completedMinutes: max(1, completedDuration / 60),
            todaySummary: todayFormatted(language: preferredLanguage),
            completedAt: wallNow()
        )
    }

    private func advancePomodoroPhase() {
        switch phase {
        case .focus:
            phase = (todaySessionCount > 0 && todaySessionCount % 4 == 0) ? .longBreak : .shortBreak
        case .shortBreak, .longBreak:
            phase = .focus
        }
        saveState()
    }

    private func recordSession(durationSeconds: Int) {
        let tag = currentTag
        let session = CompletedSession(
            tagId: tag?.id,
            tagName: tag?.name ?? L10n.t("学习", "Study", english: prefersEnglish),
            mode: mode,
            durationSeconds: durationSeconds,
            endedAt: wallNow()
        )
        sessions.append(session)
        saveState()
    }

    private func startTicker() {
        stopTicker()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        // A little slack lets macOS batch this wake-up with others (energy); elapsed time comes from
        // the monotonic clock, so a late tick never loses time.
        t.tolerance = Self.tickTolerance
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    /// How often a running timer refreshes `elapsedSeconds`. Ring animations (`.linear(duration: 1.0)`)
    /// interpolate smoothly between 1 Hz ticks.
    public static let tickInterval: TimeInterval = 1.0
    /// 10% of `tickInterval`, Apple's suggested minimum for timer coalescing.
    public static let tickTolerance: TimeInterval = 0.1

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func notifyPhaseCompletion(completedPhase: PomodoroPhase) {
        guard enableSystemAlerts else { return }
        let plan = PhaseCompletionAlertPlan.make(
            soundEnabled: settings.soundEnabled,
            notificationsEnabled: settings.notificationsEnabled,
            islandPresentsCompletion: islandPresentsCompletion
        )
        if plan.playAppSound {
            soundPlayer.play(
                settings.sound(for: completedPhase),
                volume: settings.soundVolume,
                previewTag: "alarm"
            )
        }
        guard plan.sendBanner else { return }
        let content = UNMutableNotificationContent()
        content.title = "Tokenisle"
        let tagName = currentTag?.name ?? L10n.t("学习", "Study", language: preferredLanguage)
        content.body = completedPhase == .focus
            ? L10n.t("专注时段已完成 (\(tagName))，休息一下吧。", "Focus session complete (\(tagName)). Time for a break.", language: preferredLanguage)
            : L10n.t("休息结束，准备开始下一段专注。", "Break’s over. Ready for your next focus session.", language: preferredLanguage)
        // One chime only: the app already played its own sound when sound is on.
        if plan.bannerSound {
            content.sound = .default
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { notificationSettings in
            switch NotificationPermissionStep.next(for: notificationSettings.authorizationStatus) {
            case .post:
                center.add(req)
            case .askThenPost:
                // First banner ever: this is when the system asks, with the reason on screen.
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { center.add(req) }
                }
            case .skip:
                // Turned down once: macOS would not ask again anyway, and the app does not nag.
                break
            }
        }
    }

    // MARK: - Persistence

    public func saveState() {
        let payload = PersistedState(
            mode: mode,
            phase: phase,
            settings: settings,
            tags: tags,
            selectedTagId: selectedTagId,
            sessions: sessions,
            savedElapsedSeconds: elapsedSeconds > 0 ? elapsedSeconds : nil,
            savedLockedPhaseDuration: elapsedSeconds > 0 ? lockedPhaseDuration : nil
        )
        JSONFileStore.save(payload, to: paths.timerStateURL)
    }

    /// A file that cannot be read at all is moved aside (`.corrupt-<time>`) and defaults are used;
    /// a file with some unreadable entries is loaded without them and a copy of it is kept.
    /// Either way the next save cannot destroy the user's only copy of their history.
    private func loadState() {
        let url = paths.timerStateURL
        let loaded: PersistedState
        switch JSONFileStore.load(PersistedState.self, from: url, now: wallNow()) {
        case .missing:
            return
        case .corrupt(let backupURL):
            loadBackupURL = backupURL
            return
        case .loaded(let value):
            loaded = value
        }
        if loaded.droppedEntryCount > 0 {
            loadBackupURL = JSONFileStore.copyAside(url, now: wallNow())
        }
        mode = loaded.mode
        phase = loaded.phase
        settings = Self.clamped(loaded.settings)
        tags = loaded.tags.isEmpty ? StudyTag.defaultTags : loaded.tags
        selectedTagId = loaded.selectedTagId
        sessions = loaded.sessions
        if let saved = loaded.savedElapsedSeconds, saved.isFinite, saved > 0 {
            // 1 s is the shortest focus block (`focusDurationSecondsRange`).
            if let locked = loaded.savedLockedPhaseDuration, locked.isFinite, locked >= 1 {
                lockedPhaseDuration = locked
            }
            let maxDuration = totalPhaseDuration
            let clampedElapsed = (mode == .pomodoro) ? min(saved, max(0, maxDuration - 1)) : saved
            accumulatedSeconds = clampedElapsed
            elapsedSeconds = clampedElapsed
        }
    }
}
