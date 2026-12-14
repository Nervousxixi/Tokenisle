import Foundation
import TokenisleCore

/// `SurfaceSettings` (modules, entry points, hotkeys, platform order, compatibility with older
/// files), language / localization, Settings ↔ menu bar linkage, and the module switch.
extension TokenisleTestRunner {
    static func runSettingsAndL10nTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 2d. Modules, usage-only island, card height
        do {
            let legacy = #"{"showMenuBar":true,"showDynamicIsland":true}"#.data(using: .utf8)!
            let old = try? JSONDecoder().decode(SurfaceSettings.self, from: legacy)
            check(old?.showTimerModule == true && old?.showUsageModule == false && old?.hasCompletedOnboarding == false, "older settings without showUsageModule default AI usage to opt-in off")

            let bothOff = #"{"showTimerModule":false,"showUsageModule":false}"#.data(using: .utf8)!
            let fixed = try? JSONDecoder().decode(SurfaceSettings.self, from: bothOff)
            check(fixed?.showTimerModule == true, "both modules off is repaired to timer on")
            check(SurfaceSettings(showTimerModule: false, showUsageModule: false).showUsageModule, "init never leaves both modules off")
            check(SurfaceSettings(showTimerModule: false).isUsageOnly && !SurfaceSettings().isUsageOnly, "usage-only flag")

            func snap(_ p: AIPlatform, _ pct: Double, connected: Bool = true) -> AIUsageSnapshot {
                AIUsageSnapshot(platform: p, primaryWindow: UsageWindow(label: "5h", usedPercent: pct), state: connected ? .connected : .needsAuth(.claudeNotSignedIn))
            }
            #if TOKENISLE_GROKBOT
            let top = UsageHeadline.top(from: [snap(.claude, 3), snap(.antigravity, 100), snap(.gemini, 0), snap(.grokBot, 10)])
            #else
            let top = UsageHeadline.top(from: [snap(.claude, 3), snap(.antigravity, 100), snap(.gemini, 0)])
            #endif
            check(top?.platform == .antigravity && top?.percentText == "100%" && top?.alertLevel == .critical, "headline is the platform closest to its limit")
            check(UsageHeadline.top(from: [snap(.claude, 40), snap(.antigravity, 99, connected: false)])?.platform == .claude, "disconnected platforms are ignored")
            check(UsageHeadline.top(from: [snap(.gemini, 20), snap(.claude, 20)])?.platform == .claude, "ties resolve to the earlier platform")
            check(UsageHeadline.top(from: [snap(.claude, 5, connected: false)]) == nil, "no headline when nothing is connected")

            let panelSize = CGSize(width: 440, height: 620)
            let wing = DynamicIslandGeometry.primaryRightWing(usageOnly: true)
            let usageHit = DynamicIslandGeometry.activeHitRectInPanel(
                visualState: .collapsed, slotMode: .centerPrimary, panelSize: panelSize,
                collapsedSize: CGSize(width: DynamicIslandGeometry.primaryLeftWing + 59 + wing, height: DynamicIslandGeometry.primaryPillHeight), primaryRightWing: wing
            )
            let expectedLeft = 220 - (59 * 0.5 + DynamicIslandGeometry.primaryLeftWing) - DynamicIslandGeometry.collapsedHitMargin
            let expectedRight = 220 + (59 * 0.5 + wing) + DynamicIslandGeometry.collapsedHitMargin
            check(abs(usageHit.minX - expectedLeft) < 0.01 && abs(usageHit.maxX - expectedRight) < 0.01, "usage-only pill grows to the right only")

            let short = DynamicIslandGeometry.activeHitRectInPanel(visualState: .expanded, slotMode: .centerPrimary, panelSize: panelSize, expandedHeight: 260)
            check(abs(short.height - 260) < 0.01 && abs(short.maxY - 618) < 0.01, "expanded hit area follows the measured card height")
            check(DynamicIslandGeometry.clampedExpandedHeight(40) == 180 && DynamicIslandGeometry.clampedExpandedHeight(900) == 720, "card height is clamped to the canvas")
            check(DynamicIslandGeometry.clampedExpandedHeight(680) == 680, "a 5–6 platform dashboard (680pt) is no longer clipped")
            check(DynamicIslandGeometry.expandedCardHeightRange == 180...720 && DynamicIslandGeometry.fixedCanvasSize == CGSize(width: 520, height: 780), "expanded height range and canvas size")
            check(DynamicIslandGeometry.splitCardTopInset + DynamicIslandGeometry.expandedCardHeightRange.upperBound <= DynamicIslandGeometry.fixedCanvasSize.height, "the tallest card fits the canvas even when dropped below a system island")
        }

        // 2d-2. Manually disconnected platforms
        do {
            let defaults = SurfaceSettings()
            check(defaults.disconnectedPlatforms.isEmpty && AIPlatform.allCases.allSatisfy({ !defaults.isPlatformDisconnected($0) }), "no platform is disconnected by default")

            var s = SurfaceSettings()
            s.setPlatformDisconnected(true, for: .claude)
            check(s.isPlatformDisconnected(.claude) && s.disconnectedPlatforms == ["claude"], "disconnecting a platform records its raw value")
            check(!s.isPlatformDisconnected(.chatgpt) && s.isPlatformEnabled(.claude) && s.enabledOrderedPlatforms == AIPlatform.allCases, "a disconnected platform stays enabled and visible; others are untouched")
            s.setPlatformDisconnected(true, for: .claude)
            check(s.disconnectedPlatforms == ["claude"], "disconnecting twice is harmless")
            s.setPlatformDisconnected(true, for: .chatgpt)
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(s))
            check(round?.disconnectedPlatforms == ["claude", "chatgpt"] && round == s, "disconnectedPlatforms survives save and load")
            s.setPlatformDisconnected(false, for: .claude)
            s.setPlatformDisconnected(false, for: .chatgpt)
            check(s.disconnectedPlatforms.isEmpty && s == SurfaceSettings(), "reconnecting toggles cleanly back to the defaults")
            s.setPlatformDisconnected(false, for: .antigravity)
            check(s.disconnectedPlatforms.isEmpty, "reconnecting a platform that was never disconnected is harmless")

            let legacy = #"{"showMenuBar":true}"#
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: Data(legacy.utf8)))?.disconnectedPlatforms.isEmpty == true, "older settings without disconnectedPlatforms disconnect nothing")
            let wrongType = #"{"disconnectedPlatforms":"claude","language":"english"}"#
            let lenient = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(wrongType.utf8))
            check(lenient?.disconnectedPlatforms.isEmpty == true && lenient?.language == .english, "a malformed disconnectedPlatforms falls back to none, other settings kept")
            let mixed = #"{"disconnectedPlatforms":["grokBot","antigravity"]}"#
            let mixedDecoded = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(mixed.utf8))
            check(mixedDecoded?.isPlatformDisconnected(.antigravity) == true && mixedDecoded?.disconnectedPlatforms.contains("grokBot") == true, "a raw value this build may not know is preserved for the other build")
        }

        // 2f. Entry points
        do {
            var none = SurfaceSettings()
            none.showMenuBar = false; none.showDynamicIsland = false; none.showFloatingHUD = false
            check(none.normalizedModules.showMenuBar, "all entry points off keeps the menu bar")
            var islandOnly = SurfaceSettings()
            islandOnly.showMenuBar = false; islandOnly.showFloatingHUD = false
            check(islandOnly.normalizedModules == islandOnly, "a single entry point is left alone")
        }

        // 2g. Hotkey bindings
        do {
            check(HotkeyBinding.defaultToggleTimer.displayString == "⌃⌥P" && HotkeyBinding.defaultToggleIsland.displayString == "⌃⌥L", "default hotkeys read as ⌃⌥P / ⌃⌥L")
            check(!HotkeyBinding(keyCode: 35, modifiers: 0).isUsable && !HotkeyBinding(keyCode: 35, modifiers: HotkeyBinding.shiftBit).isUsable, "a bare or shift-only key is refused")
            check(HotkeyBinding(keyCode: 49, modifiers: HotkeyBinding.commandBit | HotkeyBinding.shiftBit).displayString == "⇧⌘Space", "modifier order follows macOS")
            let legacy = #"{"showMenuBar":true}"#.data(using: .utf8)!
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: legacy))?.hotkeyToggleTimer == .defaultToggleTimer, "older settings get the default hotkeys")
            var custom = SurfaceSettings()
            custom.hotkeyToggleTimer = HotkeyBinding(keyCode: 1, modifiers: HotkeyBinding.commandBit | HotkeyBinding.optionBit)
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(custom))
            check(round?.hotkeyToggleTimer.displayString == "⌥⌘S", "a custom hotkey survives save and load")
        }

        // 2h. Platform order
        do {
            check(SurfaceSettings().orderedPlatforms == AIPlatform.allCases, "default platform order")
            var s = SurfaceSettings()
            #if TOKENISLE_GROKBOT
            s.platformOrder = [.grokBot, .claude, .grokBot]
            check(s.orderedPlatforms == [.grokBot, .claude, .antigravity, .gemini, .chatgpt, .muse], "a partial or repeated order is completed, never loses a platform")
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(s))
            check(round?.orderedPlatforms.first == .grokBot, "platform order survives save and load")
            #else
            s.platformOrder = [.gemini, .claude, .gemini]
            check(s.orderedPlatforms == [.gemini, .claude, .antigravity, .chatgpt, .muse], "a partial or repeated order is completed, never loses a platform")
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(s))
            check(round?.orderedPlatforms.first == .gemini, "platform order survives save and load")
            #endif
        }

        // 2i. Optional Grok Bot build flag (`TOKENISLE_GROKBOT`): platform list and saved settings
        do {
            let rawValues = AIPlatform.allCases.map(\.rawValue)
            #if TOKENISLE_GROKBOT
            check(AIPlatform.isGrokBotBuild && AIPlatform.allCases.count == 6 && rawValues.last == "grokBot", "flag on: six platforms, Grok Bot last by default")
            #else
            check(!AIPlatform.isGrokBotBuild && AIPlatform.allCases.count == 5 && !rawValues.contains("grokBot"), "flag off: five platforms, no Grok Bot")
            check(AIPlatform(rawValue: "grokBot") == nil, "flag off: the grokBot raw value is unknown")
            #endif
            check(Array(rawValues.prefix(5)) == ["claude", "antigravity", "gemini", "chatgpt", "muse"], "ChatGPT comes right after Gemini, then Muse, before the optional Grok Bot")
            check(SurfaceSettings().orderedPlatforms.count == AIPlatform.allCases.count, "default order lists exactly the platforms in this build")

            // A settings file written by a build with the flag on, read by either build.
            let saved = #"{"language":"english","showTimerModule":false,"showUsageModule":true,"hasCompletedOnboarding":true,"platformOrder":["grokBot","gemini","claude"]}"#
            let decoded = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(saved.utf8))
            check(decoded != nil, "a saved order containing grokBot always decodes")
            check(decoded?.language == .english && decoded?.isUsageOnly == true && decoded?.hasCompletedOnboarding == true, "the rest of the settings survive a saved order containing grokBot")
            #if TOKENISLE_GROKBOT
            check(decoded?.platformOrder == [.grokBot, .gemini, .claude] && decoded?.orderedPlatforms == [.grokBot, .gemini, .claude, .antigravity, .chatgpt, .muse], "flag on: the saved grokBot position is kept")
            #else
            check(decoded?.platformOrder == [.gemini, .claude] && decoded?.orderedPlatforms == [.gemini, .claude, .antigravity, .chatgpt, .muse], "flag off: grokBot is skipped, the other platforms keep their order")
            let resaved = decoded.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            check(!resaved.isEmpty && !resaved.contains("grokBot"), "flag off: saving again drops grokBot from the order")
            #endif

            // The two Grok Bot translations exist only in builds with the flag (no Grok text in a default binary).
            #if TOKENISLE_GROKBOT
            check(L10nCatalog.translate("Authorize Grok Bot", to: .french) == "Autoriser Grok Bot", "flag on: Grok Bot strings translated")
            #else
            check(!L10nCatalog.entries.keys.contains { $0.contains("Grok") }, "flag off: no Grok Bot strings in the catalog")
            #endif
            check(L10nCatalog.translate("Appearance", to: .french) == "Apparence", "catalog: ordinary entries still translate")
        }

        // 2j. Per-platform enable / disable switches
        do {
            let defaults = SurfaceSettings()
            check(defaults.disabledPlatforms.isEmpty, "no platform is disabled by default")
            check(defaults.enabledOrderedPlatforms == AIPlatform.allCases && AIPlatform.allCases.allSatisfy({ defaults.isPlatformEnabled($0) }), "every platform is enabled by default")
            check(AIPlatform.allCases.allSatisfy({ defaults.canDisablePlatform($0) }), "with several platforms on, any of them can be switched off")

            var s = SurfaceSettings()
            s.platformOrder = [.gemini, .claude]
            let fullOrder = s.orderedPlatforms
            s.setPlatformEnabled(false, for: .gemini)
            check(!s.isPlatformEnabled(.gemini) && s.disabledPlatforms == ["gemini"], "switching a platform off records its raw value")
            check(!s.enabledOrderedPlatforms.contains(.gemini) && s.enabledOrderedPlatforms == fullOrder.filter({ $0 != .gemini }), "a disabled platform is hidden from enabledOrderedPlatforms")
            check(s.orderedPlatforms == fullOrder, "a disabled platform keeps its place in orderedPlatforms")
            check(!s.canDisablePlatform(.gemini), "an already disabled platform cannot be disabled again")
            s.setPlatformEnabled(true, for: .gemini)
            check(s.disabledPlatforms.isEmpty && s.enabledOrderedPlatforms == fullOrder, "switching it back on restores it in place")

            // The last enabled platform cannot be switched off.
            var last = SurfaceSettings()
            for p in AIPlatform.allCases { last.setPlatformEnabled(false, for: p) }
            check(last.enabledOrderedPlatforms.count == 1, "switching every platform off leaves exactly one enabled")
            if let remaining = last.enabledOrderedPlatforms.first {
                check(!last.canDisablePlatform(remaining), "canDisablePlatform is false for the last enabled platform")
                last.setPlatformEnabled(false, for: remaining)
                check(last.isPlatformEnabled(remaining) && last.enabledOrderedPlatforms.count == 1, "disabling the last enabled platform is blocked")
            }

            // Save and load.
            var saved = SurfaceSettings()
            saved.setPlatformEnabled(false, for: .antigravity)
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(saved))
            check(round?.disabledPlatforms == ["antigravity"] && round?.isPlatformEnabled(.antigravity) == false, "disabledPlatforms survives save and load")
            check(round == saved, "a settings value with a disabled platform round-trips unchanged")

            let legacy = #"{"showMenuBar":true}"#
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: Data(legacy.utf8)))?.disabledPlatforms.isEmpty == true, "older settings without disabledPlatforms enable every platform")
            let wrongType = #"{"disabledPlatforms":5}"#
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: Data(wrongType.utf8)))?.disabledPlatforms.isEmpty == true, "a malformed disabledPlatforms falls back to none disabled")

            // Every platform of either build disabled in the file: recovered, not an empty app.
            let allDisabled = #"{"showUsageModule":true,"disabledPlatforms":["claude","antigravity","gemini","chatgpt","muse","grokBot"]}"#
            let recovered = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(allDisabled.utf8))
            check(recovered != nil && recovered?.showUsageModule == true, "an all-disabled file still decodes with its other settings")
            check(recovered?.disabledPlatforms.isEmpty == true && recovered?.enabledOrderedPlatforms == AIPlatform.allCases, "an all-disabled file is recovered to every platform enabled")

            // A raw value this build may not know (grokBot without the flag) is kept and harmless.
            let mixed = #"{"disabledPlatforms":["grokBot","gemini"]}"#
            let mixedDecoded = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(mixed.utf8))
            check(mixedDecoded?.enabledOrderedPlatforms == [.claude, .antigravity, .chatgpt, .muse], "a file disabling grokBot and gemini reads the same in both builds")
            check(mixedDecoded?.disabledPlatforms.contains("grokBot") == true, "an unknown disabled raw value is preserved for the other build")

            var forced = SurfaceSettings()
            forced.disabledPlatforms = Set(AIPlatform.allCases.map(\.rawValue))
            check(forced.enabledOrderedPlatforms.isEmpty && forced.normalizedModules.disabledPlatforms.isEmpty, "normalizedModules never leaves every platform disabled")
            var one = SurfaceSettings()
            one.setPlatformEnabled(false, for: .claude)
            check(one.normalizedModules == one, "a valid disabled set is left alone by normalizedModules")

            check(L10n.t("已隐藏（不刷新配额）", "Hidden (not polling)", language: .zhHant) == "已隱藏（不刷新配額）", "hidden platform status in Traditional Chinese")
            check(L10n.t("已隐藏（不刷新配额）", "Hidden (not polling)", language: .zhHans) == "已隐藏（不刷新配额）" && L10n.t("已隐藏（不刷新配额）", "Hidden (not polling)", language: .english) == "Hidden (not polling)", "hidden platform status in Simplified Chinese and English")
        }

        // 9. Language
        do {
            check(!AppLanguage.prefersEnglish(preferredLanguages: ["zh-Hans-CN", "en-US"]), "Chinese first language reads in Chinese")
            check(!AppLanguage.prefersEnglish(preferredLanguages: ["ZH-TW"]), "locale match ignores case")
            check(AppLanguage.prefersEnglish(preferredLanguages: ["en-CA", "zh-Hans-CN"]), "only the first preferred language counts")
            check(AppLanguage.prefersEnglish(preferredLanguages: ["de-DE"]), "any unsupported language falls back to English")
            check(AppLanguage.prefersEnglish(preferredLanguages: []), "no preferred language falls back to English")

            check(!AppLanguage.zhHans.effectiveIsEnglish && AppLanguage.english.effectiveIsEnglish, "fixed languages ignore the system")
            check(AppLanguage.system.effectiveIsEnglish == AppLanguage.prefersEnglish(preferredLanguages: Locale.preferredLanguages), "system language follows macOS")
            check(AppLanguage.allCases == [.system, .zhHans, .zhHant, .english, .japanese, .french, .spanish, .korean], "language picker order includes all 7 languages")
            check(AppLanguage.resolved(preferredLanguages: ["zh-Hant-TW"]) == .zhHant && AppLanguage.resolved(preferredLanguages: ["zh-HK"]) == .zhHant, "Traditional Chinese locales resolve to zhHant")
            check(L10n.toTraditionalChinese("灵动岛设置与菜单栏") == "動態島設定與選單列", "Traditional Chinese terminology mapping")
            check(L10n.toTraditionalChinese("专注岛设置") == "專注島設定", "Traditional Chinese Tokenisle name")
            check(L10n.toTraditionalChinese("Token 账本") == "Token 帳本", "zh-Hant: ledger title uses 帳, not 賬")
            check(L10n.toTraditionalChinese("缓存命中") == "快取命中" && L10n.toTraditionalChinese("实时速度") == "即時速度", "zh-Hant: Token Ledger cache / live-speed wording")
            check(L10n.toTraditionalChinese("日志里的模型") == "日誌裡的模型" && L10n.toTraditionalChinese("想从哪里打开？") == "想從哪裡打開？", "zh-Hant: locative 里 becomes 裡")
            check(L10n.toTraditionalChinese("暂无配额数据") == "暫無配額資料" && L10n.toTraditionalChinese("菜单栏图标") == "選單列圖示", "zh-Hant: 資料 / 圖示 wording")
            check(L10nCatalog.translate("Refresh all AI usage", to: .japanese) != nil, "catalog: usage grid refresh tooltip translated")
            check(StudyTag.presetColorName(for: "#3B82F6", language: .zhHant) == "藍色" && StudyTag.presetColorName(for: "#3B82F6", language: .french) == "Bleu", "tag color names in all languages")
            check(StudyTag.presetColorName(for: "#3B82F6", english: false) == "蓝色", "tag color names: zh/en API unchanged")
            check(AppLanguage.system.displayName(english: true) == "System" && AppLanguage.system.displayName(english: false) == "跟随系统", "system option is localized")
            check(AppLanguage.zhHans.displayName(english: true) == "简体中文" && AppLanguage.english.displayName(english: false) == "English", "fixed languages are written in their own language")

            check(L10n.t("开始", "Start", english: false) == "开始" && L10n.t("开始", "Start", english: true) == "Start", "L10n picks the matching string")

            check(SurfaceSettings().language == .system, "language defaults to system")
            let legacy = #"{"showMenuBar":true}"#.data(using: .utf8)!
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: legacy))?.language == .system, "older settings default language to system")
            var custom = SurfaceSettings()
            custom.language = .english
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(custom))
            check(round?.language == .english, "language survives save and load")
            check(SurfaceSettings(language: .zhHans).language == .zhHans, "language can be set at init")

            check(TimerMode.pomodoro.displayName(english: true) == "Pomodoro" && PomodoroPhase.shortBreak.displayName(english: false) == "短休息", "model names are bilingual")
            check(HistoryRange.allCases == [.today, .last7Days, .all], "history range order")
            check(HistoryRange.today.displayName(english: false) == "今日" && HistoryRange.today.displayName(english: true) == "Today", "history range: today")
            check(HistoryRange.last7Days.displayName(english: false) == "近 7 天" && HistoryRange.last7Days.displayName(english: true) == "7 Days", "history range: 7 days")
            check(HistoryRange.all.displayName(english: false) == "全部" && HistoryRange.all.displayName(english: true) == "All", "history range: all")
        }

        // 24. Settings, headline order, hotkeys, displays
        do {
            let allOff = #"{"showMenuBar": false, "showDynamicIsland": false, "showFloatingHUD": false}"#
            let decoded = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(allOff.utf8))
            check(decoded?.showMenuBar == true, "decoding never leaves every entry point off")
            let oneOn = #"{"showMenuBar": false, "showDynamicIsland": false, "showFloatingHUD": true}"#
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: Data(oneOn.utf8)))?.showMenuBar == false, "a valid entry choice is kept")

            func snap(_ p: AIPlatform, _ pct: Double) -> AIUsageSnapshot {
                AIUsageSnapshot(platform: p, primaryWindow: UsageWindow(label: "5h", usedPercent: pct), state: .connected)
            }
            #if TOKENISLE_GROKBOT
            let userOrder: [AIPlatform] = [.gemini, .claude, .antigravity, .grokBot]
            #else
            let userOrder: [AIPlatform] = [.gemini, .claude, .antigravity]
            #endif
            check(UsageHeadline.top(from: [snap(.claude, 20), snap(.gemini, 20)], order: userOrder)?.platform == .gemini, "ties follow the user's platform order")
            check(UsageHeadline.top(from: [snap(.claude, 20), snap(.gemini, 30)], order: [.claude, .gemini])?.platform == .gemini, "higher usage still wins over order")

            let p = HotkeyBinding.registrationPlan(enabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleTimer)
            check(p.register.count == 1 && p.duplicates == [.toggleIsland], "two identical shortcuts: the second is reported as a duplicate")
            let q = HotkeyBinding.registrationPlan(enabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            check(q.register.map { $0.0 } == [.toggleTimer, .toggleIsland] && q.duplicates.isEmpty, "distinct shortcuts both register")
            check(HotkeyBinding.registrationPlan(enabled: false, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland).register.isEmpty, "disabled hotkeys register nothing")
            check(!HotkeyProblem.unavailable.text(english: true).isEmpty && HotkeyProblem.duplicate.text(english: false).contains("相同"), "hotkey problems have text")

            check(EdgeSnapGeometry.dockScreenIndex(savedID: "EXT", screenIDs: ["BUILTIN", "EXT"]) == 1, "a HUD docked on the external display stays there")
            check(EdgeSnapGeometry.dockScreenIndex(savedID: "EXT", screenIDs: ["BUILTIN"]) == nil, "falls back when that display is unplugged")
            check(EdgeSnapGeometry.dockScreenIndex(savedID: nil, screenIDs: ["BUILTIN", "EXT"]) == nil, "an old hud_state.json without a display keeps the old behaviour")

            // Built-in below an external primary display that is 1440 high: its top is at Quartz y 1440.
            let builtInFrame = CGRect(x: 0, y: -982, width: 1512, height: 982)
            let top = SystemMediaMonitor.quartzTopY(ofScreenFrame: builtInFrame, primaryScreenHeight: 1440)
            check(top == 1440, "Quartz top of a screen below the primary display")
            check(SystemMediaMonitor.isFullscreenTitlebarOverlay(windowY: 1440 + 40, width: 1512, height: 52, screenTopY: top, screenWidth: 1512), "title bar overlay is found on an offset built-in display")
            check(!SystemMediaMonitor.isFullscreenTitlebarOverlay(windowY: 40, width: 1512, height: 52, screenTopY: top, screenWidth: 1512), "a bar at the primary display's top is not the built-in one's")
            check(SystemMediaMonitor.isFullscreenTitlebarOverlay(windowY: 40, width: 1512, height: 52, screenTopY: 0, screenWidth: 1512), "single display behaves as before")
        }

        // 25. Legacy notch cards, menu bar alert gating, UI localization, HUD dynamic height, Gemini DOM & Settings linkage
        do {
            func hasCJK(_ s: String) -> Bool {
                s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            }

            // Legacy notch card top clearance & header wrapping
            check(DynamicIslandGeometry.legacyNotchTopClearance(safeAreaTop: 0) == 32, "legacy notch top clearance floors at 32pt")
            check(DynamicIslandGeometry.legacyNotchTopClearance(safeAreaTop: 38) == 38, "legacy notch top clearance follows taller hardware notch")
            check(DynamicIslandGeometry.cardHeaderWrapsCutout(slotMode: .centerPrimary, presentationStyle: .floatingPill), "floating pill center cards wrap the OLED camera cutout")
            check(!DynamicIslandGeometry.cardHeaderWrapsCutout(slotMode: .centerPrimary, presentationStyle: .legacyNotch), "classic notch cards drop header below the notch instead of splitting horizontally")
            check(!DynamicIslandGeometry.cardHeaderWrapsCutout(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill), "split floating pill cards do not reserve center cutout width")

            let pillCompact = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true, presentationStyle: .floatingPill, safeAreaTop: 38)
            let notchCompact = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true, presentationStyle: .legacyNotch, safeAreaTop: 38)
            check(pillCompact.height == 150 && notchCompact.height == 188, "legacy notch compact card adds safeAreaTop clearance")

            let pillCompletion = DynamicIslandGeometry.completionCardSize(presentationStyle: .floatingPill, safeAreaTop: 38)
            let notchCompletion = DynamicIslandGeometry.completionCardSize(presentationStyle: .legacyNotch, safeAreaTop: 38)
            check(pillCompletion.height == 132 && notchCompletion.height == 170, "legacy notch completion card adds safeAreaTop clearance")

            let panelSize = CGSize(width: 440, height: 620)
            let notchAlertHit = DynamicIslandGeometry.activeHitRectInPanel(
                presentationStyle: .legacyNotch,
                visualState: .completionAlert,
                slotMode: .centerPrimary,
                panelSize: panelSize,
                completionSize: notchCompletion
            )
            check(abs(notchAlertHit.height - 170) < 0.01 && abs(notchAlertHit.maxY - 620) < 0.01, "legacy notch completion hit rect matches taller card flush at top")

            // Menu bar alert dot gated by usage module
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: true, claudeAlert: .warning) == .warning, "menu bar shows warning dot when AI usage is on")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: true, claudeAlert: .critical) == .critical, "menu bar shows critical dot when AI usage is on")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: false, claudeAlert: .critical) == .normal, "menu bar hides alert dot when AI usage is off")
            check(AlertLevel.effectiveMenuBarAlert(showUsageModule: false, claudeAlert: .warning) == .normal, "menu bar hides warning dot when AI usage is off")

            // HotkeyRecorderButton prompts bilingual & no CJK in English
            let recZh = HotkeyBinding.recorderPrompt(rejected: false, english: false)
            let recEn = HotkeyBinding.recorderPrompt(rejected: false, english: true)
            let rejZh = HotkeyBinding.recorderPrompt(rejected: true, english: false)
            let rejEn = HotkeyBinding.recorderPrompt(rejected: true, english: true)
            check(!recZh.isEmpty && hasCJK(recZh), "hotkey recorder prompt has Chinese copy")
            check(!recEn.isEmpty && !hasCJK(recEn), "hotkey recorder prompt in English has no CJK")
            check(!rejZh.isEmpty && hasCJK(rejZh), "hotkey rejected prompt has Chinese copy")
            check(!rejEn.isEmpty && !hasCJK(rejEn), "hotkey rejected prompt in English has no CJK")

            // Floating HUD dynamic height clamping
            check(EdgeSnapGeometry.clampedExpandedHUDSize(measuredHeight: 312.2) == CGSize(width: 356, height: 313), "floating HUD height rounds up to measured content")
            check(EdgeSnapGeometry.clampedExpandedHUDSize(measuredHeight: 80) == CGSize(width: 356, height: 200), "floating HUD height clamps minimum")
            check(EdgeSnapGeometry.clampedExpandedHUDSize(measuredHeight: 900) == CGSize(width: 356, height: 600), "floating HUD height clamps maximum")
            check(EdgeSnapGeometry.clampedExpandedHUDSize(measuredHeight: .nan) == CGSize(width: 356, height: 540), "floating HUD height falls back safely on NaN")

            // Gemini DOM sign-in page detection (EN + ZH)
            check(GeminiUsageProvider.isSignInPageText("Sign in to continue to Gemini"), "detects English Google sign-in page")
            check(GeminiUsageProvider.isSignInPageText("使用您的 Google 账号登录"), "detects Simplified Chinese Google sign-in page")
            check(GeminiUsageProvider.isSignInPageText("請登入 Google 帳戶"), "detects Traditional Chinese Google sign-in page")
            check(!GeminiUsageProvider.isSignInPageText("Sign in · Usage 42%"), "does not misclassify a usage page containing percentages as sign-in")

            // Settings & Menu Bar linkage conditions
            var settings = SurfaceSettings(showUsageModule: true)
            check(settings.islandSlotControlEnabled(detectedStyle: .floatingPill) && settings.hideIslandWhenIdleControlEnabled && settings.completionCardControlEnabled && settings.completionPreviewEnabled, "settings with usage on enable island controls")
            check(settings.menuBarShowsUsageRefresh && settings.menuBarShowsIslandPosition(detectedStyle: .floatingPill), "settings with usage on show both menu bar items")
            check(!SurfaceSettings().menuBarShowsUsageRefresh, "opt-in default hides menu bar usage refresh until enabled")

            settings.hardwareStyleOverride = .legacyNotch
            check(!settings.islandSlotControlEnabled(detectedStyle: .floatingPill) && !settings.menuBarShowsIslandPosition(detectedStyle: .floatingPill), "classic notch disables slot picker and hides menu bar position submenu")

            // "Detect display hardware" on a notched MacBook is the classic notch too.
            settings.hardwareStyleOverride = .automatic
            check(!settings.islandSlotControlEnabled(detectedStyle: .legacyNotch), "automatic on a notched display disables the slot picker")
            check(!settings.menuBarShowsIslandPosition(detectedStyle: .legacyNotch), "automatic on a notched display hides the menu bar position submenu")
            check(settings.effectivePresentationStyle(detectedStyle: .legacyNotch) == .legacyNotch, "automatic resolves to the detected classic notch")
            check(settings.effectivePresentationStyle(detectedStyle: .floatingPill) == .floatingPill, "automatic resolves to the detected floating pill")
            settings.hardwareStyleOverride = .dynamicIslandOLED
            check(settings.islandSlotControlEnabled(detectedStyle: .legacyNotch) && settings.menuBarShowsIslandPosition(detectedStyle: .legacyNotch), "manual OLED style on a notched display keeps slot controls")
            check(settings.effectivePresentationStyle(detectedStyle: .legacyNotch) == .floatingPill, "manual OLED style wins over detection")
            settings.hardwareStyleOverride = .legacyNotch
            check(settings.effectivePresentationStyle(detectedStyle: .floatingPill) == .legacyNotch, "manual classic notch wins over detection")
            for override in HardwareStyleOverride.allCases {
                for detected in [IslandPresentationStyle.floatingPill, .legacyNotch] {
                    let geoStyle = override.resolved(detected: detected)
                    var s = SurfaceSettings()
                    s.hardwareStyleOverride = override
                    check(s.effectivePresentationStyle(detectedStyle: detected) == geoStyle, "settings and geometry agree on style for \(override.rawValue)/\(detected.rawValue)")
                }
            }
            // Same resolution as the geometry the island panel itself uses.
            let notchedForSettings = DynamicIslandGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                safeAreaTop: 32,
                auxLeftRect: CGRect(x: 0, y: 950, width: 660, height: 32),
                auxRightRect: CGRect(x: 852, y: 950, width: 660, height: 32)
            )
            check(notchedForSettings.presentationStyle == .legacyNotch, "a wide cutout is detected as classic notch")
            settings.hardwareStyleOverride = .automatic
            check(!settings.islandSlotControlEnabled(detectedStyle: notchedForSettings.presentationStyle), "slot picker greys out from the detected notched geometry")
            check(notchedForSettings.effectivePresentationStyle(override: .automatic) == settings.effectivePresentationStyle(detectedStyle: notchedForSettings.presentationStyle), "island panel and settings resolve the same style")

            settings.hardwareStyleOverride = .automatic
            settings.showTimerModule = false
            check(!settings.hideIslandWhenIdleControlEnabled && !settings.completionCardControlEnabled && !settings.completionPreviewEnabled, "turning off timer disables hide-when-idle and completion card controls")

            settings.showTimerModule = true
            settings.showUsageModule = false
            check(!settings.menuBarShowsUsageRefresh, "turning off AI usage hides menu bar refresh item")

            settings.showDynamicIsland = false
            check(!settings.islandSlotControlEnabled(detectedStyle: .floatingPill) && !settings.hideIslandWhenIdleControlEnabled && !settings.completionCardControlEnabled && !settings.completionPreviewEnabled && !settings.menuBarShowsIslandPosition(detectedStyle: .floatingPill), "turning off island disables all island-dependent controls")

            // Bilingual preset tag color names for accessibility & tooltips
            for hex in StudyTag.presetColorHexes {
                let zh = StudyTag.presetColorName(for: hex, english: false)
                let en = StudyTag.presetColorName(for: hex, english: true)
                check(!zh.isEmpty && zh != hex && hasCJK(zh), "preset color \(hex) has Chinese name")
                check(!en.isEmpty && en != hex && !hasCJK(en), "preset color \(hex) has English name without CJK")
            }
        }

        // Switching modules goes through one value, never "both off".
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let manager = ThemeManager(paths: PersistencePaths(baseDirectory: dir))
            manager.surfaces = manager.surfaces.withModules(timer: true, usage: false)
            check(manager.surfaces.showTimerModule && !manager.surfaces.showUsageModule, "timer only is kept")
            manager.surfaces = manager.surfaces.withModules(timer: false, usage: true)
            check(!manager.surfaces.showTimerModule && manager.surfaces.showUsageModule, "onboarding: timer only → usage only really ends usage only")
            manager.surfaces = manager.surfaces.withModules(timer: true, usage: false)
            manager.surfaces = manager.surfaces.settingTimerModule(false)
            check(!manager.surfaces.showTimerModule && manager.surfaces.showUsageModule, "settings: turning the timer off from timer only switches to usage only")
            manager.surfaces = manager.surfaces.settingUsageModule(false)
            check(manager.surfaces.showTimerModule && !manager.surfaces.showUsageModule, "settings: turning usage off from usage only switches to timer only")
            manager.surfaces = manager.surfaces.settingUsageModule(true)
            check(manager.surfaces.showTimerModule && manager.surfaces.showUsageModule, "turning a module on keeps the other one")
            manager.surfaces = manager.surfaces.withModules(timer: false, usage: false)
            check(manager.surfaces.showTimerModule, "both off is still repaired to the timer")
            let reloaded = ThemeManager(paths: PersistencePaths(baseDirectory: dir))
            check(reloaded.surfaces.showTimerModule && !reloaded.surfaces.showUsageModule, "the switched modules are saved")
        }

        // Light-mode WCAG AA contrast with preserved hue, loading button state, hotkey signature.
        do {
            func hasCJK(_ s: String) -> Bool {
                s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
            }
            func hueDelta(_ a: RGBAColor, _ b: RGBAColor) -> Double {
                let raw = abs(a.hueDegrees - b.hueDegrees)
                return min(raw, 360 - raw)
            }

            let white = RGBAColor(hex: "#FFFFFF")
            let black = RGBAColor(hex: "#000000")
            let ice = PaletteConfig.defaultLight.surfaceTint
            check(abs(white.contrastRatio(with: black) - 21.0) < 0.01, "WCAG contrast ratio black/white is 21:1")
            check(abs(ice.contrastRatio(with: ice) - 1.0) < 0.001, "WCAG contrast ratio of a color with itself is 1:1")
            check(abs(ice.contrastRatio(with: white) - white.contrastRatio(with: ice)) < 1e-9, "contrast ratio is symmetric")

            // Confirm the unadjusted light colors failed WCAG AA on the default ice-blue glass.
            check(PaletteConfig.defaultLight.glow.contrastRatio(with: ice) < 4.5, "raw sky blue #38BDF8 fails WCAG AA on ice-blue background")
            check(PaletteConfig.usageWarningColor.contrastRatio(with: ice) < 4.5, "raw bright yellow #FBBF24 fails WCAG AA on ice-blue background")
            check(PaletteConfig.usageCriticalColor.contrastRatio(with: ice) < 4.5, "raw bright red #F87171 fails WCAG AA on ice-blue background")
            check(PaletteConfig.usageRetryColor.contrastRatio(with: ice) < 4.5, "raw orange #FF9500 fails WCAG AA on ice-blue background")

            // Light mode: darkened to >= 4.5:1 on both ice-blue and white, exact same hue, not crushed to black.
            let lightPalette = PaletteConfig.defaultLight
            let cases: [(AlertLevel, RGBAColor, String)] = [
                (.normal, lightPalette.glow, "normal sky blue"),
                (.warning, PaletteConfig.usageWarningColor, "warning yellow"),
                (.critical, PaletteConfig.usageCriticalColor, "critical red")
            ]
            for (level, base, label) in cases {
                let lightColor = lightPalette.usageListTextColor(for: level, isDark: false)
                check(lightColor.contrastRatio(with: ice) >= 4.5, "light mode \(label) meets WCAG AA (>= 4.5:1) on ice-blue glass")
                check(lightColor.contrastRatio(with: white) >= 4.5, "light mode \(label) meets WCAG AA (>= 4.5:1) on white")
                check(hueDelta(lightColor, base) < 0.05, "light mode \(label) preserves exact hue")
                check(lightColor.relativeLuminance > 0.05, "light mode \(label) stays richly colored rather than crushed to black")
            }

            // Light mode action buttons (Connect / Retry): >= 4.5:1 even inside the tinted capsule.
            for (isError, base, label) in [(false, lightPalette.glow, "Connect"), (true, PaletteConfig.usageRetryColor, "Retry")] {
                let actionColor = lightPalette.usageListActionColor(isError: isError, isDark: false)
                let pillBg = actionColor.blended(alpha: PaletteConfig.lightActionPillOpacity, over: ice)
                check(actionColor.contrastRatio(with: pillBg) >= 4.5, "light mode \(label) button text meets WCAG AA inside tinted capsule")
                check(actionColor.contrastRatio(with: ice) >= 4.5, "light mode \(label) button text meets WCAG AA on ice-blue glass")
                check(hueDelta(actionColor, base) < 0.05, "light mode \(label) button preserves exact hue")
            }

            // Custom light glow colors also darken cleanly without hue shift.
            var customLight = PaletteConfig.defaultLight
            customLight.glow = RGBAColor(hex: "#34D399")
            let customDarkened = customLight.usageListTextColor(for: .normal, isDark: false)
            check(customDarkened.contrastRatio(with: ice) >= 4.5 && hueDelta(customDarkened, customLight.glow) < 0.05, "custom light glow meets WCAG AA with unchanged hue")

            // Already-accessible dark colors are not modified.
            let navy = RGBAColor(hex: "#0F172A")
            check(navy.darkenedForContrast(against: ice) == navy, "already-accessible color stays unchanged")

            // Dark mode: 100% untouched.
            let darkPalette = PaletteConfig.defaultDark
            check(darkPalette.usageListTextColor(for: .normal, isDark: true) == darkPalette.glow, "dark mode normal color is untouched")
            check(darkPalette.usageListTextColor(for: .warning, isDark: true) == PaletteConfig.usageWarningColor, "dark mode warning color is untouched")
            check(darkPalette.usageListTextColor(for: .critical, isDark: true) == PaletteConfig.usageCriticalColor, "dark mode critical color is untouched")
            check(darkPalette.usageListActionColor(isError: false, isDark: true) == darkPalette.glow, "dark mode Connect color is untouched")
            check(darkPalette.usageListActionColor(isError: true, isDark: true) == PaletteConfig.usageRetryColor, "dark mode Retry color is untouched")

            // Settings › AI Usage button label & loading state.
            let stateButtons: [(ProviderConnectionState, String, String, Bool)] = [
                (.connected, "刷新", "Refresh", false),
                (.loading, "刷新", "Refresh", true),
                (.error(.offline), "重试", "Retry", false),
                (.needsAuth(.claudeNotSignedIn), "连接", "Connect", false)
            ]
            for (state, expectedZH, expectedEN, expectedLoading) in stateButtons {
                check(state.settingsButtonTitle(english: false) == expectedZH, "ZH settings button for \(expectedEN)")
                check(state.settingsButtonTitle(english: true) == expectedEN && !hasCJK(state.settingsButtonTitle(english: true)), "EN settings button for \(expectedEN) has no CJK")
                check(state.isLoading == expectedLoading, "isLoading matches state for \(expectedEN)")
            }

            // HotkeyConfigSignature deduplication.
            let sig1 = HotkeyConfigSignature(enabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            let sig2 = HotkeyConfigSignature(enabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            let sigDisabled = HotkeyConfigSignature(enabled: false, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            let sigChangedTimer = HotkeyConfigSignature(enabled: true, toggleTimer: HotkeyBinding(keyCode: 0, modifiers: HotkeyBinding.commandBit), toggleIsland: .defaultToggleIsland)
            let sigChangedIsland = HotkeyConfigSignature(enabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: HotkeyBinding(keyCode: 1, modifiers: HotkeyBinding.commandBit))
            check(sig1 == sig2, "identical hotkey settings produce equal signatures")
            check(sig1 != sigDisabled && sig1 != sigChangedTimer && sig1 != sigChangedIsland, "changing hotkey enabled or either binding changes signature")

            // Unified English copy for display style, island slot options, and System language.
            check(AppLanguage.system.displayName(english: true) == AppearancePreference.system.displayName(english: true), "language and appearance share 'System' label")
            check(HardwareStyleOverride.automatic.displayName(english: true) == "Auto-Detect Display (Recommended)", "hardware style automatic uses Title Case")
            check(HardwareStyleOverride.dynamicIslandOLED.displayName(english: true) == "OLED Floating Tokenisle", "hardware style OLED uses Title Case")
            check(HardwareStyleOverride.legacyNotch.displayName(english: true) == "Classic Notch (Flush Top)", "hardware style classic notch uses concise Title Case")
            // The automatic slot label says what sets it apart from "Side Bubble During Media or Camera".
            check(IslandSlotOverride.automatic.displayName(english: true) == "Auto (Center in Full Screen)", "slot automatic names its full-screen behavior")
            check(IslandSlotOverride.automatic.displayName(english: true).count <= 30, "slot automatic stays short for pickers and the menu")
            check(IslandSlotOverride.automatic.displayName(english: false) == "自动适配（菜单栏隐藏占主岛，移上去回副岛）", "slot automatic Chinese unchanged")
            check(IslandSlotOverride.alwaysYieldWhenMediaActive.displayName(english: true) == "Side Bubble During Media or Camera", "slot yield uses Title Case")
            check(IslandSlotOverride.forceCenter.displayName(english: true) == "Always Center Island", "slot force center avoids 'hold the center'")
            check(IslandSlotOverride.forceRightBubble.displayName(english: true) == "Always Right Side Bubble", "slot force right bubble is concise Title Case")
            check(IslandSlotOverride.forceLeftPill.displayName(english: true) == "Always Left Compact Pill", "slot force left pill is concise Title Case")
        }

        // Settings status text, shortcut recorder, completion card, window appearance, card tag help.
        do {
            // With the module off, Settings › AI Usage says so instead of "Checking…".
            let loading = AIUsageSnapshot(platform: .claude, state: .loading)
            check(loading.settingsStatusText(moduleEnabled: false, english: true) == "AI Usage Monitor is off", "usage off: subtitle says the monitor is off (EN)")
            check(loading.settingsStatusText(moduleEnabled: false, english: false) == "AI 用量监控已关闭", "usage off: subtitle says the monitor is off (ZH)")
            check(loading.settingsStatusText(moduleEnabled: true, english: true) == "Checking…", "usage on: loading still reads Checking…")
            let connected = AIUsageSnapshot(
                platform: .gemini,
                primaryWindow: UsageWindow(label: "5h", usedPercent: 41.6),
                state: .connected,
                sourceName: "Web"
            )
            check(connected.settingsStatusText(moduleEnabled: true, english: true) == "Connected (Web) · 42% used", "connected subtitle (EN)")
            check(connected.settingsStatusText(moduleEnabled: true, english: false) == "已连接 (Web) · 当前 42%", "connected subtitle (ZH)")
            check(connected.settingsStatusText(moduleEnabled: false, english: true) == "AI Usage Monitor is off", "usage off overrides a stale connected state")
            #if TOKENISLE_GROKBOT
            let needsAuth = AIUsageSnapshot(platform: .grokBot, state: .needsAuth(.grokSignIn))
            check(needsAuth.settingsStatusText(moduleEnabled: true, english: true) == UsageAuthReason.grokSignIn.text(english: true), "needs-auth subtitle is the reason")
            #else
            let needsAuth = AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn))
            check(needsAuth.settingsStatusText(moduleEnabled: true, english: true) == UsageAuthReason.geminiSignIn.text(english: true), "needs-auth subtitle is the reason")
            #endif
            let failed = AIUsageSnapshot(platform: .claude, state: .error(.offline))
            check(failed.settingsStatusText(moduleEnabled: true, english: true) == "Error: Offline", "error subtitle (EN)")
            check(failed.settingsStatusText(moduleEnabled: true, english: false) == "异常：网络未连接", "error subtitle (ZH)")

            // At most one shortcut recorder at a time; none once shortcuts are off.
            var recorder = HotkeyRecorderState()
            check(recorder.active == nil && !recorder.isRecording(.toggleTimer), "recorder starts idle")
            recorder.toggle(.toggleTimer)
            check(recorder.isRecording(.toggleTimer) && !recorder.isRecording(.toggleIsland), "click starts that recorder")
            recorder.toggle(.toggleIsland)
            check(recorder.isRecording(.toggleIsland) && !recorder.isRecording(.toggleTimer), "clicking the other recorder takes over (only one listens)")
            recorder.stop(.toggleTimer)
            check(recorder.isRecording(.toggleIsland), "stopping a recorder that is not active leaves the other alone")
            recorder.toggle(.toggleIsland)
            check(recorder.active == nil, "clicking the recording button again cancels it")
            recorder.toggle(.toggleTimer)
            recorder.sync(globalShortcutsEnabled: true)
            check(recorder.isRecording(.toggleTimer), "shortcuts still on: recording continues")
            recorder.sync(globalShortcutsEnabled: false)
            check(recorder.active == nil, "turning global shortcuts off ends recording")
            recorder.toggle(.toggleTimer)
            recorder.stopAll()
            check(recorder.active == nil, "stopAll ends recording")

            // A completion card on screen only stays while island, timer and card are on.
            var surfaces = SurfaceSettings()
            check(surfaces.keepsCompletionCard, "defaults keep the completion card")
            surfaces.showDynamicIsland = false
            check(!surfaces.keepsCompletionCard, "island off puts the completion card away")
            surfaces.showDynamicIsland = true
            surfaces.expandIslandOnCompletion = false
            check(!surfaces.keepsCompletionCard, "completion card setting off puts the card away")
            surfaces.expandIslandOnCompletion = true
            surfaces.showTimerModule = false
            check(!surfaces.keepsCompletionCard, "timer module off puts the completion card away")
            surfaces.showTimerModule = true
            surfaces.showUsageModule = false
            surfaces.showMenuBar = false
            check(surfaces.keepsCompletionCard, "unrelated switches do not affect the completion card")

            // Title bars and the popover frame follow the in-app Light / Dark choice.
            check(AppearancePreference.system.appKitAppearanceName == nil && AppearancePreference.system.nsAppearance == nil, "System appearance leaves windows to follow macOS")
            check(AppearancePreference.light.appKitAppearanceName == .aqua, "Light maps to aqua")
            check(AppearancePreference.dark.appKitAppearanceName == .darkAqua, "Dark maps to darkAqua")
            check(AppearancePreference.dark.nsAppearance?.name == .darkAqua && AppearancePreference.light.nsAppearance?.name == .aqua, "nsAppearance resolves the named appearance")

            // The cut-down 2×2 card tags explain themselves on hover, in both languages.
            check(UsageNote.bankedResets(count: 2).tag(english: true).label == "Bank", "card tag label unchanged (Bank)")
            check(UsageNote.bankedResets(count: 2).helpText(english: true) == "Banked resets available", "Bank tag help (EN)")
            check(UsageNote.bankedResets(count: 2).helpText(english: false) == "可用的备用重置次数", "Bank tag help (ZH)")
            check(UsageNote.claudeGPTWeekly(percent: 30).helpText(english: true) == "Weekly (7d) usage for Claude/GPT models in Antigravity", "C/G tag help unchanged (EN)")
            check(ResetCountdown.tagLabel(english: true) == "↻" && ResetCountdown.tagLabel(english: false) == "重置", "reset tag label unchanged")
            check(ResetCountdown.tagHelpText(english: true) == "Time until quota resets", "reset tag help (EN)")
            check(ResetCountdown.tagHelpText(english: false) == "距离额度重置的剩余时间", "reset tag help (ZH)")
        }

        // Settings › AI Usage refresh interval picker (SurfaceSettings.refreshInterval…)
        do {
            check(SurfaceSettings.refreshIntervalChoices == [60, 180, 300, 600], "refresh interval choices are 1 / 3 / 5 / 10 min")
            check(SurfaceSettings().usageRefreshIntervalSeconds == 180
                  && SurfaceSettings().refreshIntervalOptions == [60, 180, 300, 600], "default 3 min is one of the standard choices")
            check(SurfaceSettings.refreshIntervalOptions(including: 300) == [60, 180, 300, 600], "a standard value adds nothing")
            check(SurfaceSettings.refreshIntervalOptions(including: 120) == [60, 120, 180, 300, 600], "an older custom value is kept, sorted in")
            check(SurfaceSettings.refreshIntervalOptions(including: 45) == [45, 60, 180, 300, 600], "a short custom value goes first")
            check(SurfaceSettings.refreshIntervalOptions(including: 900) == [60, 180, 300, 600, 900], "a long custom value goes last")
            var custom = SurfaceSettings()
            custom.usageRefreshIntervalSeconds = 90
            check(custom.refreshIntervalOptions == [60, 90, 180, 300, 600], "instance options follow the saved interval")
            check(SurfaceSettings.refreshIntervalLabel(180, english: true) == "3 min", "minutes label (EN)")
            check(SurfaceSettings.refreshIntervalLabel(180, english: false) == "3 分钟", "minutes label (ZH)")
            check(SurfaceSettings.refreshIntervalLabel(90, english: true) == "90 sec", "seconds label (EN)")
            check(SurfaceSettings.refreshIntervalLabel(45, english: false) == "45 秒", "seconds label (ZH)")
            check(SurfaceSettings.refreshIntervalLabel(600, english: true) == "10 min", "10 min label")
        }

        // 7-language localization: Japanese, French, Spanish, Korean resolution + key catalog
        do {
            check(AppLanguage.resolved(preferredLanguages: ["ja-JP"]) == .japanese, "ja-JP resolves to Japanese")
            check(AppLanguage.resolved(preferredLanguages: ["fr-FR"]) == .french, "fr-FR resolves to French")
            check(AppLanguage.resolved(preferredLanguages: ["es-419"]) == .spanish, "es-419 resolves to Spanish")
            check(AppLanguage.resolved(preferredLanguages: ["ko-KR"]) == .korean, "ko-KR resolves to Korean")

            let langs: [ResolvedLanguage] = [.japanese, .french, .spanish, .korean]
            for lang in langs {
                let title = L10n.t("专注", "Focus", language: lang)
                let sw = L10n.t("正计时", "Stopwatch", language: lang)
                let rem = L10n.t("剩余比例", "Remaining %", language: lang)
                let dock = L10n.t("侧边玻璃停靠栏", "Side Glass Dock", language: lang)
                check(!title.isEmpty && !sw.isEmpty && !rem.isEmpty && !dock.isEmpty, "non-empty localized strings for \(lang)")
                check(title != "专注" && sw != "正计时", "localized strings differ from Chinese for \(lang)")
            }
            check(L10n.t("专注", "Focus", language: .japanese) == "集中", "Japanese Focus")
            check(L10n.t("正计时", "Stopwatch", language: .french) == "Chronomètre", "French Stopwatch")
            check(L10n.t("学习历史", "Study History", language: .spanish) == "Historial de estudio", "Spanish Study History")
            check(L10n.t("专注岛", "Tokenisle", language: .korean) == "Tokenisle", "Korean Tokenisle")
            check(L10n.t("剩余 \(89)%", "89% left", language: .japanese) == "残り 89%", "Japanese dynamic remaining %")
            check(L10n.t("剩余 \(89)%", "89% left", language: .korean) == "89% 남음", "Korean dynamic remaining %")
        }
    }
}
