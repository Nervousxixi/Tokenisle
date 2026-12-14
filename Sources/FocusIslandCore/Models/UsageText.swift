import Foundation

// Usage states carry what happened, not a sentence. The views turn them into text in the
// current in-app language, so switching language re-renders at once without a new fetch.

/// Why a platform cannot show usage until the user does something.
public enum UsageAuthReason: Codable, Equatable, Sendable {
    /// No Claude Code credentials in the keychain.
    case claudeNotSignedIn
    /// The Claude credentials were rejected (401 / 403).
    case claudeExpired
    /// The claude.ai backup (`ClaudeWebUsageProvider`) is on but Tokenisle is not signed in to claude.ai.
    case claudeWebSignIn
    /// `agy` is not on this Mac and no running Antigravity could be found.
    case agyNotInstalled
    /// `agy` is installed and asks for a sign-in (a timeout or network failure is an error instead).
    case agyNotSignedIn
    case geminiSignIn
    case geminiConnect
    /// No usable Codex / ChatGPT credentials in `~/.codex/auth.json`.
    case chatgptNotSignedIn
    /// The ChatGPT access token was rejected (401 / 403).
    case chatgptExpired
    case museSignIn
    case museConnect
    case grokSignIn
    case grokExpired
    /// The user pressed Disconnect in Settings; nothing is read until they connect again.
    case manuallyDisconnected

    public func text(language: ResolvedLanguage) -> String {
        switch self {
        case .manuallyDisconnected:
            return L10n.t("已断开，点此重新连接", "Disconnected — connect", language: language)
        case .claudeNotSignedIn:
            return L10n.t("请先运行 claude 登录", "Run claude to sign in", language: language)
        case .claudeExpired:
            return L10n.t("Claude 凭据已过期", "Credentials expired", language: language)
        case .claudeWebSignIn:
            return L10n.t("请重新登录 claude.ai", "Sign in to claude.ai again", language: language)
        case .agyNotInstalled:
            return L10n.t("未找到 agy，请先安装 Antigravity", "Install Antigravity (agy)", language: language)
        case .agyNotSignedIn:
            return L10n.t("点此运行 agy 登录", "Sign in with agy", language: language)
        case .geminiSignIn:
            return L10n.t("点此登录 Gemini", "Sign in to Gemini", language: language)
        case .geminiConnect:
            return L10n.t("点此连接 Gemini", "Connect Gemini", language: language)
        case .chatgptNotSignedIn:
            return L10n.t("请先在 ChatGPT 应用登录", "Sign in to ChatGPT app", language: language)
        case .chatgptExpired:
            return L10n.t("ChatGPT 登录已过期，请打开应用刷新", "ChatGPT sign-in expired", language: language)
        case .museSignIn:
            return L10n.t("点此登录 Muse", "Sign in to Muse", language: language)
        case .museConnect:
            return L10n.t("点此连接 Muse", "Connect Muse", language: language)
        case .grokSignIn:
            return L10n.t("点此授权 Grok Bot", "Authorize Grok Bot", language: language)
        case .grokExpired:
            return L10n.t("Grok Bot 登录已过期，请重连", "Sign-in expired", language: language)
        }
    }

    public func text(english: Bool) -> String {
        text(language: english ? .english : .zhHans)
    }
}

/// A fetch that failed for a reason a retry may fix.
public enum UsageErrorReason: Codable, Equatable, Sendable {
    case invalidResponse
    case http(status: Int)
    case offline
    case timedOut
    /// Any other transport error; the system's own description is not used because it follows
    /// the macOS language rather than the in-app one.
    case requestFailed
    /// HTTP 429: the service wants fewer requests. `retryAfterSeconds` is its `Retry-After`, if any.
    case rateLimited(retryAfterSeconds: Int?)
    /// A web page loaded but its usage block could not be read in time (signed in as far as can
    /// be told; a slow page or a layout change).
    case usageUnreadable

    public static func from(_ error: Error) -> UsageErrorReason {
        guard let urlError = error as? URLError else { return .requestFailed }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .timedOut:
            return .timedOut
        default:
            return .requestFailed
        }
    }

    public func text(language: ResolvedLanguage) -> String {
        switch self {
        case .invalidResponse: return L10n.t("无效响应", "Invalid response", language: language)
        case .http(let status): return "HTTP \(status)"
        case .offline: return L10n.t("网络未连接", "Offline", language: language)
        case .timedOut: return L10n.t("请求超时", "Request timed out", language: language)
        case .requestFailed: return L10n.t("请求失败", "Request failed", language: language)
        case .rateLimited: return L10n.t("请求太频繁，稍后自动重试", "Rate limited, retrying later", language: language)
        case .usageUnreadable: return L10n.t("暂时读不到用量", "Couldn't read usage", language: language)
        }
    }

    public func text(english: Bool) -> String {
        text(language: english ? .english : .zhHans)
    }
}

/// Extra information shown next to a platform's quota bars.
public enum UsageNote: Codable, Equatable, Sendable {
    /// Antigravity: the weekly quota of the Claude / GPT models, in percent used.
    case claudeGPTWeekly(percent: Int)
    /// Resets the user has banked and can spend (reported by the optional Grok Bot platform).
    case bankedResets(count: Int)

    /// Small tag on the card: a dim label and a bright value.
    public func tag(language: ResolvedLanguage) -> (label: String, value: String) {
        switch self {
        case .claudeGPTWeekly(let percent): return ("C/G", "\(percent)%")
        case .bankedResets(let count): return (L10n.t("备用重置", "Bank", language: language), "×\(count)")
        }
    }

    public func tag(english: Bool) -> (label: String, value: String) {
        tag(language: english ? .english : .zhHans)
    }

    /// Hover help for the card tag, whose label is cut down to fit (`C/G`, `Bank`).
    public func helpText(language: ResolvedLanguage) -> String {
        switch self {
        case .claudeGPTWeekly:
            return L10n.t(
                "Antigravity 里 Claude / GPT 模型的每周额度（7d）",
                "Weekly (7d) usage for Claude/GPT models in Antigravity",
                language: language
            )
        case .bankedResets:
            return L10n.t("可用的备用重置次数", "Banked resets available", language: language)
        }
    }

    public func helpText(english: Bool) -> String {
        helpText(language: english ? .english : .zhHans)
    }

    /// One-line form for subtitles.
    public func shortText(language: ResolvedLanguage) -> String {
        let t = tag(language: language)
        return "\(t.label) \(t.value)"
    }

    public func shortText(english: Bool) -> String {
        shortText(language: english ? .english : .zhHans)
    }

    /// Longer form where there is room to say what it is.
    public func longText(language: ResolvedLanguage) -> String {
        switch self {
        case .claudeGPTWeekly(let percent): return "Claude/GPT 7d \(percent)%"
        case .bankedResets(let count): return L10n.t("备用重置 ×\(count)", "Banked resets ×\(count)", language: language)
        }
    }

    public func longText(english: Bool) -> String {
        longText(language: english ? .english : .zhHans)
    }
}

/// Time left until a quota window resets.
public enum ResetCountdown: Equatable, Sendable {
    /// Due now (or already past and not refreshed yet).
    case soon
    /// Compact duration such as `2d3h`, `4h12m` or `9m`; the same in both languages.
    case remaining(String)

    /// Dim label of the reset tag on the 2×2 card: 重置 / `↻`.
    public static func tagLabel(language: ResolvedLanguage) -> String {
        L10n.t("重置", "↻", language: language)
    }

    public static func tagLabel(english: Bool) -> String {
        tagLabel(language: english ? .english : .zhHans)
    }

    /// Hover help for that tag, since `↻` alone does not say what the time means.
    public static func tagHelpText(language: ResolvedLanguage) -> String {
        L10n.t("距离额度重置的剩余时间", "Time until quota resets", language: language)
    }

    public static func tagHelpText(english: Bool) -> String {
        tagHelpText(language: english ? .english : .zhHans)
    }

    /// Value only: `4h12m`, or 即将 / soon.
    public func compactText(language: ResolvedLanguage) -> String {
        switch self {
        case .soon: return L10n.t("即将", "soon", language: language)
        case .remaining(let d): return d
        }
    }

    public func compactText(english: Bool) -> String {
        compactText(language: english ? .english : .zhHans)
    }

    /// `4h12m 后重置` / `resets in 4h12m`; 即将重置 / `resets soon`.
    public func resetsInText(language: ResolvedLanguage) -> String {
        switch self {
        case .soon: return L10n.t("即将重置", "resets soon", language: language)
        case .remaining(let d): return L10n.t("\(d) 后重置", "resets in \(d)", language: language)
        }
    }

    public func resetsInText(english: Bool) -> String {
        resetsInText(language: english ? .english : .zhHans)
    }

    /// `重置 4h12m` / `Resets in 4h12m`; 即将重置 / `Resets soon`.
    public func resetLabelText(language: ResolvedLanguage) -> String {
        switch self {
        case .soon: return L10n.t("即将重置", "Resets soon", language: language)
        case .remaining(let d): return L10n.t("重置 \(d)", "Resets in \(d)", language: language)
        }
    }

    public func resetLabelText(english: Bool) -> String {
        resetLabelText(language: english ? .english : .zhHans)
    }
}

extension UsageWindow {
    /// Language-neutral keys stored in `label` for windows that are not `5h` / `7d`.
    public static let cycleLabel = "cycle"
    public static let quotaLabel = "quota"
    public static let averageLabel = "avg"

    /// The label as shown: `5h` / `7d` stay as they are, the keys above are translated.
    public func displayLabel(language: ResolvedLanguage) -> String {
        switch label {
        case Self.cycleLabel: return L10n.t("周期", "Cycle", language: language)
        case Self.quotaLabel: return L10n.t("配额", "Quota", language: language)
        case Self.averageLabel: return L10n.t("均值", "Avg", language: language)
        default: return label
        }
    }

    public func displayLabel(english: Bool) -> String {
        displayLabel(language: english ? .english : .zhHans)
    }
}

extension ProviderConnectionState {
    /// Primary action button title in Settings › AI Usage. While `.loading`, shows Refresh (disabled)
    /// instead of a misleading Connect button.
    public func settingsButtonTitle(language: ResolvedLanguage) -> String {
        switch self {
        case .connected, .loading:
            return L10n.t("刷新", "Refresh", language: language)
        case .error:
            return L10n.t("重试", "Retry", language: language)
        case .needsAuth:
            return L10n.t("连接", "Connect", language: language)
        }
    }

    public func settingsButtonTitle(english: Bool) -> String {
        settingsButtonTitle(language: english ? .english : .zhHans)
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

extension AIUsageSnapshot {
    /// Subtitle under each platform in Settings › AI Usage. With the module off nothing is being
    /// checked (stopping it resets every snapshot to `.loading`), so it says the module is off
    /// instead of "Checking…".
    public func settingsStatusText(moduleEnabled: Bool, language: ResolvedLanguage) -> String {
        guard moduleEnabled else {
            return L10n.t("AI 用量监控已关闭", "AI Usage Monitor is off", language: language)
        }
        switch state {
        case .connected:
            let percent = Int(round(headlinePercent))
            return L10n.t(
                "已连接 (\(sourceName)) · 当前 \(percent)%",
                "Connected (\(sourceName)) · \(percent)% used",
                language: language
            )
        case .needsAuth(let reason):
            return reason.text(language: language)
        case .error(let reason):
            return L10n.t("异常：\(reason.text(language: language))", "Error: \(reason.text(language: language))", language: language)
        case .loading:
            return L10n.t("正在探测...", "Checking…", language: language)
        }
    }

    public func settingsStatusText(moduleEnabled: Bool, english: Bool) -> String {
        settingsStatusText(moduleEnabled: moduleEnabled, language: english ? .english : .zhHans)
    }
}
