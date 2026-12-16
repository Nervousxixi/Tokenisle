import Foundation

public enum AIPlatform: String, CaseIterable, Identifiable, Codable, Sendable {
    case claude
    case antigravity
    case gemini
    case chatgpt
    case muse
    case grokBot

    public var id: String { rawValue }

    /// All six platforms are built into every build.
    public static let isGrokBotBuild: Bool = true

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "AGY"
        case .gemini: return "Gemini"
        case .chatgpt: return "ChatGPT"
        case .muse: return "Muse"
        case .grokBot: return "GrokBot"
        }
    }

    public var fullName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity (agy)"
        case .gemini: return "Gemini App"
        case .chatgpt: return "ChatGPT (Codex)"
        case .muse: return "Muse"
        case .grokBot: return "Grok Bot"
        }
    }

    public var symbolName: String {
        switch self {
        case .claude: return "sparkles"
        case .antigravity: return "atom"
        case .gemini: return "star.leadinghalf.filled"
        case .chatgpt: return "bubble.left.and.sparkles"
        case .muse: return "sparkles.rectangle.stack"
        case .grokBot: return "bolt.circle.fill"
        }
    }

    /// Used-percent thresholds for the orange (warning) and red (critical) states (default 75 / 90).
    public var alertThresholds: (warning: Double, critical: Double) {
        (75, 90)
    }

    /// Alert level for one usage percentage on this platform (both thresholds inclusive).
    public func alertLevel(forUsedPercent percent: Double, thresholds: UsageAlertThresholds? = nil) -> AlertLevel {
        let resolved = thresholds ?? UsageAlertThresholds(warningPercent: alertThresholds.warning, criticalPercent: alertThresholds.critical)
        if percent >= resolved.criticalPercent { return .critical }
        if percent >= resolved.warningPercent { return .warning }
        return .normal
    }
}

/// Customizable warning and critical usage thresholds per platform.
public struct UsageAlertThresholds: Codable, Equatable, Sendable {
    public var warningPercent: Double
    public var criticalPercent: Double

    public static let `default` = UsageAlertThresholds(warningPercent: 75, criticalPercent: 90)

    public init(warningPercent: Double = 75, criticalPercent: Double = 90) {
        let w = min(max(warningPercent, 10), 98)
        let c = min(max(criticalPercent, w + 1), 100)
        self.warningPercent = w
        self.criticalPercent = c
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let w = (try? c.decodeIfPresent(Double.self, forKey: .warningPercent)) ?? 75
        let cr = (try? c.decodeIfPresent(Double.self, forKey: .criticalPercent)) ?? 90
        self.init(warningPercent: w, criticalPercent: cr)
    }
}

public struct UsageWindow: Codable, Equatable, Sendable {
    public var label: String
    public var usedPercent: Double
    public var resetsAt: Date?

    public init(label: String, usedPercent: Double, resetsAt: Date? = nil) {
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }
}

/// Whether usage numbers and bars read as "how much is used" or "how much is left".
///
/// Display only: alert levels are always worked out from the used percentage, so a 75% warning
/// threshold is the same moment as "25% left" in remaining mode.
public enum UsageDisplayMode: String, Codable, CaseIterable, Equatable, Sendable {
    case used
    case remaining

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .used: return L10n.t("已用比例", "Used %", language: language)
        case .remaining: return L10n.t("剩余比例", "Remaining %", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }

    /// The percentage to show for a used percentage, in `0...100`.
    public func displayedPercent(forUsedPercent used: Double) -> Double {
        let clamped = min(max(used, 0), 100)
        return self == .used ? clamped : 100 - clamped
    }

    /// The whole number shown. Remaining is `100 -` the rounded used number, so the two modes
    /// always add up to 100 (10.5% used reads 11% used / 89% left, never 11 / 90).
    public func displayedWholePercent(forUsedPercent used: Double) -> Int {
        let usedWhole = Int(min(max(used, 0), 100).rounded())
        return self == .used ? usedWhole : 100 - usedWhole
    }

    /// Bar / ring fill in `0...1`.
    public func displayedFraction(forUsedPercent used: Double) -> Double {
        displayedPercent(forUsedPercent: used) / 100
    }

    /// `89%` when compact; `11% used` / `已用 11%` or `89% left` / `剩余 89%` when verbose.
    public func formattedPercent(forUsedPercent used: Double, language: ResolvedLanguage, verbose: Bool = false) -> String {
        let whole = displayedWholePercent(forUsedPercent: used)
        guard verbose else { return "\(whole)%" }
        switch self {
        case .used: return L10n.t("已用 \(whole)%", "\(whole)% used", language: language)
        case .remaining: return L10n.t("剩余 \(whole)%", "\(whole)% left", language: language)
        }
    }

    /// A threshold typed in this mode, back as the used % it is stored as (`25` left is `75` used).
    public func usedPercent(forDisplayedPercent displayed: Int) -> Double {
        let clamped = Double(min(max(displayed, 0), 100))
        return self == .used ? clamped : 100 - clamped
    }

    /// What the warning field accepts in this mode: used `10...98`, i.e. `2...90` left.
    public var warningThresholdInputRange: ClosedRange<Int> {
        self == .used ? 10...98 : 2...90
    }

    /// What the critical field accepts in this mode: used `11...100`, i.e. `0...89` left.
    public var criticalThresholdInputRange: ClosedRange<Int> {
        self == .used ? 11...100 : 0...89
    }

    /// Which way a threshold reads: alert at or above it (used), or at or below it (remaining).
    public var thresholdComparisonSymbol: String {
        self == .used ? "≥" : "≤"
    }

    /// The warning / critical thresholds as they read in this mode (`75 / 90` used is
    /// `25 / 10` left).
    public func displayedThresholds(_ thresholds: UsageAlertThresholds) -> (warning: Int, critical: Int) {
        (
            displayedWholePercent(forUsedPercent: thresholds.warningPercent),
            displayedWholePercent(forUsedPercent: thresholds.criticalPercent)
        )
    }
}

/// How the docked (collapsed) screen-edge HUD looks.
public enum EdgeHUDStyle: String, Codable, CaseIterable, Equatable, Sendable {
    /// A thin breathing strip on the screen edge; hovering slides the dashboard out.
    case minimalStrip
    /// A frosted glass tab on the screen edge with a timer badge and one ring per AI platform.
    case sideGlassDock
    /// An airy floating frosted-glass pill inset 8pt from the screen edge.
    case floatingPillDock
    /// A sleek OLED-black glass pill matching the top Tokenisle Dynamic Island.
    case obsidianMinimalDock
    /// A 44pt ultra-slim icon-only rail without text labels; hover any ring for details.
    case compactRailDock

    public var isSideDock: Bool {
        self != .minimalStrip
    }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .minimalStrip: return L10n.t("极简呼吸条", "Minimal Strip", language: language)
        case .sideGlassDock: return L10n.t("侧边玻璃停靠栏", "Side Glass Dock", language: language)
        case .floatingPillDock: return L10n.t("悬浮液态胶囊", "Floating Liquid Pill", language: language)
        case .obsidianMinimalDock: return L10n.t("曜石极简柱", "Obsidian Minimal", language: language)
        case .compactRailDock: return L10n.t("纤细极简轨", "Compact Rail", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

/// How the side glass dock looks while tucked into the screen edge.
public enum TuckedStripStyle: String, Codable, CaseIterable, Equatable, Sendable {
    /// A hairline a little off the edge: the quietest look, and the default.
    case hairline
    /// A slim frosted capsule a little off the edge (like the iPad's Slide Over grabber).
    case glassHandle
    /// One short segment per platform, in the dock's order.
    case segments
    /// No bar: a soft glow coming out of the screen edge.
    case edgeGlow
    /// The original colored bar flush with the edge.
    case classic

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .hairline: return L10n.t("细线", "Hairline", language: language)
        case .glassHandle: return L10n.t("玻璃握把", "Glass Handle", language: language)
        case .segments: return L10n.t("分段用量", "Usage Segments", language: language)
        case .edgeGlow: return L10n.t("边缘光晕", "Edge Glow", language: language)
        case .classic: return L10n.t("经典色条", "Classic Bar", language: language)
        }
    }
}

/// The tucked strip's color while nothing it shows is alerting (see `TuckedStripAlerts`).
public enum TuckedStripColor: String, Codable, CaseIterable, Equatable, Sendable {
    /// Light gray, readable on light and dark backgrounds alike.
    case neutral
    case theme
    case custom

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .neutral: return L10n.t("中性灰", "Neutral", language: language)
        case .theme: return L10n.t("主题色", "Theme Color", language: language)
        case .custom: return L10n.t("自选颜色", "Custom", language: language)
        }
    }
}

/// Whether the tucked strip turns orange / red when a platform's usage alerts.
public enum TuckedStripAlerts: String, Codable, CaseIterable, Equatable, Sendable {
    /// Never: the strip keeps its own color (the default; the dock still shows alerts).
    case off
    /// Only critical alerts (red).
    case criticalOnly
    /// Warnings (orange) and critical alerts (red).
    case all

    /// The level the strip shows for `level` under this choice.
    public func shown(_ level: AlertLevel) -> AlertLevel {
        switch self {
        case .off: return .normal
        case .criticalOnly: return level == .critical ? .critical : .normal
        case .all: return level
        }
    }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .off: return L10n.t("不显示", "Off", language: language)
        case .criticalOnly: return L10n.t("只在快用完时", "Critical Only", language: language)
        case .all: return L10n.t("警告与快用完", "Warnings and Critical", language: language)
        }
    }
}

/// Thickness of the tucked strip.
public enum TuckedStripSize: String, Codable, CaseIterable, Equatable, Sendable {
    case slim, regular, bold

    public var thickness: Double {
        switch self {
        case .slim: return 3
        case .regular: return 4.5
        case .bold: return 6.5
        }
    }

    /// The drawn width for `style`: the hairline is thinner than the bars at every size.
    public func thickness(for style: TuckedStripStyle) -> Double {
        guard style == .hairline else { return thickness }
        switch self {
        case .slim: return 1.5
        case .regular: return 2.25
        case .bold: return 3
        }
    }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .slim: return L10n.t("细", "Slim", language: language)
        case .regular: return L10n.t("标准", "Regular", language: language)
        case .bold: return L10n.t("粗", "Bold", language: language)
        }
    }
}

/// Length of the tucked strip, as a share of the dock's height.
public enum TuckedStripLength: String, Codable, CaseIterable, Equatable, Sendable {
    case short, medium, long

    public var fraction: Double {
        switch self {
        case .short: return 0.35
        case .medium: return 0.6
        case .long: return 0.9
        }
    }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .short: return L10n.t("短", "Short", language: language)
        case .medium: return L10n.t("中", "Medium", language: language)
        case .long: return L10n.t("长", "Long", language: language)
        }
    }
}

/// Which screen edge the docked HUD sits on.
public enum EdgeDockSide: String, Codable, CaseIterable, Equatable, Sendable {
    case left
    case right

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .left: return L10n.t("屏幕左侧", "Left Edge", language: language)
        case .right: return L10n.t("屏幕右侧", "Right Edge", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }

    /// The plain (non-corner) dock edge on this side; the vertical position then follows the
    /// anchor ratio.
    public var dockEdge: DockEdge {
        self == .left ? .left : .right
    }

    /// The side a docked edge is on; nil for a free-floating HUD.
    public init?(dockEdge: DockEdge) {
        guard dockEdge.isDocked else { return nil }
        self = dockEdge.isLeftSide ? .left : .right
    }
}

extension UsageWindow {
    public func displayedPercent(mode: UsageDisplayMode) -> Double {
        mode.displayedPercent(forUsedPercent: usedPercent)
    }

    public func displayedFraction(mode: UsageDisplayMode) -> Double {
        mode.displayedFraction(forUsedPercent: usedPercent)
    }

    public func formattedPercent(mode: UsageDisplayMode, language: ResolvedLanguage, verbose: Bool = false) -> String {
        mode.formattedPercent(forUsedPercent: usedPercent, language: language, verbose: verbose)
    }
}

public enum ProviderConnectionState: Codable, Equatable, Sendable {
    case connected
    /// The user has to connect / sign in; the reason is rendered in the current language.
    case needsAuth(UsageAuthReason)
    /// The last fetch failed in a way a plain retry may fix.
    case error(UsageErrorReason)
    case loading

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// What the button on a platform that is not connected should do.
public enum UsagePlatformAction: Equatable, Sendable {
    /// Fetch again (an error, or already connected).
    case refresh
    /// Open the platform's sign-in flow.
    case connect

    public static func forState(_ state: ProviderConnectionState) -> UsagePlatformAction {
        switch state {
        case .needsAuth: return .connect
        case .connected, .error, .loading: return .refresh
        }
    }
}

public enum AlertLevel: String, Codable, Equatable, Sendable {
    case normal
    case warning
    case critical

    /// Menu bar alert dot only appears when the AI usage module is enabled, using the highest alert
    /// across all connected platforms.
    public static func effectiveMenuBarAlert(showUsageModule: Bool, platformAlerts: [AlertLevel]) -> AlertLevel {
        guard showUsageModule else { return .normal }
        if platformAlerts.contains(.critical) { return .critical }
        if platformAlerts.contains(.warning) { return .warning }
        return .normal
    }

    public static func effectiveMenuBarAlert(showUsageModule: Bool, claudeAlert: AlertLevel) -> AlertLevel {
        effectiveMenuBarAlert(showUsageModule: showUsageModule, platformAlerts: [claudeAlert])
    }
}

public struct AIUsageSnapshot: Codable, Equatable, Sendable {
    public var platform: AIPlatform
    public var primaryWindow: UsageWindow?
    public var secondaryWindow: UsageWindow?
    public var note: UsageNote?
    public var state: ProviderConnectionState
    public var updatedAt: Date
    public var sourceName: String
    /// Set when these are the last good numbers, kept on screen because the latest refresh
    /// failed in a way that should pass (rate limit, offline, a slow page): what went wrong.
    /// `updatedAt` stays the time the numbers were read.
    public var refreshIssue: UsageErrorReason?

    public init(
        platform: AIPlatform,
        primaryWindow: UsageWindow? = nil,
        secondaryWindow: UsageWindow? = nil,
        note: UsageNote? = nil,
        state: ProviderConnectionState,
        updatedAt: Date = Date(),
        sourceName: String = ""
    ) {
        self.platform = platform
        self.primaryWindow = primaryWindow
        self.secondaryWindow = secondaryWindow
        self.note = note
        self.state = state
        self.updatedAt = updatedAt
        self.sourceName = sourceName
    }

    /// Headline percentage shown on the 2x2 card & mini status bar.
    /// If the secondary (7d) window exists and meets the warning threshold, prioritize it so quota guardrails stand out.
    public func headlinePercent(warningThreshold: Double = 75) -> Double {
        if let sec = secondaryWindow, sec.usedPercent >= warningThreshold {
            return sec.usedPercent
        }
        return primaryWindow?.usedPercent ?? secondaryWindow?.usedPercent ?? 0
    }

    public var headlinePercent: Double {
        headlinePercent(warningThreshold: platform.alertThresholds.warning)
    }

    public func alertLevel(using thresholds: UsageAlertThresholds? = nil) -> AlertLevel {
        guard state.isConnected else { return .normal }
        let target = max(primaryWindow?.usedPercent ?? 0, secondaryWindow?.usedPercent ?? 0)
        return platform.alertLevel(forUsedPercent: target, thresholds: thresholds)
    }

    public var alertLevel: AlertLevel {
        alertLevel(using: nil)
    }

    // MARK: Used / remaining display

    /// The headline percentage as shown in `mode`. `warningThreshold` picks the headline window
    /// (see `headlinePercent(warningThreshold:)`); nil uses the platform default.
    public func displayedPercent(mode: UsageDisplayMode, warningThreshold: Double? = nil) -> Double {
        mode.displayedPercent(forUsedPercent: headlineUsedPercent(warningThreshold))
    }

    public func displayedFraction(mode: UsageDisplayMode, warningThreshold: Double? = nil) -> Double {
        mode.displayedFraction(forUsedPercent: headlineUsedPercent(warningThreshold))
    }

    public func formattedPercent(
        mode: UsageDisplayMode,
        language: ResolvedLanguage,
        verbose: Bool = false,
        warningThreshold: Double? = nil
    ) -> String {
        mode.formattedPercent(forUsedPercent: headlineUsedPercent(warningThreshold), language: language, verbose: verbose)
    }

    private func headlineUsedPercent(_ warningThreshold: Double?) -> Double {
        warningThreshold.map { headlinePercent(warningThreshold: $0) } ?? headlinePercent
    }
}

/// The Settings › AI Usage "Refresh Interval" picker.
extension SurfaceSettings {
    /// Intervals offered in the picker, in seconds.
    public static let refreshIntervalChoices = [60, 180, 300, 600]

    /// Picker entries for the saved interval: a value written by an older build stays selectable
    /// (sorted in among the standard choices) instead of showing an empty picker.
    public static func refreshIntervalOptions(including current: Int) -> [Int] {
        refreshIntervalChoices.contains(current)
            ? refreshIntervalChoices
            : (refreshIntervalChoices + [current]).sorted()
    }

    public var refreshIntervalOptions: [Int] {
        Self.refreshIntervalOptions(including: usageRefreshIntervalSeconds)
    }

    /// `3 min` / `3 分钟` for whole minutes, `45 sec` / `45 秒` otherwise.
    public static func refreshIntervalLabel(_ seconds: Int, language: ResolvedLanguage) -> String {
        if seconds % 60 == 0 {
            let minutes = seconds / 60
            return L10n.t("\(minutes) 分钟", "\(minutes) min", language: language)
        }
        return L10n.t("\(seconds) 秒", "\(seconds) sec", language: language)
    }

    public static func refreshIntervalLabel(_ seconds: Int, english: Bool) -> String {
        refreshIntervalLabel(seconds, language: english ? .english : .zhHans)
    }
}

public struct SurfaceSettings: Codable, Equatable, Sendable {
    public var showMenuBar: Bool
    public var showDynamicIsland: Bool
    public var hideIslandWhenIdle: Bool
    public var islandExpandOnHover: Bool
    public var islandExpandDirectlyToFull: Bool = false
    /// Opt-in: scans only MenuBarAgent's top-center alpha strip via ScreenCaptureKit to detect
    /// iPhone Live Activities (calls, deliveries, timers) that publish no audio/camera signals.
    public var enhancedLiveActivityDetection: Bool = false
    /// Full-Screen Focus / Standby Mode style, usage strip visibility, and multi-screen dimming.
    public var standbyStyle: FocusStandbyStyle = .minimalDigits
    public var standbyShowUsage: Bool = true
    public var standbyDimOtherScreens: Bool = false
    public var showFloatingHUD: Bool
    public var floatingHUDInvisibleEdge: Bool
    public var usageRefreshIntervalSeconds: Int
    /// When a Pomodoro phase ends, drop a completion card out of the island instead of a system banner.
    public var expandIslandOnCompletion: Bool
    /// Which halves of the app are in use. At least one is always on (see `normalizedModules`).
    public var showTimerModule: Bool
    public var showUsageModule: Bool
    /// ⌃⌥P start / pause and ⌃⌥L open / close, from any app.
    public var enableGlobalHotkeys: Bool
    /// Ask GitHub for a newer release at launch and then at most once a day (Settings › General).
    public var autoCheckForUpdates: Bool = true
    public var hotkeyToggleTimer: HotkeyBinding = .defaultToggleTimer
    public var hotkeyToggleIsland: HotkeyBinding = .defaultToggleIsland
    public var hotkeyToggleStandby: HotkeyBinding = .defaultToggleStandby
    /// The order the user dragged the platforms into; empty or incomplete means the default.
    public var platformOrder: [AIPlatform] = []

    public var orderedPlatforms: [AIPlatform] {
        var seen = Set<AIPlatform>()
        var order = platformOrder.filter { seen.insert($0).inserted }
        order.append(contentsOf: AIPlatform.allCases.filter { !seen.contains($0) })
        return order
    }

    /// Default disabled set for fresh installs: Grok Bot is built in, opt-in via Settings › AI Usage.
    public static let defaultDisabledPlatforms: Set<String> = [AIPlatform.grokBot.rawValue]

    /// Platforms the user switched off, keyed by `AIPlatform.rawValue`.
    /// A disabled platform is hidden from every surface and is not polled.
    public var disabledPlatforms: Set<String> = SurfaceSettings.defaultDisabledPlatforms

    public func isPlatformEnabled(_ platform: AIPlatform) -> Bool {
        !disabledPlatforms.contains(platform.rawValue)
    }

    /// `orderedPlatforms` without the ones switched off.
    public var enabledOrderedPlatforms: [AIPlatform] {
        orderedPlatforms.filter { isPlatformEnabled($0) }
    }

    /// The last enabled platform cannot be switched off.
    public func canDisablePlatform(_ platform: AIPlatform) -> Bool {
        isPlatformEnabled(platform) && enabledOrderedPlatforms.count > 1
    }

    /// Turning a platform off is ignored when it is the last one still enabled.
    public mutating func setPlatformEnabled(_ enabled: Bool, for platform: AIPlatform) {
        if enabled {
            disabledPlatforms.remove(platform.rawValue)
        } else if canDisablePlatform(platform) {
            disabledPlatforms.insert(platform.rawValue)
        }
    }

    /// Platforms the user disconnected by hand in Settings › AI Usage, keyed by `AIPlatform.rawValue`
    /// (same reason as `disabledPlatforms`). A disconnected platform stays visible but its local
    /// credentials (Keychain, CLI, `~/.codex/auth.json`) are not read until the user reconnects.
    public var disconnectedPlatforms: Set<String> = []

    public func isPlatformDisconnected(_ platform: AIPlatform) -> Bool {
        disconnectedPlatforms.contains(platform.rawValue)
    }

    public mutating func setPlatformDisconnected(_ disconnected: Bool, for platform: AIPlatform) {
        if disconnected {
            disconnectedPlatforms.insert(platform.rawValue)
        } else {
            disconnectedPlatforms.remove(platform.rawValue)
        }
    }

    /// False until the first-run guide has been finished once.
    public var hasCompletedOnboarding: Bool
    public var hardwareStyleOverride: HardwareStyleOverride = .automatic
    public var islandSlotOverride: IslandSlotOverride = .automatic
    /// In-app language; switching it re-renders every surface without a restart.
    public var language: AppLanguage = .system
    /// Power & Eco mode preference (AC / battery / low-power aware).
    public var powerMode: PowerModePreference = .automatic
    /// Optional per-platform warning/critical threshold overrides keyed by `AIPlatform.rawValue`.
    public var customAlertThresholds: [String: UsageAlertThresholds] = [:]
    /// Show AI usage as used % (default) or remaining %, on every surface.
    public var usageDisplayMode: UsageDisplayMode = .used

    // MARK: Edge HUD customization

    /// Look of the docked edge HUD: thin strip (default) or side glass dock.
    public var floatingHUDStyle: EdgeHUDStyle = .minimalStrip
    /// Strip width in points, `2...10` (see `effectiveFloatingHUDStripWidth`).
    public var floatingHUDStripWidth: Double = 3.0
    /// Screen edge the docked HUD sits on; kept in sync with where the HUD was dragged to.
    public var floatingHUDEdgeSide: EdgeDockSide = .left
    /// Where along the edge the docked HUD sits: `0` = bottom, `1` = top.
    public var floatingHUDVerticalPosition: Double = 0.0
    /// Side glass dock: slide into the screen edge once the pointer leaves it, leaving a thin
    /// strip colored by the worst usage alert; touching the strip slides it back out.
    public var sideDockAutoHide: Bool = true
    /// Look of the tucked dock's strip (see `TuckedStripStyle` and friends).
    public var tuckedStripStyle: TuckedStripStyle = .hairline
    public var tuckedStripColor: TuckedStripColor = .neutral
    /// Off by default: an always-orange strip got tiring, and the dock itself still shows alerts.
    public var tuckedStripAlerts: TuckedStripAlerts = .off
    public var tuckedStripCustomColor: RGBAColor = SurfaceSettings.defaultTuckedStripCustomColor
    public var tuckedStripSize: TuckedStripSize = .regular
    public var tuckedStripLength: TuckedStripLength = .medium
    /// `0.3...1`; see `effectiveTuckedStripOpacity`.
    public var tuckedStripOpacity: Double = 0.9

    public static let defaultTuckedStripCustomColor = RGBAColor(r: 0.56, g: 0.56, b: 0.58)
    public static let tuckedStripOpacityRange: ClosedRange<Double> = 0.3...1.0

    /// The strip's opacity inside `0.3...1` (never NaN).
    public var effectiveTuckedStripOpacity: Double {
        guard tuckedStripOpacity.isFinite else { return 0.9 }
        return min(max(tuckedStripOpacity, Self.tuckedStripOpacityRange.lowerBound), Self.tuckedStripOpacityRange.upperBound)
    }

    public static let floatingHUDStripWidthRange: ClosedRange<Double> = 2.0...10.0
    public static let defaultFloatingHUDStripWidth: Double = 3.0

    /// A width inside `2...10`; anything not finite becomes the 3pt default.
    public static func clampedFloatingHUDStripWidth(_ width: Double) -> Double {
        guard width.isFinite else { return defaultFloatingHUDStripWidth }
        return min(max(width, floatingHUDStripWidthRange.lowerBound), floatingHUDStripWidthRange.upperBound)
    }

    /// A position inside `0...1`; anything not finite becomes `0` (bottom).
    public static func clampedFloatingHUDVerticalPosition(_ position: Double) -> Double {
        guard position.isFinite else { return 0 }
        return min(max(position, 0), 1)
    }

    public var effectiveFloatingHUDStripWidth: Double {
        Self.clampedFloatingHUDStripWidth(floatingHUDStripWidth)
    }

    public var effectiveFloatingHUDVerticalPosition: Double {
        Self.clampedFloatingHUDVerticalPosition(floatingHUDVerticalPosition)
    }

    /// The platforms the side glass dock shows a ring for, in the user's order: none while the
    /// usage module is off, at most `EdgeSnapGeometry.sideDockMaxPlatforms`.
    public var sideDockPlatforms: [AIPlatform] {
        guard showUsageModule else { return [] }
        return Array(enabledOrderedPlatforms.prefix(EdgeSnapGeometry.sideDockMaxPlatforms))
    }

    public func thresholds(for platform: AIPlatform) -> UsageAlertThresholds {
        customAlertThresholds[platform.rawValue] ?? .default
    }

    public mutating func setThresholds(_ thresholds: UsageAlertThresholds, for platform: AIPlatform) {
        if thresholds == .default {
            customAlertThresholds.removeValue(forKey: platform.rawValue)
        } else {
            customAlertThresholds[platform.rawValue] = thresholds
        }
    }

    public var isUsageOnly: Bool { !showTimerModule }

    /// Both off would leave an empty app; the timer comes back in that case.
    public var normalizedModules: SurfaceSettings {
        var copy = self
        if !copy.showTimerModule && !copy.showUsageModule {
            copy.showTimerModule = true
        }
        // With every entry point off there would be no way back into the app.
        if !copy.showMenuBar && !copy.showDynamicIsland && !copy.showFloatingHUD {
            copy.showMenuBar = true
        }
        // Every platform switched off would leave the usage surfaces empty.
        if copy.enabledOrderedPlatforms.isEmpty {
            copy.disabledPlatforms = Self.defaultDisabledPlatforms
        }
        // Edge HUD numbers stay inside their ranges whatever wrote them.
        copy.floatingHUDStripWidth = copy.effectiveFloatingHUDStripWidth
        copy.floatingHUDVerticalPosition = copy.effectiveFloatingHUDVerticalPosition
        return copy
    }

    /// Both module switches changed in one value. Assigning them one by one through
    /// `ThemeManager.surfaces` would pass through "both off", which `normalizedModules` repairs by
    /// turning the timer back on — so "timer only → usage only" ended with both modules on.
    public func withModules(timer: Bool, usage: Bool) -> SurfaceSettings {
        var copy = self
        copy.showTimerModule = timer
        copy.showUsageModule = usage
        return copy
    }

    /// The Settings "Study Timer" switch: turning it off keeps the usage module on.
    public func settingTimerModule(_ on: Bool) -> SurfaceSettings {
        withModules(timer: on, usage: on ? showUsageModule : true)
    }

    /// The Settings "AI Usage Monitor" switch: turning it off keeps the timer on.
    public func settingUsageModule(_ on: Bool) -> SurfaceSettings {
        withModules(timer: on ? showTimerModule : true, usage: on)
    }

    public var preferredIslandOpenState: IslandVisualState {
        islandExpandDirectlyToFull ? .expanded : .compact
    }

    public init(
        showMenuBar: Bool = true,
        showDynamicIsland: Bool = true,
        hideIslandWhenIdle: Bool = false,
        islandExpandOnHover: Bool = false,
        islandExpandDirectlyToFull: Bool = false,
        showFloatingHUD: Bool = true,
        floatingHUDInvisibleEdge: Bool = false,
        usageRefreshIntervalSeconds: Int = 180,
        expandIslandOnCompletion: Bool = true,
        showTimerModule: Bool = true,
        showUsageModule: Bool = false,
        hasCompletedOnboarding: Bool = false,
        enableGlobalHotkeys: Bool = true,
        hardwareStyleOverride: HardwareStyleOverride = .automatic,
        islandSlotOverride: IslandSlotOverride = .automatic,
        language: AppLanguage = .system,
        powerMode: PowerModePreference = .automatic,
        customAlertThresholds: [String: UsageAlertThresholds] = [:],
        usageDisplayMode: UsageDisplayMode = .used
    ) {
        self.showMenuBar = showMenuBar
        self.showDynamicIsland = showDynamicIsland
        self.hideIslandWhenIdle = hideIslandWhenIdle
        self.islandExpandOnHover = islandExpandOnHover
        self.islandExpandDirectlyToFull = islandExpandDirectlyToFull
        self.showFloatingHUD = showFloatingHUD
        self.floatingHUDInvisibleEdge = floatingHUDInvisibleEdge
        self.usageRefreshIntervalSeconds = usageRefreshIntervalSeconds
        self.expandIslandOnCompletion = expandIslandOnCompletion
        self.showTimerModule = showTimerModule
        self.showUsageModule = showUsageModule || !showTimerModule
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.enableGlobalHotkeys = enableGlobalHotkeys
        self.hardwareStyleOverride = hardwareStyleOverride
        self.islandSlotOverride = islandSlotOverride
        self.language = language
        self.powerMode = powerMode
        self.customAlertThresholds = customAlertThresholds
        self.usageDisplayMode = usageDisplayMode
    }

    public init(from decoder: Decoder) throws {
        // Each field on its own: a missing field, a wrong type or an enum case from a newer build
        // falls back to that field's default instead of resetting every setting (and re-showing
        // the first-run guide).
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showMenuBar = c.lenient(Bool.self, forKey: .showMenuBar) ?? true
        showDynamicIsland = c.lenient(Bool.self, forKey: .showDynamicIsland) ?? true
        hideIslandWhenIdle = c.lenient(Bool.self, forKey: .hideIslandWhenIdle) ?? false
        islandExpandOnHover = c.lenient(Bool.self, forKey: .islandExpandOnHover) ?? false
        islandExpandDirectlyToFull = c.lenient(Bool.self, forKey: .islandExpandDirectlyToFull) ?? false
        enhancedLiveActivityDetection = c.lenient(Bool.self, forKey: .enhancedLiveActivityDetection) ?? false
        standbyStyle = c.lenient(FocusStandbyStyle.self, forKey: .standbyStyle) ?? .minimalDigits
        standbyShowUsage = c.lenient(Bool.self, forKey: .standbyShowUsage) ?? true
        standbyDimOtherScreens = c.lenient(Bool.self, forKey: .standbyDimOtherScreens) ?? false
        showFloatingHUD = c.lenient(Bool.self, forKey: .showFloatingHUD) ?? true
        floatingHUDInvisibleEdge = c.lenient(Bool.self, forKey: .floatingHUDInvisibleEdge) ?? false
        usageRefreshIntervalSeconds = c.lenient(Int.self, forKey: .usageRefreshIntervalSeconds) ?? 180
        expandIslandOnCompletion = c.lenient(Bool.self, forKey: .expandIslandOnCompletion) ?? true
        let timer = c.lenient(Bool.self, forKey: .showTimerModule) ?? true
        let usage = c.lenient(Bool.self, forKey: .showUsageModule) ?? false
        showTimerModule = timer || !usage
        showUsageModule = usage
        hasCompletedOnboarding = c.lenient(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        enableGlobalHotkeys = c.lenient(Bool.self, forKey: .enableGlobalHotkeys) ?? true
        autoCheckForUpdates = c.lenient(Bool.self, forKey: .autoCheckForUpdates) ?? true
        hotkeyToggleTimer = c.lenient(HotkeyBinding.self, forKey: .hotkeyToggleTimer) ?? .defaultToggleTimer
        hotkeyToggleIsland = c.lenient(HotkeyBinding.self, forKey: .hotkeyToggleIsland) ?? .defaultToggleIsland
        hotkeyToggleStandby = c.lenient(HotkeyBinding.self, forKey: .hotkeyToggleStandby) ?? .defaultToggleStandby
        platformOrder = c.lenient(LossyArray<AIPlatform>.self, forKey: .platformOrder)?.elements ?? []
        hardwareStyleOverride = c.lenient(HardwareStyleOverride.self, forKey: .hardwareStyleOverride) ?? .automatic
        islandSlotOverride = c.lenient(IslandSlotOverride.self, forKey: .islandSlotOverride) ?? .automatic
        language = c.lenient(AppLanguage.self, forKey: .language) ?? .system
        powerMode = c.lenient(PowerModePreference.self, forKey: .powerMode) ?? .automatic
        customAlertThresholds = c.lenient([String: UsageAlertThresholds].self, forKey: .customAlertThresholds) ?? [:]
        usageDisplayMode = c.lenient(UsageDisplayMode.self, forKey: .usageDisplayMode) ?? .used
        floatingHUDStyle = c.lenient(EdgeHUDStyle.self, forKey: .floatingHUDStyle) ?? .minimalStrip
        floatingHUDStripWidth = Self.clampedFloatingHUDStripWidth(
            c.lenient(Double.self, forKey: .floatingHUDStripWidth) ?? Self.defaultFloatingHUDStripWidth
        )
        floatingHUDEdgeSide = c.lenient(EdgeDockSide.self, forKey: .floatingHUDEdgeSide) ?? .left
        sideDockAutoHide = c.lenient(Bool.self, forKey: .sideDockAutoHide) ?? true
        let decodedAlerts = c.lenient(TuckedStripAlerts.self, forKey: .tuckedStripAlerts)
        let decodedStyle = c.lenient(TuckedStripStyle.self, forKey: .tuckedStripStyle) ?? .hairline
        // Settings saved before the alert choice existed still carry the old default look, the
        // glass handle: move them to the new default (a glass handle chosen later is kept).
        tuckedStripStyle = (decodedAlerts == nil && decodedStyle == .glassHandle) ? .hairline : decodedStyle
        tuckedStripAlerts = decodedAlerts ?? .off
        // The old "alerts" color decodes as nil and becomes the neutral strip.
        tuckedStripColor = c.lenient(TuckedStripColor.self, forKey: .tuckedStripColor) ?? .neutral
        tuckedStripCustomColor = c.lenient(RGBAColor.self, forKey: .tuckedStripCustomColor) ?? Self.defaultTuckedStripCustomColor
        tuckedStripSize = c.lenient(TuckedStripSize.self, forKey: .tuckedStripSize) ?? .regular
        tuckedStripLength = c.lenient(TuckedStripLength.self, forKey: .tuckedStripLength) ?? .medium
        tuckedStripOpacity = c.lenient(Double.self, forKey: .tuckedStripOpacity) ?? 0.9
        floatingHUDVerticalPosition = Self.clampedFloatingHUDVerticalPosition(
            c.lenient(Double.self, forKey: .floatingHUDVerticalPosition) ?? 0
        )
        // Same guarantee as `normalizedModules`, here too so no decoded value can leave the app
        // without any way in.
        if !showMenuBar && !showDynamicIsland && !showFloatingHUD {
            showMenuBar = true
        }
        disconnectedPlatforms = c.lenient(Set<String>.self, forKey: .disconnectedPlatforms) ?? []
        disabledPlatforms = c.lenient(Set<String>.self, forKey: .disabledPlatforms) ?? Self.defaultDisabledPlatforms
        // A file with every platform of this build switched off: at least one must stay active.
        if enabledOrderedPlatforms.isEmpty {
            disabledPlatforms = Self.defaultDisabledPlatforms
        }
    }

    // MARK: - Settings & Menu Linkage

    /// Whether the Dynamic Island position / co-existence picker applies to the current setup.
    /// The classic notch style always sits centred, so the picker does nothing there — whether
    /// that style was chosen by hand or picked by "Detect display hardware" on a notched MacBook.
    /// - Parameter detectedStyle: what the display reports
    ///   (`DynamicIslandGeometry.detectedPresentationStyle()`).
    public func islandSlotControlEnabled(detectedStyle: IslandPresentationStyle) -> Bool {
        showDynamicIsland && hardwareStyleOverride.resolved(detected: detectedStyle) != .legacyNotch
    }

    /// The island style in effect: the manual choice, or what the display reports.
    public func effectivePresentationStyle(detectedStyle: IslandPresentationStyle) -> IslandPresentationStyle {
        hardwareStyleOverride.resolved(detected: detectedStyle)
    }

    public var enabledEntryCount: Int {
        [showMenuBar, showDynamicIsland, showFloatingHUD].filter { $0 }.count
    }

    /// "Hide When Idle" only applies when the island and study timer are on, and another visible entry remains.
    public var hideIslandWhenIdleControlEnabled: Bool {
        showDynamicIsland && showTimerModule && enabledEntryCount > 1
    }

    public var effectiveHideIslandWhenIdle: Bool {
        hideIslandWhenIdle && hideIslandWhenIdleControlEnabled
    }

    /// Hover-to-expand is mutually exclusive with "Hide When Idle".
    public var hoverToExpandControlEnabled: Bool {
        showDynamicIsland && !effectiveHideIslandWhenIdle
    }

    public var effectiveIslandExpandOnHover: Bool {
        islandExpandOnHover && hoverToExpandControlEnabled
    }

    public var enhancedLiveActivityControlEnabled: Bool {
        showDynamicIsland
    }

    public var effectiveEnhancedLiveActivityDetection: Bool {
        enhancedLiveActivityDetection && showDynamicIsland
    }

    /// Edge-strip "Hide When Idle" only applies to the minimal strip, when the timer is on and
    /// another visible entry remains. The side glass dock always stays visible.
    public var floatingHUDInvisibleEdgeControlEnabled: Bool {
        showFloatingHUD && showTimerModule && enabledEntryCount > 1 && floatingHUDStyle == .minimalStrip
    }

    public var effectiveFloatingHUDInvisibleEdge: Bool {
        floatingHUDInvisibleEdge && floatingHUDInvisibleEdgeControlEnabled
    }

    /// Auto-hide only applies to the side docks. Their tucked strip stays visible, so it is safe
    /// even when the edge panel is the only entry point.
    public var sideDockAutoHideControlEnabled: Bool {
        showFloatingHUD && floatingHUDStyle.isSideDock
    }

    public var effectiveSideDockAutoHide: Bool {
        sideDockAutoHide && sideDockAutoHideControlEnabled
    }

    /// The phase-completion card only applies when both the island and the study timer are on.
    public var completionCardControlEnabled: Bool {
        showDynamicIsland && showTimerModule
    }

    /// Live preview requires the island, study timer, and completion card all to be enabled.
    public var completionPreviewEnabled: Bool {
        completionCardControlEnabled && expandIslandOnCompletion
    }

    /// Whether a completion card already on screen may stay. Turning off the island, the study
    /// timer, or the completion card itself while one is up puts it away; otherwise it lingers
    /// (up to 20s) or stays pending in `TimerStore.activeCompletionInfo` with nothing showing it.
    public var keepsCompletionCard: Bool {
        showDynamicIsland && showTimerModule && expandIslandOnCompletion
    }

    /// Menu bar context menu shows "Refresh All AI Usage" only when AI usage is enabled.
    public var menuBarShowsUsageRefresh: Bool {
        showUsageModule
    }

    /// Menu bar context menu shows "Dynamic Island Position" only when the island can shift slots.
    /// Same rule as `islandSlotControlEnabled(detectedStyle:)`.
    public func menuBarShowsIslandPosition(detectedStyle: IslandPresentationStyle) -> Bool {
        islandSlotControlEnabled(detectedStyle: detectedStyle)
    }
}

/// The one platform worth showing on the collapsed island when the timer is off:
/// the connected platform closest to running out.
public struct UsageHeadline: Equatable, Sendable {
    public let platform: AIPlatform
    public let percent: Double
    public let alertLevel: AlertLevel

    public var fraction: Double { min(max(percent / 100, 0), 1) }
    public var percentText: String { "\(Int(percent.rounded()))%" }

    // Used / remaining display. `percent` and `alertLevel` stay the used percentage and the
    // level worked out from it, whatever the mode.

    public func displayedPercent(mode: UsageDisplayMode) -> Double {
        mode.displayedPercent(forUsedPercent: percent)
    }

    public func displayedFraction(mode: UsageDisplayMode) -> Double {
        mode.displayedFraction(forUsedPercent: percent)
    }

    public func displayedWholePercent(mode: UsageDisplayMode) -> Int {
        mode.displayedWholePercent(forUsedPercent: percent)
    }

    public func formattedPercent(mode: UsageDisplayMode, language: ResolvedLanguage, verbose: Bool = false) -> String {
        mode.formattedPercent(forUsedPercent: percent, language: language, verbose: verbose)
    }

    /// - Parameter order: the user's platform order (`SurfaceSettings.orderedPlatforms`); ties go to
    ///   whichever comes first in it.
    public static func top(from snapshots: [AIUsageSnapshot], order: [AIPlatform] = AIPlatform.allCases) -> UsageHeadline? {
        func rank(_ p: AIPlatform) -> Int { order.firstIndex(of: p) ?? (order.count + (AIPlatform.allCases.firstIndex(of: p) ?? 0)) }
        return snapshots
            .filter { $0.state.isConnected }
            .map { UsageHeadline(platform: $0.platform, percent: $0.headlinePercent, alertLevel: $0.alertLevel) }
            .max { lhs, rhs in
                // Highest usage wins; ties resolve to the earlier platform so the island does not flicker.
                if lhs.percent != rhs.percent { return lhs.percent < rhs.percent }
                return rank(lhs.platform) > rank(rhs.platform)
            }
    }
}
