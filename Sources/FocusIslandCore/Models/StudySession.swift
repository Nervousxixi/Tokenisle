import Foundation

public enum TimerMode: String, Codable, CaseIterable, Sendable {
    case pomodoro
    case stopwatch

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .pomodoro: return L10n.t("番茄钟", "Pomodoro", language: language)
        case .stopwatch: return L10n.t("正计时", "Stopwatch", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

public enum PomodoroPhase: String, Codable, Sendable {
    case focus
    case shortBreak
    case longBreak

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .focus: return L10n.t("专注", "Focus", language: language)
        case .shortBreak: return L10n.t("短休息", "Short Break", language: language)
        case .longBreak: return L10n.t("长休息", "Long Break", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

public struct StudyTag: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String

    public init(id: UUID = UUID(), name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        colorHex = c.lenient(String.self, forKey: .colorHex) ?? Self.defaultColorHex
    }

    /// Color used when a tag has none (or no tag is selected): the default blue.
    public static let defaultColorHex = "#3B82F6"

    public static let defaultTags: [StudyTag] = [
        StudyTag(name: "Math", colorHex: "#3B82F6"),
        StudyTag(name: "CS", colorHex: "#06B6D4"),
        StudyTag(name: "Reading", colorHex: "#8B5CF6"),
        StudyTag(name: "Writing", colorHex: "#10B981"),
        StudyTag(name: "Research", colorHex: "#F59E0B")
    ]

    public static let presetColorHexes: [String] = [
        "#3B82F6", "#06B6D4", "#6366F1", "#8B5CF6",
        "#10B981", "#F59E0B", "#EC4899", "#EF4444"
    ]

    public static func presetColorName(for hex: String, english: Bool) -> String {
        presetColorName(for: hex, language: english ? .english : .zhHans)
    }

    public static func presetColorName(for hex: String, language: ResolvedLanguage) -> String {
        switch hex.uppercased() {
        case "#3B82F6": return L10n.t("蓝色", "Blue", language: language)
        case "#06B6D4": return L10n.t("青色", "Cyan", language: language)
        case "#6366F1": return L10n.t("靛蓝色", "Indigo", language: language)
        case "#8B5CF6": return L10n.t("紫色", "Purple", language: language)
        case "#10B981": return L10n.t("绿色", "Green", language: language)
        case "#F59E0B": return L10n.t("琥珀色", "Amber", language: language)
        case "#EC4899": return L10n.t("粉色", "Pink", language: language)
        case "#EF4444": return L10n.t("红色", "Red", language: language)
        default: return hex
        }
    }
}

public struct CompletedSession: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var tagId: UUID?
    public var tagName: String
    public var mode: TimerMode
    public var durationSeconds: Int
    public var endedAt: Date

    public init(
        id: UUID = UUID(),
        tagId: UUID?,
        tagName: String,
        mode: TimerMode,
        durationSeconds: Int,
        endedAt: Date = Date()
    ) {
        self.id = id
        self.tagId = tagId
        self.tagName = tagName
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.endedAt = endedAt
    }

    /// Duration and end time are the record itself; everything else falls back to a default so an
    /// older or hand-edited entry is still counted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationSeconds = try c.decode(Int.self, forKey: .durationSeconds)
        endedAt = try c.decode(Date.self, forKey: .endedAt)
        id = c.lenient(UUID.self, forKey: .id) ?? UUID()
        tagId = c.lenient(UUID.self, forKey: .tagId)
        tagName = c.lenient(String.self, forKey: .tagName) ?? "Study"
        mode = c.lenient(TimerMode.self, forKey: .mode) ?? .pomodoro
    }
}

public struct TimerSettings: Codable, Equatable, Sendable {
    /// The one-click focus lengths out of the box (compact card, full dashboard, context menu), in
    /// seconds. The user can change, reorder, add and remove them; they are saved in `focusPresetSeconds`.
    public static let defaultFocusPresetSeconds: [Int] = [1500, 2700, 3600, 6000]
    /// A preset holds any length the focus timer takes: 30 s ... 5 h.
    public static let focusPresetSecondsRange = 1...18000
    /// At most this many quick lengths (they share one row under the timer); at least one.
    public static let maxFocusPresets = 5

    /// One to `maxFocusPresets` lengths, each in `focusPresetSecondsRange` and none twice (two
    /// identical chips would both light up): out-of-range values are clamped, repeats dropped (the
    /// first stays), extras cut. A missing or empty list (older or hand-edited file) is the defaults.
    public static func normalizedFocusPresets(_ presets: [Int]?) -> [Int] {
        var result: [Int] = []
        for value in presets ?? [] {
            let clamped = min(max(value, focusPresetSecondsRange.lowerBound), focusPresetSecondsRange.upperBound)
            if !result.contains(clamped) { result.append(clamped) }
            if result.count == maxFocusPresets { break }
        }
        return result.isEmpty ? defaultFocusPresetSeconds : result
    }

    /// A preset chip's text: whole minutes as `25m` (also past an hour, `100m`), under a minute
    /// as `30s`, anything else as `19m30s`.
    public static func focusPresetLabel(seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        if s % 60 == 0 { return "\(s / 60)m" }
        return "\(s / 60)m\(String(format: "%02d", s % 60))s"
    }

    /// A length spelled out for a menu item: `25 分钟` / `25 min`, `19 分 30 秒` / `19 min 30 sec`,
    /// `45 秒` / `45 sec`.
    public static func focusLengthMenuTitle(seconds: Int, language: ResolvedLanguage) -> String {
        let s = max(0, seconds)
        let m = s / 60, sec = s % 60
        if m == 0 {
            return L10nCatalog.Translations(ja: "\(sec) 秒", fr: "\(sec) s", es: "\(sec) s", ko: "\(sec)초").text(for: language)
                ?? L10n.t("\(sec) 秒", "\(sec) sec", language: language)
        }
        if sec == 0 {
            return L10nCatalog.Translations(ja: "\(m) 分", fr: "\(m) min", es: "\(m) min", ko: "\(m)분").text(for: language)
                ?? L10n.t("\(m) 分钟", "\(m) min", language: language)
        }
        return L10nCatalog.Translations(ja: "\(m) 分 \(sec) 秒", fr: "\(m) min \(sec) s", es: "\(m) min \(sec) s", ko: "\(m)분 \(sec)초").text(for: language)
            ?? L10n.t("\(m) 分 \(sec) 秒", "\(m) min \(sec) sec", language: language)
    }

    public var focusMinutes: Int
    /// Exact focus length in seconds, for sub-minute / fractional lengths (`1:30`, `0.5` min).
    /// Nil in files written before it existed, and whenever `focusMinutes` alone is the truth;
    /// read `effectiveFocusDurationSeconds` instead of this.
    public var focusDurationSeconds: Int?
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    public var stopwatchCycleMinutes: Int
    public var soundEnabled: Bool
    public var focusEndSound: TimerSoundChoice
    public var breakEndSound: TimerSoundChoice
    public var soundVolume: Double
    public var notificationsEnabled: Bool
    /// Keep the display awake while a Pomodoro focus block is running (off by default).
    public var keepAwakeDuringFocus: Bool
    /// The quick lengths in their order, in seconds (see `normalizedFocusPresets`).
    public var focusPresetSeconds: [Int]

    /// The focus length actually used: the exact seconds when set, else `focusMinutes`.
    public var effectiveFocusDurationSeconds: Int {
        focusDurationSeconds ?? (max(1, focusMinutes) * 60)
    }

    public static func clampSoundVolume(_ value: Double) -> Double {
        guard value.isFinite else { return 0.8 }
        return min(max(value, 0.0), 1.0)
    }

    public func sound(for completedPhase: PomodoroPhase) -> TimerSoundChoice {
        switch completedPhase {
        case .focus:
            return focusEndSound
        case .shortBreak, .longBreak:
            return breakEndSound
        }
    }

    public init(
        focusMinutes: Int = 25,
        shortBreakMinutes: Int = 5,
        longBreakMinutes: Int = 15,
        stopwatchCycleMinutes: Int = 60,
        soundEnabled: Bool = true,
        focusEndSound: TimerSoundChoice = .defaultFocusEnd,
        breakEndSound: TimerSoundChoice = .defaultBreakEnd,
        soundVolume: Double = 0.8,
        notificationsEnabled: Bool = true,
        focusDurationSeconds: Int? = nil,
        focusPresetSeconds: [Int] = TimerSettings.defaultFocusPresetSeconds,
        keepAwakeDuringFocus: Bool = false
    ) {
        self.focusPresetSeconds = Self.normalizedFocusPresets(focusPresetSeconds)
        self.focusMinutes = focusMinutes
        self.focusDurationSeconds = focusDurationSeconds
        self.shortBreakMinutes = shortBreakMinutes
        self.longBreakMinutes = longBreakMinutes
        self.stopwatchCycleMinutes = stopwatchCycleMinutes
        self.soundEnabled = soundEnabled
        self.focusEndSound = focusEndSound
        self.breakEndSound = breakEndSound
        self.soundVolume = Self.clampSoundVolume(soundVolume)
        self.notificationsEnabled = notificationsEnabled
        self.keepAwakeDuringFocus = keepAwakeDuringFocus
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TimerSettings()
        focusMinutes = c.lenient(Int.self, forKey: .focusMinutes) ?? d.focusMinutes
        // Missing in older files: `focusMinutes` stays the focus length.
        focusDurationSeconds = c.lenient(Int.self, forKey: .focusDurationSeconds)
        shortBreakMinutes = c.lenient(Int.self, forKey: .shortBreakMinutes) ?? d.shortBreakMinutes
        longBreakMinutes = c.lenient(Int.self, forKey: .longBreakMinutes) ?? d.longBreakMinutes
        stopwatchCycleMinutes = c.lenient(Int.self, forKey: .stopwatchCycleMinutes) ?? d.stopwatchCycleMinutes
        soundEnabled = c.lenient(Bool.self, forKey: .soundEnabled) ?? d.soundEnabled
        focusEndSound = c.lenient(TimerSoundChoice.self, forKey: .focusEndSound) ?? d.focusEndSound
        breakEndSound = c.lenient(TimerSoundChoice.self, forKey: .breakEndSound) ?? d.breakEndSound
        soundVolume = Self.clampSoundVolume(c.lenient(Double.self, forKey: .soundVolume) ?? d.soundVolume)
        notificationsEnabled = c.lenient(Bool.self, forKey: .notificationsEnabled) ?? d.notificationsEnabled
        keepAwakeDuringFocus = c.lenient(Bool.self, forKey: .keepAwakeDuringFocus) ?? d.keepAwakeDuringFocus
        // Missing in files written before presets could be changed: the defaults.
        focusPresetSeconds = Self.normalizedFocusPresets(c.lenient([Int].self, forKey: .focusPresetSeconds))
    }
}
