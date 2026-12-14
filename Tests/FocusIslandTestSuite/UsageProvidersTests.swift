import Foundation
import TokenisleCore

/// Keychain round trip, the four platform parsers, `ProcessRunner` (no pipe deadlock, timeouts),
/// agy detection, bilingual usage / error text, and `UsageCoordinator` (module switch, retry,
/// cancel).
extension TokenisleTestRunner {
    static func runUsageProvidersTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 2c. Keychain round trip through /usr/bin/security (no per-build password prompt)
        do {
            let service = "io.github.nervousxixi.Tokenisle.selftest"
            let account = "roundtrip-\(UUID().uuidString)"
            let secret = Data(#"{"access_token":"a\"b c","n":1}"#.utf8)
            check(KeychainHelper.save(service: service, account: account, data: secret), "keychain save")
            check(KeychainHelper.load(service: service, account: account) == secret, "keychain load returns identical bytes")
            let updated = Data("second".utf8)
            check(KeychainHelper.save(service: service, account: account, data: updated)
                  && KeychainHelper.load(service: service, account: account) == updated, "keychain save overwrites")
            KeychainHelper.delete(service: service, account: account)
            check(KeychainHelper.load(service: service, account: account) == nil, "keychain delete")
        }

        // 3. Usage Parser tests (Claude, AGY, Gemini, GrokBot)
        do {
            let claudeWarn = #"{"five_hour":{"utilization":42.5,"resets_at":"2026-12-08T18:00:00Z"},"seven_day":{"utilization":78.0,"resets_at":"2026-12-12T00:00:00Z"}}"#.data(using: .utf8)!
            let c1 = try? ClaudeUsageProvider.parseUsageResponse(claudeWarn)
            check(c1?.state.isConnected == true && c1?.alertLevel == .warning && abs((c1?.headlinePercent ?? 0) - 78.0) < 0.01, "Claude 75% warning")

            let claudeCrit = #"{"five_hour":{"utilization":20},"seven_day":{"utilization":92}}"#.data(using: .utf8)!
            let c2 = try? ClaudeUsageProvider.parseUsageResponse(claudeCrit)
            check(c2?.alertLevel == .critical, "Claude 90% critical")

            let agyJson = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"quotaInfo":{"remainingFraction":0.72,"resetTime":"2026-12-08T22:00:00Z"}}]}}}"#.data(using: .utf8)!
            let a1 = try? AntigravityUsageProvider.parseGetUserStatusJSON(agyJson)
            check(a1?.state.isConnected == true && abs((a1?.primaryWindow?.usedPercent ?? 0) - 28.0) < 0.01, "Antigravity GetUserStatus")

            let agyCLIJson = #"{"quota_summary":{"buckets":[{"remaining_fraction":0.65,"reset_time":"2026-12-08T23:00:00Z"}]}}"#.data(using: .utf8)!
            let a2 = try? AntigravityUsageProvider.parseCLIJSON(agyCLIJson)
            check(a2?.state.isConnected == true && abs((a2?.primaryWindow?.usedPercent ?? 0) - 35.0) < 0.01, "Antigravity agy CLI quota_summary")

            let agyRealTSV = #"{"status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t89%\t2026-12-13T00:47:29Z\nGemini Models\tFive Hour Limit Remaining\t57%\t2026-12-08T21:45:13Z\nClaude and GPT models\tWeekly Limit Remaining\t3%\t2026-12-09T17:53:47Z\n"}"#.data(using: .utf8)!
            let a3 = try? AntigravityUsageProvider.parseCLIJSON(agyRealTSV)
            check(a3?.state.isConnected == true && abs((a3?.primaryWindow?.usedPercent ?? 0) - 43.0) < 0.01 && abs((a3?.secondaryWindow?.usedPercent ?? 0) - 11.0) < 0.01 && a3?.note == .claudeGPTWeekly(percent: 97) && a3?.note?.shortText(english: true) == "C/G 97%", "Antigravity real TSV groups")

            let geminiJson = ")]}'\n" + #"{"data":{"viewer":{"rpcs":{"getUsageInfo":{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.45},{"poolType":"GXU_WEEKLY","percentageUsed":21.0}]}}}}}"#
            let g1 = try? GeminiUsageProvider.parseGraphQLResponse(geminiJson.data(using: .utf8)!)
            check(g1?.state.isConnected == true && abs((g1?.primaryWindow?.usedPercent ?? 0) - 45.0) < 0.01 && abs((g1?.secondaryWindow?.usedPercent ?? 0) - 21.0) < 0.01, "Gemini UsagePageQuery")

            let grokCamel = #"{"usagePercent":18.5,"nextResetTimestampUtc":"2026-12-10T00:00:00Z","availableBankedResetCount":2}"#.data(using: .utf8)!
            let gr1 = try? GrokBotUsageProvider.parseSandUsageJSON(grokCamel)
            check(gr1?.state.isConnected == true && abs((gr1?.primaryWindow?.usedPercent ?? 0) - 18.5) < 0.01 && gr1?.note == .bankedResets(count: 2) && gr1?.note?.shortText(english: false) == "备用重置 ×2", "GrokBot camelCase")

            let grokSnake = #"{"usage_percent":37,"next_reset_timestamp_utc":1797000000000}"#.data(using: .utf8)!
            let gr2 = try? GrokBotUsageProvider.parseSandUsageJSON(grokSnake)
            check(gr2?.state.isConnected == true && abs((gr2?.primaryWindow?.usedPercent ?? 0) - 37.0) < 0.01 && gr2?.primaryWindow?.resetsAt != nil, "GrokBot snake_case")
        }

        // 3b. ChatGPT (Codex): credentials from ~/.codex/auth.json and the wham/usage reply
        do {
            func creds(_ json: String) -> (accessToken: String, accountId: String?)? {
                ChatGPTUsageProvider.extractCredentials(fromAuthJSON: Data(json.utf8))
            }
            func parse(_ json: String, now: Date = Date()) -> AIUsageSnapshot? {
                try? ChatGPTUsageProvider.parseUsageResponse(Data(json.utf8), now: now)
            }
            func near(_ a: Double?, _ b: Double) -> Bool {
                guard let a else { return false }
                return abs(a - b) < 0.01
            }

            // Credentials
            let full = creds(#"{"OPENAI_API_KEY":null,"tokens":{"id_token":"i","access_token":"tok-123","refresh_token":"r","account_id":"acct-9"},"last_refresh":"2026-12-01T00:00:00Z"}"#)
            check(full?.accessToken == "tok-123" && full?.accountId == "acct-9", "ChatGPT credentials: access token and account id from tokens")
            let noAccount = creds(#"{"tokens":{"access_token":"tok"}}"#)
            check(noAccount?.accessToken == "tok" && noAccount?.accountId == nil, "ChatGPT credentials: the account id is optional")
            let badAccount = creds(#"{"tokens":{"access_token":"tok","account_id":7}}"#)
            check(badAccount?.accessToken == "tok" && badAccount?.accountId == nil, "ChatGPT credentials: a non-string account id is ignored")
            check(creds(#"{"tokens":{"access_token":""}}"#) == nil, "ChatGPT credentials: an empty access token is no sign-in")
            check(creds(#"{"tokens":{"access_token":5}}"#) == nil, "ChatGPT credentials: a non-string access token is no sign-in")
            check(creds(#"{"tokens":{"account_id":"acct-9"}}"#) == nil, "ChatGPT credentials: an account id alone is no sign-in")
            check(creds(#"{"access_token":"top-level"}"#) == nil && creds(#"{"tokens":"nope"}"#) == nil, "ChatGPT credentials: the token must be inside a tokens object")
            check(creds("garbage") == nil && creds("[]") == nil && creds("") == nil, "ChatGPT credentials: invalid JSON is no sign-in")

            // 5h / 7d windows with epoch-second reset times
            let now = Date(timeIntervalSince1970: 1_796_000_000)
            let epoch = parse(#"{"plan_type":"plus","rate_limit":{"allowed":true,"primary_window":{"used_percent":42,"limit_window_seconds":18000,"reset_after_seconds":3600,"reset_at":1797000000},"secondary_window":{"used_percent":78.5,"limit_window_seconds":604800,"reset_at":1797500000.0}}}"#, now: now)
            check(epoch?.platform == .chatgpt && epoch?.state == .connected && epoch?.sourceName == "ChatGPT OAuth" && epoch?.updatedAt == now, "ChatGPT usage: connected snapshot with its source and time")
            check(epoch?.primaryWindow?.label == "5h" && near(epoch?.primaryWindow?.usedPercent, 42) && epoch?.primaryWindow?.resetsAt == Date(timeIntervalSince1970: 1_797_000_000), "ChatGPT usage: 5h window, integer percent, epoch reset")
            check(epoch?.secondaryWindow?.label == "7d" && near(epoch?.secondaryWindow?.usedPercent, 78.5) && epoch?.secondaryWindow?.resetsAt == Date(timeIntervalSince1970: 1_797_500_000), "ChatGPT usage: 7d window, fractional percent, epoch reset")
            check(epoch?.alertLevel == .warning && near(epoch?.headlinePercent, 78.5), "ChatGPT usage: a 7d window past the warning threshold is the headline")

            // ISO-8601 reset times and the top-level window fallback
            let iso = ISO8601DateFormatter()
            let top = parse(#"{"primary_window":{"used_percent":12.5,"reset_at":"2026-12-12T00:00:00Z"},"secondary_window":{"used_percent":3,"reset_at":"2026-12-15T08:30:00.250Z"}}"#)
            check(top?.primaryWindow?.label == "5h" && near(top?.primaryWindow?.usedPercent, 12.5) && top?.primaryWindow?.resetsAt == iso.date(from: "2026-12-12T00:00:00Z"), "ChatGPT usage: top-level primary window, ISO-8601 reset")
            check(top?.secondaryWindow?.label == "7d" && near(top?.secondaryWindow?.usedPercent, 3) && top?.secondaryWindow?.resetsAt != nil, "ChatGPT usage: top-level secondary window, fractional-second ISO-8601 reset")
            let nullLimit = parse(#"{"rate_limit":null,"primary_window":{"used_percent":9}}"#)
            check(near(nullLimit?.primaryWindow?.usedPercent, 9), "ChatGPT usage: a null rate_limit falls back to the top-level windows")
            let nested = parse(#"{"rate_limit":{"primary_window":{"used_percent":60}},"primary_window":{"used_percent":1}}"#)
            check(near(nested?.primaryWindow?.usedPercent, 60), "ChatGPT usage: rate_limit wins over the top-level fallback")

            // Labels follow limit_window_seconds, else the slot
            let weeklyOnly = parse(#"{"rate_limit":{"primary_window":{"used_percent":95,"limit_window_seconds":604800}}}"#)
            check(weeklyOnly?.primaryWindow?.label == "7d" && weeklyOnly?.secondaryWindow == nil && weeklyOnly?.primaryWindow?.resetsAt == nil && weeklyOnly?.alertLevel == .critical, "ChatGPT usage: a weekly-only plan is labelled 7d from its window length")
            let odd = parse(#"{"rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":17990},"secondary_window":{"used_percent":2,"limit_window_seconds":3600}}}"#)
            check(odd?.primaryWindow?.label == "5h" && odd?.secondaryWindow?.label == "7d", "ChatGPT usage: about 18000 s is 5h, an unknown length keeps the slot's label")
            let swapped = parse(#"{"rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":604000},"secondary_window":{"used_percent":2,"limit_window_seconds":18001.0}}}"#)
            check(swapped?.primaryWindow?.label == "7d" && swapped?.secondaryWindow?.label == "5h", "ChatGPT usage: about 604800 s is 7d whichever slot it is in")

            // Missing and invalid input
            check(parse("not json") == nil && parse("[1,2]") == nil && parse("") == nil, "ChatGPT usage: non-JSON or a non-object throws")
            let empty = parse("{}")
            check(empty?.state == .connected && empty?.primaryWindow == nil && empty?.secondaryWindow == nil && empty?.alertLevel == .normal, "ChatGPT usage: no windows reads as no usage, never an alert")
            let partial = parse(#"{"rate_limit":{"primary_window":{"used_percent":"42"},"secondary_window":{"used_percent":10}}}"#)
            check(partial?.primaryWindow == nil && near(partial?.secondaryWindow?.usedPercent, 10), "ChatGPT usage: a non-numeric used_percent drops only that window")
            check(parse(#"{"rate_limit":{"primary_window":{"limit_window_seconds":18000}}}"#)?.primaryWindow == nil, "ChatGPT usage: a window without used_percent is dropped")
            check(parse(#"{"rate_limit":{"primary_window":"busy","secondary_window":[1]}}"#)?.primaryWindow == nil, "ChatGPT usage: a window of the wrong type is dropped")
            let badResets = parse(#"{"rate_limit":{"primary_window":{"used_percent":5,"reset_at":"soon"},"secondary_window":{"used_percent":6,"reset_at":0}}}"#)
            check(near(badResets?.primaryWindow?.usedPercent, 5) && badResets?.primaryWindow?.resetsAt == nil && near(badResets?.secondaryWindow?.usedPercent, 6) && badResets?.secondaryWindow?.resetsAt == nil, "ChatGPT usage: unusable reset times are ignored, the usage is kept")
            let range = parse(#"{"rate_limit":{"primary_window":{"used_percent":130},"secondary_window":{"used_percent":0}}}"#)
            check(near(range?.primaryWindow?.usedPercent, 100) && near(range?.secondaryWindow?.usedPercent, 0), "ChatGPT usage: over 100% is capped, 0% stays a window")

            // Platform metadata and sign-in states
            check(AIPlatform.chatgpt.rawValue == "chatgpt" && AIPlatform(rawValue: "chatgpt") == .chatgpt && AIPlatform.chatgpt.id == "chatgpt", "ChatGPT platform raw value")
            check(AIPlatform.chatgpt.displayName == "ChatGPT" && AIPlatform.chatgpt.fullName == "ChatGPT (Codex)" && AIPlatform.chatgpt.symbolName == "bubble.left.and.sparkles", "ChatGPT platform names and symbol")
            check(AIPlatform.allCases.contains(.chatgpt) && AIPlatform.chatgpt.alertThresholds == (75, 90), "ChatGPT is a regular platform with the default thresholds")
            check(UsageAuthReason.chatgptNotSignedIn.text(english: true) == "Sign in to ChatGPT app" && UsageAuthReason.chatgptNotSignedIn.text(english: false) == "请先在 ChatGPT 应用登录", "ChatGPT not-signed-in hint")
            check(UsageAuthReason.chatgptExpired.text(english: true) == "ChatGPT sign-in expired" && UsageAuthReason.chatgptExpired.text(english: false) == "ChatGPT 登录已过期，请打开应用刷新", "ChatGPT expired hint")
            check(UsagePlatformAction.forState(.needsAuth(.chatgptNotSignedIn)) == .connect && UsagePlatformAction.forState(.needsAuth(.chatgptExpired)) == .connect, "a missing or expired ChatGPT sign-in opens the app, an error only refetches")
            let needsAuth = AIUsageSnapshot(platform: .chatgpt, state: .needsAuth(.chatgptNotSignedIn), sourceName: "Codex Auth")
            check(needsAuth.alertLevel == .normal && needsAuth.settingsStatusText(moduleEnabled: true, english: true) == "Sign in to ChatGPT app", "ChatGPT needs-auth snapshot reads as its reason")
            let stateRound = try? JSONDecoder().decode(ProviderConnectionState.self, from: JSONEncoder().encode(ProviderConnectionState.needsAuth(.chatgptExpired)))
            check(stateRound == .needsAuth(.chatgptExpired), "ChatGPT auth reasons survive encode and decode")
            check(UsageCoordinator().snapshot(for: .chatgpt).state == .loading, "the coordinator starts ChatGPT as loading like every platform")
            check(ChatGPTUsageProvider.chatGPTAppPaths.first == "/Applications/ChatGPT.app" && ChatGPTUsageProvider.chatGPTAppPaths.count == 2, "ChatGPT app is looked for in both Applications folders")
        }

        // 3c. Muse: Settings › General page text, network replies, sign-in detection
        do {
            let cal = Calendar.current
            func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
                cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
            }
            func ymd(_ date: Date?) -> [Int] {
                guard let date else { return [] }
                let c = cal.dateComponents([.year, .month, .day], from: date)
                return [c.year ?? 0, c.month ?? 0, c.day ?? 0]
            }
            func near(_ a: Double?, _ b: Double) -> Bool {
                guard let a else { return false }
                return abs(a - b) < 0.01
            }

            // The exact text of the Settings › General usage block.
            let dec9 = day(2026, 12, 9)
            let shot = MuseUsageProvider.parseDOMUsageText("Usage\nFree plan\n0% used\nWeekly limit resets on Dec 15", now: dec9)
            check(shot?.platform == .muse && shot?.state == .connected && shot?.sourceName == "Muse Web" && shot?.updatedAt == dec9, "Muse page text: connected snapshot with its source and time")
            check(shot?.primaryWindow?.label == "7d" && near(shot?.primaryWindow?.usedPercent, 0) && shot?.secondaryWindow == nil, "Muse page text: 0% used of the weekly limit is a 7d window")
            check(ymd(shot?.primaryWindow?.resetsAt) == [2026, 12, 15], "Muse page text: 'resets on Dec 15' is this year's Dec 15")
            check(shot?.alertLevel == .normal, "Muse page text: 0% never alerts")

            // Non-zero usage and the year rolling over.
            let dec28 = day(2026, 12, 28)
            let rollover = MuseUsageProvider.parseDOMUsageText("Usage\nPro plan\n42% used\nWeekly limit resets on Jan 3", now: dec28)
            check(near(rollover?.primaryWindow?.usedPercent, 42) && rollover?.primaryWindow?.label == "7d", "Muse page text: 42% used")
            check(ymd(rollover?.primaryWindow?.resetsAt) == [2027, 1, 3], "Muse page text: 'Jan 3' read on Dec 28 is next year's Jan 3")
            let explicitYear = MuseUsageProvider.parseDOMUsageText("87.5 % USED\nWeekly limit resets on January 3, 2028", now: dec28)
            check(near(explicitYear?.primaryWindow?.usedPercent, 87.5) && ymd(explicitYear?.primaryWindow?.resetsAt) == [2028, 1, 3] && explicitYear?.alertLevel == .warning, "Muse page text: fractional percent, any case, an explicit year is kept")
            let today = MuseUsageProvider.parseDOMUsageText("5% used\nWeekly limit resets on Dec 28", now: dec28)
            check(ymd(today?.primaryWindow?.resetsAt) == [2026, 12, 28], "Muse page text: a reset earlier today stays this year")

            // Window labels and the looser "Usage … %" form.
            check(MuseUsageProvider.parseDOMUsageText("10% used\nDaily limit resets on Dec 10", now: dec9)?.primaryWindow?.label == "1d", "Muse page text: a daily limit is 1d")
            check(MuseUsageProvider.parseDOMUsageText("10% used\n5-hour limit", now: dec9)?.primaryWindow?.label == "5h", "Muse page text: a 5-hour limit is 5h")
            check(MuseUsageProvider.parseDOMUsageText("已使用 10% used\n每週上限", now: dec9)?.primaryWindow?.label == "7d", "Muse page text: a Chinese weekly limit is 7d")
            let loose = MuseUsageProvider.parseDOMUsageText("Usage\nFree plan\n12%", now: dec9)
            check(near(loose?.primaryWindow?.usedPercent, 12) && loose?.primaryWindow?.label == "7d" && loose?.primaryWindow?.resetsAt == nil, "Muse page text: a percentage after 'Usage' counts, the window defaults to 7d, no reset date")
            check(MuseUsageProvider.parseDOMUsageText("Ask Muse anything", now: dec9) == nil && MuseUsageProvider.parseDOMUsageText("", now: dec9) == nil, "Muse page text: no usage block, no snapshot")
            check(MuseUsageProvider.parseDOMUsageText("Save 20% today", now: dec9) == nil, "Muse page text: an unrelated percentage is not usage")
            check(MuseUsageProvider.parseDOMUsageText("3% used\nWeekly limit resets on Foo 99", now: dec9)?.primaryWindow?.resetsAt == nil, "Muse page text: an unreadable reset date is ignored, the usage is kept")

            // Regression: odd whitespace, reversed DOM order, a detached percentage, localized text.
            let spaced = MuseUsageProvider.parseDOMUsageText("0\u{00A0}%\u{200B} used", now: dec9)
            check(near(spaced?.primaryWindow?.usedPercent, 0) && spaced?.state == .connected, "Muse page text: no-break and zero-width spaces around '%' are ignored")
            check(near(MuseUsageProvider.parseDOMUsageText("7\u{202F}%\u{FEFF}used", now: dec9)?.primaryWindow?.usedPercent, 7), "Muse page text: narrow no-break space and BOM are ignored")
            let reversed = MuseUsageProvider.parseDOMUsageText("0% used\nFree plan\nWeekly limit resets on Dec 15", now: dec9)
            check(near(reversed?.primaryWindow?.usedPercent, 0) && reversed?.primaryWindow?.label == "7d" && ymd(reversed?.primaryWindow?.resetsAt) == [2026, 12, 15], "Muse page text: the percentage before 'Free plan' and the weekly limit")
            let bare = MuseUsageProvider.parseDOMUsageText("0%\nWeekly limit resets on Dec 15", now: dec9)
            check(near(bare?.primaryWindow?.usedPercent, 0) && ymd(bare?.primaryWindow?.resetsAt) == [2026, 12, 15], "Muse page text: a bare percentage right before 'Weekly limit' counts")
            let detached = MuseUsageProvider.parseDOMUsageText("Usage\nFree plan\nWeekly limit resets on Dec 15\n12%", now: dec9)
            check(near(detached?.primaryWindow?.usedPercent, 12) && ymd(detached?.primaryWindow?.resetsAt) == [2026, 12, 15], "Muse page text: the percentage on its own line after the reset date, the day of month is not mistaken for it")
            let localized = MuseUsageProvider.parseDOMUsageText("已使用 18%", now: dec9)
            check(near(localized?.primaryWindow?.usedPercent, 18) && localized?.primaryWindow?.label == "7d", "Muse page text: localized '已使用 18%'")
            check(near(MuseUsageProvider.parseDOMUsageText("用量\n33% 已用", now: dec9)?.primaryWindow?.usedPercent, 33), "Muse page text: localized '33% 已用'")
            let relative = MuseUsageProvider.parseDOMUsageText("5% used\nWeekly limit resets in 2d 3h", now: dec9)
            check(relative?.primaryWindow?.resetsAt == dec9.addingTimeInterval(2 * 86_400 + 3 * 3_600), "Muse page text: 'resets in 2d 3h' is counted from now")
            check(MuseUsageProvider.parseDOMUsageText("5% used\nWeekly limit resets in a while", now: dec9)?.primaryWindow?.resetsAt == nil, "Muse page text: 'resets in' without a duration gives no reset date")

            // Network replies
            func net(_ json: String) -> AIUsageSnapshot? {
                MuseUsageProvider.parseNetworkResponse(Data(json.utf8), now: dec9)
            }
            let nested = net(#"{"data":{"viewer":{"limits":[{"name":"x"},{"weekly_limit":{"used_percent":37.5,"resets_at":1797000000}}]}}}"#)
            check(nested?.platform == .muse && nested?.state == .connected && nested?.sourceName == "Muse Web" && nested?.updatedAt == dec9, "Muse network: connected snapshot with its source and time")
            check(near(nested?.primaryWindow?.usedPercent, 37.5) && nested?.primaryWindow?.label == "7d" && nested?.primaryWindow?.resetsAt == Date(timeIntervalSince1970: 1_797_000_000), "Muse network: a nested used_percent with an epoch reset")
            let isoReset = net(#"{"usagePercent":12,"resetAt":"2026-12-15T00:00:00Z"}"#)
            check(near(isoReset?.primaryWindow?.usedPercent, 12) && isoReset?.primaryWindow?.resetsAt == ISO8601DateFormatter().date(from: "2026-12-15T00:00:00Z"), "Muse network: camelCase percent with an ISO-8601 reset")
            check(net(#"{"weekly_limit_used_percent":64,"reset_at":1797000000000}"#)?.primaryWindow?.resetsAt == Date(timeIntervalSince1970: 1_797_000_000), "Muse network: a reset in milliseconds")
            for key in ["usage_percent", "percent_used", "usedPercent"] {
                check(near(net(#"[{"\#(key)":8}]"#)?.primaryWindow?.usedPercent, 8), "Muse network: \(key) is read")
            }
            let noReset = net(#"{"used_percent":0,"resets_at":"soon"}"#)
            check(near(noReset?.primaryWindow?.usedPercent, 0) && noReset?.primaryWindow?.resetsAt == nil, "Muse network: 0% stays a window, an unusable reset is ignored")
            check(near(net(#"for (;;);{"usage_percent":5}"#)?.primaryWindow?.usedPercent, 5), "Muse network: an anti-hijacking prefix is skipped")
            check(net(#"{"used_percent":250}"#) == nil && net(#"{"usage_percentage":4096}"#) == nil, "Muse network: a value over 100 is an unrelated counter, not usage")
            check(near(net(#"{"used_percent":250,"data":{"usage_percentage":25}}"#)?.primaryWindow?.usedPercent, 25), "Muse network: a counter over 100 does not hide the real percentage")
            check(near(net(#"{"usage_percentage":25}"#)?.primaryWindow?.usedPercent, 25), "Muse network: usage_percentage is read")
            for key in ["weekly_usage_percent", "weeklyUsagePercent"] {
                check(near(net(#"{"\#(key)":100}"#)?.primaryWindow?.usedPercent, 100), "Muse network: \(key) is read, 100 is still a percentage")
            }
            check(net("garbage") == nil && net("{}") == nil && net("[]") == nil && net("") == nil, "Muse network: no usage field, no snapshot")
            check(net(#"{"used_percent":"42"}"#) == nil && net(#"{"used_percent":true}"#) == nil && net(#"{"used_percent":-1}"#) == nil, "Muse network: a non-numeric or negative percentage is not usage")

            // Sign-in detection
            check(MuseUsageProvider.isSignInPageText("Sign in to continue to Muse") && MuseUsageProvider.isSignInPageText("Log in with Meta"), "Muse: English sign-in pages are detected")
            check(MuseUsageProvider.isSignInPageText("登录以继续") && MuseUsageProvider.isSignInPageText("請登入帳號"), "Muse: Chinese sign-in pages are detected")
            check(!MuseUsageProvider.isSignInPageText("Sign in · 0% used") && !MuseUsageProvider.isSignInPageText("Ask Muse anything"), "Muse: a usage page or the app itself is not a sign-in page")
            let loggedInChat = "New chat\nChats\n如何修复登录失败的问题\nSign in flow review\nscheduled tasks\nSettings\nMessage Muse"
            check(!MuseUsageProvider.isSignInPageText(loggedInChat), "Muse: a signed-in chat page whose history mentions 登录 is not a sign-in page")
            check(!MuseUsageProvider.isSignInPageText("如何修复登录失败\nLog out"), "Muse: a page offering 'Log out' is signed in")
            check(!MuseUsageProvider.isSignInPageText(String(repeating: "关于登录的长对话。", count: 200)), "Muse: a long page is the app, not a compact sign-in screen")
            check(MuseUsageProvider.isSignInPageText("Welcome to Muse\nContinue with Meta") && MuseUsageProvider.isSignInPageText("Continue with Facebook\nContinue with Instagram"), "Muse: 'Continue with …' sign-in screens are detected")
            check(MuseUsageProvider.domMessageHandlerName == "museDomCaptured" && MuseUsageProvider.domObserverJS.contains("messageHandlers.museDomCaptured") && MuseUsageProvider.domObserverJS.contains("shadowRoot") && MuseUsageProvider.openSettingsAndReadDOMJS.contains("shadowRoot"), "Muse: the page observer posts to its own handler and both scripts read shadow roots")
            check(["https://auth.meta.com/x", "https://auth.muse.ai/", "https://accountscenter.meta.com/a?b=1", "https://muse.ai/access", "https://muse.ai/login?next=%2F"].allSatisfy { MuseUsageProvider.isSignInURL(URL(string: $0)) }, "Muse: sign-in redirects are recognised")
            check(!MuseUsageProvider.isSignInURL(MuseUsageProvider.usageURL) && !MuseUsageProvider.isSignInURL(nil), "Muse: the usage page itself is not a sign-in redirect")

            // Platform metadata and sign-in states
            check(AIPlatform.muse.rawValue == "muse" && AIPlatform(rawValue: "muse") == .muse && AIPlatform.muse.id == "muse", "Muse platform raw value")
            check(AIPlatform.muse.displayName == "Muse" && AIPlatform.muse.fullName == "Muse" && AIPlatform.muse.symbolName == "sparkles.rectangle.stack", "Muse platform names and symbol")
            check(MuseUsageProvider.usageURL.absoluteString == "https://muse.ai/?settings_tab=general" && MuseUsageProvider.messageHandlerName == "museUsageCaptured", "Muse usage page and message handler name")
            check(UsageAuthReason.museSignIn.text(english: true) == "Sign in to Muse" && UsageAuthReason.museSignIn.text(english: false) == "点此登录 Muse", "Muse sign-in hint")
            check(UsageAuthReason.museConnect.text(english: true) == "Connect Muse" && UsageAuthReason.museConnect.text(english: false) == "点此连接 Muse", "Muse connect hint")
            check(UsagePlatformAction.forState(.needsAuth(.museSignIn)) == .connect && UsagePlatformAction.forState(.needsAuth(.museConnect)) == .connect, "a missing Muse sign-in opens the sign-in window")
            let museRound = try? JSONDecoder().decode(ProviderConnectionState.self, from: JSONEncoder().encode(ProviderConnectionState.needsAuth(.museConnect)))
            check(museRound == .needsAuth(.museConnect), "Muse auth reasons survive encode and decode")
            let museTimeout = MuseUsageProvider.failureSnapshot(for: URLError(.timedOut))
            check(museTimeout.platform == .muse && museTimeout.state == .error(.timedOut) && UsagePlatformAction.forState(museTimeout.state) == .refresh, "Muse 20 s timeout retries instead of opening sign-in")
            check(UsageCoordinator().snapshot(for: .muse).state == .loading, "the coordinator starts Muse as loading like every platform")
            check(GeminiUsageProvider.disableWebAuthnJS.contains("PublicKeyCredential") && GeminiUsageProvider.disableWebAuthnJS.contains("navigator.credentials"), "the WebAuthn mask hides both passkey entry points")
        }

        // 19. Child processes: no pipe deadlock, bounded by a timeout
        do {
            let big = ProcessRunner.run("/bin/sh", arguments: ["-c", "head -c 300000 /dev/zero"], timeout: 10)
            check(big.status == 0 && !big.timedOut && big.output.count == 300000, "output larger than the pipe buffer is read in full without hanging")
            let started = Date()
            let slow = ProcessRunner.run("/bin/sleep", arguments: ["5"], timeout: 0.3)
            check(slow.timedOut && Date().timeIntervalSince(started) < 3, "a command that does not finish is stopped after its timeout")
            let missing = ProcessRunner.run("/nonexistent/tokenisle-tool", arguments: [], timeout: 1)
            check(missing.launchFailed && missing.output.isEmpty, "a missing executable is reported, not thrown")
            let stdinStarted = Date()
            let cat = ProcessRunner.run("/bin/cat", arguments: [], timeout: 3)
            check(!cat.timedOut && cat.output.isEmpty && Date().timeIntervalSince(stdinStarted) < 2, "a tool reading stdin gets EOF at once instead of waiting for input")
            let capped = ProcessRunner.run("/bin/sh", arguments: ["-c", "head -c 5000 /dev/zero"], timeout: 5, maxOutputBytes: 1000)
            check(capped.output.count == 1000 && capped.status == 0, "output beyond the cap is dropped but the command still completes")
            let merged = ProcessRunner.run("/bin/sh", arguments: ["-c", "echo out; echo err 1>&2"], timeout: 5, mergeStandardError: true)
            check(merged.text.contains("out") && merged.text.contains("err"), "stderr can be merged into the output")
        }

        // 20. Antigravity: not installed vs not signed in
        do {
            let cands = AntigravityUsageProvider.agyCandidatePaths(home: "/Users/someone")
            check(cands.first == "/Users/someone/.local/bin/agy" && cands.count == 3, "agy candidate paths follow the home directory")
            check(AntigravityUsageProvider.locateAgy(candidates: cands, isExecutable: { _ in false }) == nil, "no agy anywhere is reported as not installed")
            check(AntigravityUsageProvider.locateAgy(candidates: cands, isExecutable: { $0 == "/opt/homebrew/bin/agy" }) == "/opt/homebrew/bin/agy", "agy is found in Homebrew")
            let signIn = AntigravityUsageProvider.interpretCLIResult(status: 1, output: "Please sign in first", timedOut: false)
            check(signIn?.state == .needsAuth(.agyNotSignedIn), "agy asking to sign in maps to not signed in")
            check(AntigravityUsageProvider.interpretCLIResult(status: 0, output: "{}", timedOut: true) == nil, "a timed-out agy falls through to the next source")
            check(AntigravityUsageProvider.interpretCLIResult(status: 2, output: "boom", timedOut: false) == nil, "a failing agy falls through to the next source")
            let script = AntigravityUsageProvider.signInScript(agyPath: "/Users/o'neil/.local/bin/agy", english: true)
            check(script.contains("'/Users/o'\\''neil/.local/bin/agy'") && script.contains("Starting Antigravity") && script.contains("refresh your usage automatically") && !script.contains("正在"), "sign-in script quotes the path and follows the app language")
            let scriptZh = AntigravityUsageProvider.signInScript(agyPath: "/usr/local/bin/agy", english: false)
            check(script.contains("=== Tokenisle: Starting Antigravity") && scriptZh.contains("=== Tokenisle: 正在启动"),
                  "sign-in script is branded Tokenisle in both languages")
        }

        // 21. Usage states render in either language; no Chinese leaks into English
        do {
            func hasCJK(_ s: String) -> Bool { s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
            var auths: [UsageAuthReason] = [.claudeNotSignedIn, .claudeExpired, .agyNotInstalled, .agyNotSignedIn, .geminiSignIn, .geminiConnect, .chatgptNotSignedIn, .chatgptExpired, .museSignIn, .museConnect, .manuallyDisconnected]
            auths += [.grokSignIn, .grokExpired]
            check(auths.allSatisfy { !hasCJK($0.text(english: true)) && hasCJK($0.text(english: false)) }, "every sign-in hint exists in both languages")
            check(auths.allSatisfy { $0.text(english: true).count <= 25 }, "every English sign-in hint fits inside the 2x2 usage card without truncating")
            let errors: [UsageErrorReason] = [.invalidResponse, .offline, .timedOut, .requestFailed, .http(status: 503), .rateLimited(retryAfterSeconds: 60), .usageUnreadable]
            check(errors.allSatisfy { !hasCJK($0.text(english: true)) }, "every error reads in English when English is on")
            check(UsageErrorReason.offline.text(english: true) == "Offline", "offline error uses concise macOS wording")
            check(UsageErrorReason.http(status: 503).text(english: false) == "HTTP 503", "HTTP errors keep their status code")
            check(UsageErrorReason.from(URLError(.notConnectedToInternet)) == .offline && UsageErrorReason.from(URLError(.timedOut)) == .timedOut && UsageErrorReason.from(URLError(.badURL)) == .requestFailed, "transport errors map to reasons")
            check(AntigravityUsageProvider.agyCandidatePaths().count == 3, "candidate list is stable")

            // Refresh policy: keep the last good numbers through passing failures, back off on 429.
            do {
                let t0 = Date(timeIntervalSince1970: 1_800_000_000)
                let good = AIUsageSnapshot(platform: .claude, primaryWindow: UsageWindow(label: "5h", usedPercent: 42, resetsAt: nil),
                                           state: .connected, updatedAt: t0, sourceName: "Claude OAuth")
                let limited = AIUsageSnapshot(platform: .claude, state: .error(.rateLimited(retryAfterSeconds: 120)), updatedAt: t0.addingTimeInterval(300))
                let kept = UsageRefreshPolicy.displayed(new: limited, lastGood: good, consecutiveFailures: 1, now: t0.addingTimeInterval(300))
                check(kept.state.isConnected && kept.primaryWindow?.usedPercent == 42 && kept.updatedAt == t0, "policy: a 429 keeps the last numbers and their time")
                check(kept.refreshIssue == .rateLimited(retryAfterSeconds: 120), "policy: kept numbers say why they are old")
                let tooOld = UsageRefreshPolicy.displayed(new: limited, lastGood: good, consecutiveFailures: 1, now: t0.addingTimeInterval(4 * 3600))
                check(tooOld.state == .error(.rateLimited(retryAfterSeconds: 120)), "policy: numbers older than 3 h are not kept")
                check(UsageRefreshPolicy.displayed(new: good, lastGood: nil, consecutiveFailures: 0, now: t0) == good, "policy: a good result shows as is")
                let signedOut = AIUsageSnapshot(platform: .claude, state: .needsAuth(.claudeExpired))
                check(UsageRefreshPolicy.displayed(new: signedOut, lastGood: good, consecutiveFailures: 1, now: t0) == signedOut, "policy: a sign-out shows at once")

                let museGood = AIUsageSnapshot(platform: .muse, primaryWindow: UsageWindow(label: "7d", usedPercent: 12, resetsAt: nil),
                                               state: .connected, updatedAt: t0, sourceName: "Muse Web")
                let unreadable = AIUsageSnapshot(platform: .muse, state: .needsAuth(.museConnect), sourceName: "Muse Web")
                let museKept = UsageRefreshPolicy.displayed(new: unreadable, lastGood: museGood, consecutiveFailures: 1, now: t0.addingTimeInterval(300))
                check(museKept.state.isConnected && museKept.refreshIssue == .usageUnreadable, "policy: a slow Muse page keeps the last numbers")
                let museFirst = UsageRefreshPolicy.displayed(new: unreadable, lastGood: nil, consecutiveFailures: 1, now: t0)
                check(museFirst.state == .error(.usageUnreadable), "policy: a slow Muse page with nothing to keep offers Retry, not Connect")
                let museGiveUp = UsageRefreshPolicy.displayed(new: unreadable, lastGood: museGood, consecutiveFailures: 3, now: t0.addingTimeInterval(900))
                check(museGiveUp.state == .needsAuth(.museConnect), "policy: three unreadable pages in a row ask to connect")
                let museSignIn = AIUsageSnapshot(platform: .muse, state: .needsAuth(.museSignIn))
                check(UsageRefreshPolicy.displayed(new: museSignIn, lastGood: museGood, consecutiveFailures: 1, now: t0) == museSignIn, "policy: a Muse sign-in page shows at once")

                check(UsageRefreshPolicy.rateLimit(of: limited) == .some(120), "policy: Retry-After is carried")
                check(UsageRefreshPolicy.rateLimit(of: AIUsageSnapshot(platform: .claude, state: .error(.http(status: 429)))) == .some(nil), "policy: bare HTTP 429 counts as a rate limit")
                check(UsageRefreshPolicy.rateLimit(of: AIUsageSnapshot(platform: .claude, state: .error(.http(status: 503)))) == nil, "policy: 503 is not a rate limit")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 1, retryAfterSeconds: nil) == 120, "backoff: 2 min first")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 2, retryAfterSeconds: nil) == 240, "backoff: then 4 min")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 5, retryAfterSeconds: nil) == 1800, "backoff: capped at 30 min")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 40, retryAfterSeconds: nil) == 1800, "backoff: long streaks stay at 30 min")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 1, retryAfterSeconds: 600) == 600, "backoff: a longer Retry-After wins")
                check(UsageRefreshPolicy.backoff(afterRateLimits: 1, retryAfterSeconds: 999_999) == 3600, "backoff: never more than an hour")
                check(UsageRefreshPolicy.retryAfterSeconds(header: "120") == 120 && UsageRefreshPolicy.retryAfterSeconds(header: " 30 ") == 30, "Retry-After: seconds")
                let httpDate = "Fri, 15 Jan 2027 08:01:30 GMT"
                let base = ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z")!
                check(UsageRefreshPolicy.retryAfterSeconds(header: httpDate, now: base) == 90, "Retry-After: HTTP date")
                check(UsageRefreshPolicy.retryAfterSeconds(header: "soon") == nil && UsageRefreshPolicy.retryAfterSeconds(header: nil) == nil, "Retry-After: junk ignored")

                let encoded = try? JSONEncoder().encode(kept)
                let decoded = encoded.flatMap { try? JSONDecoder().decode(AIUsageSnapshot.self, from: $0) }
                check(decoded == kept, "snapshot with refreshIssue round trips")
                var plain = good
                plain.refreshIssue = nil
                let legacy = (try? JSONEncoder().encode(plain)).flatMap { try? JSONDecoder().decode(AIUsageSnapshot.self, from: $0) }
                check(legacy?.refreshIssue == nil && legacy?.state.isConnected == true, "snapshot without refreshIssue still decodes")
            }

            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let soon = UsageCoordinator.formatReset(now, now: now)
            check(soon == .soon, "a reset that is due now is 'soon'")
            check(soon?.resetsInText(english: false) == "即将重置" && soon?.resetsInText(english: true) == "resets soon", "no more 「即将重置 后重置」 / 'resets in 即将重置'")
            check(soon?.resetLabelText(english: true) == "Resets soon" && soon?.compactText(english: true) == "soon", "'soon' has its own short forms")
            let later = UsageCoordinator.formatReset(now.addingTimeInterval(2 * 3600 + 5 * 60), now: now)
            check(later == .remaining("2h5m") && later?.resetsInText(english: true) == "resets in 2h5m" && later?.resetsInText(english: false) == "2h5m 后重置", "durations are phrased per language")
            check(later?.resetLabelText(english: true) == "Resets in 2h5m", "resetLabelText matches 'Resets soon' grammar")
            check(UsageCoordinator.formatReset(now.addingTimeInterval(3 * 86400 + 3600), now: now) == .remaining("3d1h"), "days format")
            check(UsageCoordinator.formatReset(nil, now: now) == nil, "no reset date, no text")

            check(UsageWindow(label: UsageWindow.cycleLabel, usedPercent: 1).displayLabel(english: true) == "Cycle" && UsageWindow(label: UsageWindow.cycleLabel, usedPercent: 1).displayLabel(english: false) == "周期", "Grok window label is translated")
            check(UsageWindow(label: UsageWindow.quotaLabel, usedPercent: 1).displayLabel(english: true) == "Quota" && UsageWindow(label: UsageWindow.averageLabel, usedPercent: 1).displayLabel(english: true) == "Avg", "AGY fallback labels are translated")
            check(UsageWindow(label: "5h", usedPercent: 1).displayLabel(english: false) == "5h", "5h / 7d labels stay as they are")
            check(UsageNote.bankedResets(count: 3).longText(english: true) == "Banked resets ×3" && UsageNote.bankedResets(count: 3).tag(english: true) == ("Bank", "×3"), "banked resets note in English")
            check(UsageNote.claudeGPTWeekly(percent: 40).longText(english: false) == "Claude/GPT 7d 40%", "C/G note long form")

            let grok = try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usagePercent": 10}"#.utf8))
            check(grok?.primaryWindow?.label == UsageWindow.cycleLabel, "Grok stores a language-neutral window label")
            check(UsageCoordinator.updatedAgoText(since: now, now: now.addingTimeInterval(5), english: true) == "just now" && UsageCoordinator.updatedAgoText(since: now, now: now.addingTimeInterval(130), english: false) == "2m 前", "last-updated text")
        }

        // 22. Retry vs connect, and the usage module switch
        do {
            check(UsagePlatformAction.forState(.error(.offline)) == .refresh, "an error is retried with a fetch, not a sign-in")
            check(UsagePlatformAction.forState(.needsAuth(.geminiSignIn)) == .connect, "a missing sign-in opens the sign-in flow")
            check(UsagePlatformAction.forState(.connected) == .refresh && UsagePlatformAction.forState(.loading) == .refresh, "connected / loading only refresh")
            check(ProviderConnectionState.error(.timedOut).isError && !ProviderConnectionState.connected.isError, "isError")

            let coord = UsageCoordinator()
            check(coord.isActive, "usage polling is active by default")
            coord.stopPeriodicRefresh()
            check(!coord.isActive && !coord.isRefreshing, "turning the module off stops polling")
            check(AIPlatform.allCases.allSatisfy { coord.snapshot(for: $0).state == .loading }, "turning the module off clears what was shown (no stale alert)")
            coord.applyCapturedSnapshot(AIUsageSnapshot(platform: .gemini, primaryWindow: UsageWindow(label: "5h", usedPercent: 90), state: .connected))
            check(coord.snapshot(for: .gemini).state == .loading, "results arriving while off are ignored")
            coord.setActive(false, intervalSeconds: 180)
            check(!coord.isActive, "setActive(false) twice is harmless")
        }

        // Manual Disconnect: bilingual reason, and the coordinator never fetches a disconnected platform.
        do {
            func hasCJK(_ s: String) -> Bool { s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
            let en = UsageAuthReason.manuallyDisconnected.text(english: true)
            let zh = UsageAuthReason.manuallyDisconnected.text(english: false)
            check(en == "Disconnected — connect" && zh == "已断开，点此重新连接", "manually disconnected hint in both languages")
            check(!hasCJK(en) && hasCJK(zh) && en.count <= 25, "manually disconnected hint: no Chinese in English, fits the 2x2 card (<= 25)")
            check(hasCJK(UsageAuthReason.manuallyDisconnected.text(language: .zhHant)), "manually disconnected hint has a Traditional Chinese form")
            check(UsagePlatformAction.forState(.needsAuth(.manuallyDisconnected)) == .connect, "a manually disconnected platform offers Connect")
            let reasonRound = try? JSONDecoder().decode(ProviderConnectionState.self, from: JSONEncoder().encode(ProviderConnectionState.needsAuth(.manuallyDisconnected)))
            check(reasonRound == .needsAuth(.manuallyDisconnected), "the manually disconnected reason survives encode and decode")

            let coord = UsageCoordinator()
            check(coord.disconnectedPlatforms.isEmpty, "the coordinator starts with nothing disconnected")
            coord.setDisconnectedPlatforms([.claude, .chatgpt])
            check(coord.disconnectedPlatforms == [.claude, .chatgpt], "disconnected platforms are stored")
            for p in [AIPlatform.claude, .chatgpt] {
                let snap = coord.snapshot(for: p)
                check(snap.state == .needsAuth(.manuallyDisconnected) && snap.sourceName == "Tokenisle" && !snap.state.isConnected && snap.alertLevel == .normal, "\(p.rawValue) reads as disconnected, never alerting")
                check(coord.action(for: p) == .connect, "\(p.rawValue) disconnected: the button connects")
                check(snap.settingsStatusText(moduleEnabled: true, english: true) == en, "\(p.rawValue) disconnected: Settings subtitle is the reason")
            }
            check(coord.snapshot(for: .antigravity).state == .loading, "other platforms are left alone")
            // Module off first, so reconnecting here starts no real fetch (no Keychain, no network).
            coord.stopPeriodicRefresh()
            coord.setDisconnectedPlatforms([.chatgpt])
            check(coord.disconnectedPlatforms == [.chatgpt] && coord.snapshot(for: .claude).state == .loading, "reconnecting while the module is off fetches nothing")
            coord.setDisconnectedPlatforms([])
            check(coord.disconnectedPlatforms.isEmpty, "every platform can be reconnected")
        }

        // Offline / timeouts are errors to retry, not a missing sign-in.
        do {
            let gTimeout = GeminiUsageProvider.failureSnapshot(for: URLError(.timedOut))
            check(gTimeout.state == .error(.timedOut) && UsagePlatformAction.forState(gTimeout.state) == .refresh, "Gemini 20 s timeout retries instead of opening sign-in")
            check(GeminiUsageProvider.failureSnapshot(for: URLError(.notConnectedToInternet)).state == .error(.offline), "Gemini offline reads as offline")
            check(GeminiUsageProvider.failureSnapshot(for: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)).state == .error(.requestFailed), "Gemini DNS failure is a plain request failure")

            func agy(_ status: Int32?, _ out: String, timedOut: Bool = false, installed: Bool = true, launchFailed: Bool = false) -> ProviderConnectionState {
                AntigravityUsageProvider.unansweredState(agyInstalled: installed, cliStatus: status, cliOutput: out, cliTimedOut: timedOut, cliLaunchFailed: launchFailed)
            }
            check(agy(nil, "", installed: false) == .needsAuth(.agyNotInstalled), "no agy is still 'not installed'")
            check(agy(nil, "", timedOut: true) == .error(.timedOut), "agy timing out is a timeout, not a sign-in")
            check(agy(1, "Error: network is unreachable") == .error(.offline), "agy offline is offline")
            check(agy(1, "boom") == .error(.requestFailed), "agy failing for another reason is a request failure")
            check(agy(0, "not json") == .error(.invalidResponse), "agy answering garbage is an invalid response")
            check(agy(-1, "", launchFailed: true) == .error(.requestFailed), "agy that cannot start is a request failure")
            check(agy(1, "You are not logged in. Run agy to log in.") == .needsAuth(.agyNotSignedIn), "agy asking for a login still opens sign-in")
            check(UsagePlatformAction.forState(agy(nil, "", timedOut: true)) == .refresh, "Retry on an agy timeout only refetches")
            check(AntigravityUsageProvider.interpretCLIResult(status: 1, output: "Please log in first", timedOut: false)?.state == .needsAuth(.agyNotSignedIn), "'log in' is recognised as a sign-in prompt")
            let usageWithLoginWord = #"{"windows":[{"label":"5h","usedPercent":42,"login":"me"}]}"#
            check(AntigravityUsageProvider.interpretCLIResult(status: 0, output: usageWithLoginWord, timedOut: false)?.state == .connected, "usage that parses wins over a 'login' word in the JSON")
        }

        // Antigravity cancel, no stale "updated" time after a restart.
        do {
            let coord = UsageCoordinator()
            coord.applyCapturedSnapshot(AIUsageSnapshot(platform: .claude, state: .connected))
            check(coord.lastUpdatedAt != nil, "a result sets the last-updated time")
            coord.cancelAntigravityConnect()
            check(!coord.isAgyConnectInProgress, "cancelling with no sign-in pending is harmless")
            coord.stopPeriodicRefresh()
            check(coord.lastUpdatedAt == nil, "turning the module off forgets the last-updated time (no '120m ago' on return)")
        }

        // Alert thresholds per platform (unified 75/90 default + customizable per platform)
        do {
            for platform in AIPlatform.allCases {
                check(platform.alertThresholds == (75, 90), "\(platform.rawValue) warns at 75 and turns critical at 90")
            }
            let levels: [(Double, AlertLevel)] = [(60, .normal), (74.9, .normal), (75, .warning), (89.9, .warning), (90, .critical), (100, .critical)]
            for (percent, level) in levels {
                check(AIPlatform.claude.alertLevel(forUsedPercent: percent) == level, "Claude \(percent)% is \(level.rawValue)")
                check(AIPlatform.gemini.alertLevel(forUsedPercent: percent) == level, "Gemini \(percent)% is \(level.rawValue)")
            }
            let custom = UsageAlertThresholds(warningPercent: 60, criticalPercent: 80)
            check(AIPlatform.claude.alertLevel(forUsedPercent: 65, thresholds: custom) == .warning, "custom thresholds override default")

            // Snapshot alertLevel checks both 5h and 7d windows across all platforms.
            func snap(_ platform: AIPlatform, _ primary: Double?, _ secondary: Double?, state: ProviderConnectionState = .connected) -> AIUsageSnapshot {
                AIUsageSnapshot(
                    platform: platform,
                    primaryWindow: primary.map { UsageWindow(label: "5h", usedPercent: $0) },
                    secondaryWindow: secondary.map { UsageWindow(label: "7d", usedPercent: $0) },
                    state: state
                )
            }
            check(snap(.claude, 95, 10).alertLevel == .critical, "Claude alerts on 5h window too")
            check(snap(.claude, 85, nil).alertLevel == .warning, "Claude falls back to 5h without 7d")
            check(snap(.gemini, 10, 92).alertLevel == .critical && snap(.gemini, 80, 10).alertLevel == .warning, "others judge by the higher window")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: true, platformAlerts: [.normal, .warning, .normal]) == .warning, "menu bar aggregates all connected platforms")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: true, platformAlerts: [.warning, .critical]) == .critical, "menu bar picks highest severity")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: false, platformAlerts: [.critical]) == .normal, "menu bar stays normal when usage module is off")
            check(snap(.grokBot, nil, nil).alertLevel == .normal, "no windows is normal")
            check(snap(.claude, 99, 99, state: .loading).alertLevel == .normal, "not connected is never alerting")
        }

        // Claude Code status line bridge: the 5h / 7d numbers Claude Code already has, no request.
        do {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            func file(_ limits: String, writtenAgo: TimeInterval = 30) -> Data {
                Data(#"{"rate_limits":\#(limits),"written_at":\#(Int(now.timeIntervalSince1970 - writtenAgo))}"#.utf8)
            }
            let five = #""five_hour":{"used_percentage":23.5,"resets_at":1800003600}"#
            let seven = #""seven_day":{"used_percentage":41,"resets_at":1800300000}"#
            let both = ClaudeStatusLineBridge.parse(file("{\(five),\(seven)}"), maxAge: 600, now: now)
            check(both?.state == .connected && both?.platform == .claude, "bridge: a fresh file reads as connected Claude usage")
            check(both?.primaryWindow?.usedPercent == 23.5 && both?.secondaryWindow?.usedPercent == 41, "bridge: 5h and 7d percentages (decimal and whole)")
            check(both?.primaryWindow?.resetsAt == Date(timeIntervalSince1970: 1_800_003_600), "bridge: reset times are epoch seconds")
            check(both?.updatedAt == now.addingTimeInterval(-30) && both?.sourceName == "Claude Code", "bridge: shows when Claude Code wrote it")
            check(ClaudeStatusLineBridge.parse(file("{\(five)}", writtenAgo: 601), maxAge: 600, now: now) == nil, "bridge: older than maxAge is not used")
            check(ClaudeStatusLineBridge.parse(file("{\(five)}", writtenAgo: -600), maxAge: 600, now: now) == nil, "bridge: a file from the future is not trusted")
            let reset = #""five_hour":{"used_percentage":90,"resets_at":1799999000}"#
            check(ClaudeStatusLineBridge.parse(file("{\(reset),\(seven)}"), maxAge: 600, now: now) == nil, "bridge: a window past its reset is out of date")
            let weekOnly = ClaudeStatusLineBridge.parse(file("{\(seven)}"), maxAge: 600, now: now)
            check(weekOnly?.primaryWindow == nil && weekOnly?.secondaryWindow?.usedPercent == 41, "bridge: a missing window stays empty")
            check(ClaudeStatusLineBridge.parse(file("{}"), maxAge: 600, now: now) == nil, "bridge: no windows, no numbers")
            check(ClaudeStatusLineBridge.parse(Data("not json".utf8), maxAge: 600, now: now) == nil, "bridge: garbage is ignored")
            check(ClaudeStatusLineBridge.parse(Data(#"{"rate_limits":{"five_hour":{"used_percentage":"x"}},"written_at":1800000000}"#.utf8), maxAge: 600, now: now) == nil, "bridge: a bad percentage is ignored")

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fi-bridge-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(ClaudeStatusLineBridge.fileName)
            let real = Date()
            let live = #"{"rate_limits":{"five_hour":{"used_percentage":12,"resets_at":\#(Int(real.timeIntervalSince1970) + 3600)}},"written_at":\#(Int(real.timeIntervalSince1970))}"#
            try? Data(live.utf8).write(to: url)
            let coord = UsageCoordinator(claudeBridgeURL: url)
            coord.applyBridgeIfChanged()
            check(coord.snapshot(for: .claude).state.isConnected && coord.snapshot(for: .claude).primaryWindow?.usedPercent == 12, "coordinator: new status line numbers show without a fetch")
            coord.setDisconnectedPlatforms([.claude])
            coord.applyBridgeIfChanged()
            check(coord.snapshot(for: .claude).state == .needsAuth(.manuallyDisconnected), "coordinator: a disconnected Claude ignores the status line file")
            let missing = UsageCoordinator(claudeBridgeURL: dir.appendingPathComponent("none.json"))
            missing.applyBridgeIfChanged()
            check(missing.snapshot(for: .claude).state == .loading, "coordinator: no file, nothing changes")

            // The jq-free form: the bare rate_limits object, dated by the file's modification time.
            let bare = Data(#"{\#(five),\#(seven)}"#.utf8)
            let bareRead = ClaudeStatusLineBridge.parse(bare, maxAge: 600, now: now, fileDate: now.addingTimeInterval(-20))
            check(bareRead?.state == .connected && bareRead?.primaryWindow?.usedPercent == 23.5 && bareRead?.updatedAt == now.addingTimeInterval(-20),
                  "bridge: the bare rate_limits object reads, dated by the file")
            check(ClaudeStatusLineBridge.parse(bare, maxAge: 600, now: now) == nil, "bridge: a bare object with no date is not used")
            check(ClaudeStatusLineBridge.parse(bare, maxAge: 600, now: now, fileDate: now.addingTimeInterval(-700)) == nil, "bridge: an old bare file is not used")
            check(ClaudeStatusLineBridge.parse(Data(#"{"model":{"id":"x"}}"#.utf8), maxAge: 600, now: now, fileDate: now) == nil, "bridge: unrelated JSON is not usage")

            // Setup for anyone: the helper wraps the user's own status line command.
            let wrapped = ClaudeStatusLineBridge.statusLineCommand(wrapping: "bash ~/.claude/statusline.sh")
            check(wrapped == #"sh "$HOME/Library/Application Support/Tokenisle/claude-statusline-bridge.sh" 'bash ~/.claude/statusline.sh'"#,
                  "setup: the helper runs first, the user's command follows as one quoted argument")
            check(ClaudeStatusLineBridge.statusLineCommand(wrapping: "echo 'hi'").hasSuffix(#" 'echo '\''hi'\'''"#), "setup: single quotes in the command are escaped")
            check(ClaudeStatusLineBridge.statusLineCommand(wrapping: "  ") == #"sh "$HOME/Library/Application Support/Tokenisle/claude-statusline-bridge.sh""#, "setup: no command of their own, only the helper")
            let snippet = ClaudeStatusLineBridge.statusLineSettingsSnippet(wrapping: "bash ~/.claude/statusline.sh")
            let parsedSnippet = (try? JSONSerialization.jsonObject(with: Data(("{" + snippet + "}").utf8))) as? [String: Any]
            check((parsedSnippet?["statusLine"] as? [String: Any])?["command"] as? String == wrapped, "setup: the copied snippet is valid JSON holding that command")
            check(ClaudeStatusLineBridge.commandBridges(wrapped) && ClaudeStatusLineBridge.commandBridges("bash ~/x.sh", scriptText: "... claude_rate_limits.json")
                  && !ClaudeStatusLineBridge.commandBridges("bash ~/x.sh", scriptText: "echo hi") && !ClaudeStatusLineBridge.commandBridges(nil),
                  "setup: a status line that already writes the usage file counts as set up")
            check(ClaudeStatusLineBridge.scriptPath(in: "bash ~/.claude/statusline.sh", home: "/Users/a") == "/Users/a/.claude/statusline.sh"
                  && ClaudeStatusLineBridge.scriptPath(in: #"sh "/opt/x.sh""#) == "/opt/x.sh" && ClaudeStatusLineBridge.scriptPath(in: "npx ccusage") == nil,
                  "setup: finds the script a status line command runs")
            let helper = dir.appendingPathComponent(ClaudeStatusLineBridge.helperFileName)
            try? ClaudeStatusLineBridge.installHelper(at: helper)
            let perms = (try? FileManager.default.attributesOfItem(atPath: helper.path))?[.posixPermissions] as? Int
            check(perms == 0o755 && (try? String(contentsOf: helper, encoding: .utf8))?.contains("plutil -extract rate_limits") == true,
                  "setup: the helper script is written, executable, with no jq")

            // The last good numbers survive a relaunch (within keepLastGoodFor), stale ones do not.
            let keptURL = dir.appendingPathComponent("usage_last_good.json")
            let fresh = AIUsageSnapshot(platform: .claude, primaryWindow: UsageWindow(label: "5h", usedPercent: 33, resetsAt: real.addingTimeInterval(3600)),
                                        state: .connected, updatedAt: real.addingTimeInterval(-600), sourceName: "OAuth API")
            let stale = AIUsageSnapshot(platform: .chatgpt, primaryWindow: UsageWindow(label: "5h", usedPercent: 50, resetsAt: nil),
                                        state: .connected, updatedAt: real.addingTimeInterval(-4 * 3600), sourceName: "x")
            try? JSONEncoder().encode(["claude": fresh, "chatgpt": stale]).write(to: keptURL)
            let relaunched = UsageCoordinator(claudeBridgeURL: dir.appendingPathComponent("none.json"), lastGoodURL: keptURL)
            check(relaunched.snapshot(for: .claude).primaryWindow?.usedPercent == 33 && relaunched.snapshot(for: .claude).state.isConnected,
                  "coordinator: the last good numbers show at once after a relaunch")
            check(relaunched.snapshot(for: .chatgpt).state == .loading, "coordinator: numbers older than keepLastGoodFor are not shown")
            check(UsageCoordinator(claudeBridgeURL: dir.appendingPathComponent("none.json"), lastGoodURL: dir.appendingPathComponent("missing.json")).snapshot(for: .claude).state == .loading,
                  "coordinator: no saved file, everything starts loading")
            try? Data("garbage".utf8).write(to: keptURL)
            check(UsageCoordinator(claudeBridgeURL: dir.appendingPathComponent("none.json"), lastGoodURL: keptURL).snapshot(for: .claude).state == .loading,
                  "coordinator: a damaged saved file is ignored")
            try? FileManager.default.removeItem(at: dir)
        }

        // claude.ai backup for Claude (`ClaudeWebUsageProvider`) and the remembered OAuth wait.
        do {
            let orgs = Data(#"""
            [{"uuid":"api-org","capabilities":["api"]},
             {"uuid":"pro-org","capabilities":["chat","claude_pro"]},
             {"uuid":"max-org","capabilities":["chat","claude_max"]},
             {"uuid":"plain","capabilities":["chat"]}]
            """#.utf8)
            check(ClaudeWebUsageProvider.chatOrganizationIDs(fromJSON: orgs) == ["max-org", "pro-org", "plain"],
                  "claude.ai: chat organizations ranked Max, Pro, then plain chat; API-only left out")
            check(ClaudeWebUsageProvider.chatOrganizationIDs(fromJSON: Data("<html>Just a moment</html>".utf8)).isEmpty
                  && ClaudeWebUsageProvider.chatOrganizationIDs(fromJSON: Data(#"{"error":"x"}"#.utf8)).isEmpty,
                  "claude.ai: a challenge page or an error object yields no organization")

            let usage = Data(#"{"five_hour":{"utilization":32.0,"resets_at":"2026-12-10T22:00:00Z"},"seven_day":{"utilization":18,"resets_at":null},"seven_day_opus":null}"#.utf8)
            let snap = ClaudeWebUsageProvider.parseUsage(usage)
            check(snap?.state.isConnected == true && snap?.primaryWindow?.usedPercent == 32 && snap?.secondaryWindow?.usedPercent == 18
                  && snap?.sourceName == "claude.ai" && snap?.primaryWindow?.resetsAt != nil,
                  "claude.ai: usage reads 5 h and 7 d with the claude.ai source")
            check(ClaudeWebUsageProvider.parseUsage(Data(#"{"five_hour":null,"seven_day":{"utilization":5}}"#.utf8))?.secondaryWindow?.usedPercent == 5,
                  "claude.ai: a 5 h window with no use yet still reads the 7 d one")
            check(ClaudeWebUsageProvider.parseUsage(Data(#"{"type":"error"}"#.utf8)) == nil
                  && ClaudeWebUsageProvider.parseUsage(Data("not json".utf8)) == nil,
                  "claude.ai: an answer without usage windows is not usage")

            check(ClaudeWebUsageProvider.failureState(status: 200, body: "[]") == nil, "claude.ai: 200 is no failure")
            check(ClaudeWebUsageProvider.failureState(status: 401, body: "") == .needsAuth(.claudeWebSignIn)
                  && ClaudeWebUsageProvider.failureState(status: 403, body: #" {"type":"error","error":{"type":"permission_error"}}"#) == .needsAuth(.claudeWebSignIn),
                  "claude.ai: 401, or claude.ai's own 403 error, asks for the sign-in again")
            check(ClaudeWebUsageProvider.failureState(status: 403, body: "<!DOCTYPE html><title>Just a moment...</title>") == .error(.usageUnreadable),
                  "claude.ai: a Cloudflare check page is a passing failure, not a sign-out")
            check(ClaudeWebUsageProvider.failureState(status: 429, body: "") == .error(.rateLimited(retryAfterSeconds: nil))
                  && ClaudeWebUsageProvider.failureState(status: 502, body: "") == .error(.http(status: 502)),
                  "claude.ai: 429 is a rate limit, other statuses an HTTP error")
            check(ClaudeWebUsageProvider.isSignInURL(URL(string: "https://claude.ai/login?returnTo=%2F"))
                  && ClaudeWebUsageProvider.isSignInURL(URL(string: "https://claude.ai/magic-link#abc"))
                  && !ClaudeWebUsageProvider.isSignInURL(URL(string: "https://claude.ai/new"))
                  && !ClaudeWebUsageProvider.isSignInURL(URL(string: "https://example.com/login")),
                  "claude.ai: only claude.ai's own sign-in pages count as signed out")

            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            check(UsageCoordinator.shouldAskClaudeOAuth(retryAt: nil, now: t0)
                  && !UsageCoordinator.shouldAskClaudeOAuth(retryAt: t0.addingTimeInterval(60), now: t0)
                  && UsageCoordinator.shouldAskClaudeOAuth(retryAt: t0, now: t0),
                  "claude: the OAuth endpoint is not asked before its Retry-After")

            let oauthGood = AIUsageSnapshot(platform: .claude, primaryWindow: UsageWindow(label: "5h", usedPercent: 10), state: .connected, sourceName: "OAuth API")
            let oauthLimited = AIUsageSnapshot(platform: .claude, state: .error(.rateLimited(retryAfterSeconds: 2670)), sourceName: "OAuth API")
            let oauthExpired = AIUsageSnapshot(platform: .claude, state: .needsAuth(.claudeExpired), sourceName: "OAuth API")
            let oauthMissing = AIUsageSnapshot(platform: .claude, state: .needsAuth(.claudeNotSignedIn), sourceName: "Keychain")
            check(!UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthGood, backupOn: true, webSignedOut: false),
                  "claude: numbers from Anthropic need no claude.ai read")
            check(UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthLimited, backupOn: true, webSignedOut: false)
                  && UsageCoordinator.shouldAskClaudeWeb(afterOAuth: nil, backupOn: true, webSignedOut: false),
                  "claude: a 429, or a Retry-After still running, reads claude.ai")
            check(UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthExpired, backupOn: true, webSignedOut: false)
                  && UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthMissing, backupOn: true, webSignedOut: false),
                  "claude: expired or missing Claude Code credentials read claude.ai too (seen 12:38-12:41)")
            check(!UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthLimited, backupOn: false, webSignedOut: false)
                  && !UsageCoordinator.shouldAskClaudeWeb(afterOAuth: oauthExpired, backupOn: true, webSignedOut: true),
                  "claude: no claude.ai read with the backup off or signed out")

            let suiteName = "Tokenisle.selftest.\(UUID().uuidString)"
            if let defaults = UserDefaults(suiteName: suiteName) {
                defaults.set(true, forKey: "Tokenisle.claudeWebBackup")
                defaults.set(t0.addingTimeInterval(1800), forKey: "Tokenisle.claudeOAuthRetryAt")
                let relaunched = UsageCoordinator(claudeDefaults: defaults, now: t0)
                check(relaunched.isClaudeWebBackupOn, "claude: the claude.ai backup switch survives a relaunch")
                check(relaunched.claudeOAuthRetryTime(now: t0) == t0.addingTimeInterval(1800),
                      "claude: the OAuth Retry-After survives a relaunch (no 429 right at launch)")
                defaults.set(t0.addingTimeInterval(-10), forKey: "Tokenisle.claudeOAuthRetryAt")
                check(UsageCoordinator(claudeDefaults: defaults, now: t0).claudeOAuthRetryTime(now: t0) == nil,
                      "claude: a Retry-After already past is dropped")
                defaults.set(t0.addingTimeInterval(5 * 3600), forKey: "Tokenisle.claudeOAuthRetryAt")
                check(UsageCoordinator(claudeDefaults: defaults, now: t0).claudeOAuthRetryTime(now: t0) == nil,
                      "claude: a saved wait over an hour (clock change) is dropped")
                check(!UsageCoordinator().isClaudeWebBackupOn && UsageCoordinator().claudeOAuthRetryTime() == nil,
                      "claude: without saved settings the backup is off and nothing waits")
                defaults.removePersistentDomain(forName: suiteName)
            } else {
                check(false, "claude: test defaults suite")
            }
        }
    }
}
