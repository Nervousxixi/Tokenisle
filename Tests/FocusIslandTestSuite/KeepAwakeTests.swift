import Foundation
import TokenisleCore

/// Keep display awake (coffee cup + "keep awake during focus"): the policy, the controller with a
/// fake power manager (no real assertion is ever created here), the setting and its strings.
extension TokenisleTestRunner {
    @MainActor
    final class FakeDisplaySleepAsserter: DisplaySleepAsserting {
        var created = 0
        var released: [UInt32] = []
        var refuse = false
        private var nextID: UInt32 = 100
        private(set) var live = Set<UInt32>()

        func createAssertion(reason: String) -> UInt32? {
            guard !refuse else { return nil }
            created += 1
            nextID += 1
            live.insert(nextID)
            return nextID
        }

        func releaseAssertion(_ id: UInt32) {
            released.append(id)
            live.remove(id)
        }
    }

    static func runKeepAwakeTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // Policy
        check(KeepAwakePolicy.isFocusRunning(mode: .pomodoro, phase: .focus, isRunning: true), "keep-awake: running Pomodoro focus counts")
        check(!KeepAwakePolicy.isFocusRunning(mode: .pomodoro, phase: .focus, isRunning: false), "keep-awake: paused focus does not count")
        check(!KeepAwakePolicy.isFocusRunning(mode: .pomodoro, phase: .shortBreak, isRunning: true), "keep-awake: a short break does not count")
        check(!KeepAwakePolicy.isFocusRunning(mode: .pomodoro, phase: .longBreak, isRunning: true), "keep-awake: a long break does not count")
        check(!KeepAwakePolicy.isFocusRunning(mode: .stopwatch, phase: .focus, isRunning: true), "keep-awake: the stopwatch does not count")
        check(KeepAwakePolicy.shouldHold(manual: true, autoDuringFocus: false, focusRunning: false), "keep-awake: manual alone holds")
        check(KeepAwakePolicy.shouldHold(manual: false, autoDuringFocus: true, focusRunning: true), "keep-awake: auto holds while focus runs")
        check(!KeepAwakePolicy.shouldHold(manual: false, autoDuringFocus: true, focusRunning: false), "keep-awake: auto lets go when focus is not running")
        check(!KeepAwakePolicy.shouldHold(manual: false, autoDuringFocus: false, focusRunning: true), "keep-awake: setting off, running focus does not hold")
        check(KeepAwakePolicy.shouldHold(manual: true, autoDuringFocus: true, focusRunning: false), "keep-awake: manual holds after focus ends")
        check(KeepAwakePolicy.shouldHold(manual: false, autoDuringFocus: false, focusRunning: false, standbyActive: true), "keep-awake: standby active holds display awake")
        do {
            let fake = FakeDisplaySleepAsserter()
            let c = KeepAwakeController(asserter: fake)
            c.setStandbyActive(true)
            check(c.isHolding && fake.created == 1 && fake.live.count == 1, "keep-awake: setStandbyActive(true) acquires assertion")
            c.setStandbyActive(false)
            check(!c.isHolding && fake.released.count == 1 && fake.live.isEmpty, "keep-awake: setStandbyActive(false) releases assertion")
        }

        // Manual on / off, no duplicates
        do {
            let fake = FakeDisplaySleepAsserter()
            let c = KeepAwakeController(asserter: fake)
            check(!c.isManuallyOn && !c.isHolding && fake.created == 0, "keep-awake: starts off, nothing created")
            c.toggleManual()
            check(c.isManuallyOn && c.isHolding && fake.created == 1 && fake.live.count == 1, "keep-awake: cup on creates one assertion")
            c.setManual(true)
            c.update(autoDuringFocus: true, focusRunning: true)
            c.update(autoDuringFocus: true, focusRunning: true)
            check(fake.created == 1 && fake.live.count == 1, "keep-awake: turning on again / auto on top creates no second assertion")
            c.toggleManual()
            check(!c.isManuallyOn && c.isHolding && fake.released.isEmpty, "keep-awake: cup off while focus runs with auto on keeps holding")
            c.update(autoDuringFocus: true, focusRunning: false)
            check(!c.isHolding && fake.released.count == 1 && fake.live.isEmpty, "keep-awake: released once focus stops")
            c.setManual(true)
            c.setManual(false)
            check(!c.isHolding && fake.created == 2 && fake.released.count == 2 && fake.live.isEmpty, "keep-awake: cup off releases")
            c.setManual(false)
            check(fake.released.count == 2, "keep-awake: turning off again releases nothing twice")
        }

        // Automatic: only while focus runs; pause / end release
        do {
            let fake = FakeDisplaySleepAsserter()
            let c = KeepAwakeController(asserter: fake)
            c.update(autoDuringFocus: false, focusRunning: true)
            check(!c.isHolding && fake.created == 0, "keep-awake: setting off (default) never holds")
            c.update(autoDuringFocus: true, focusRunning: false)
            check(!c.isHolding && fake.created == 0, "keep-awake: setting on, timer idle: nothing held")
            c.update(autoDuringFocus: true, focusRunning: true)
            check(c.isHolding && c.isHoldingAutomaticallyOnly && !c.isManuallyOn && fake.created == 1, "keep-awake: focus starts: held automatically")
            c.update(autoDuringFocus: true, focusRunning: false)
            check(!c.isHolding && fake.released.count == 1 && fake.live.isEmpty, "keep-awake: pause releases")
            c.update(autoDuringFocus: true, focusRunning: true)
            check(c.isHolding && fake.created == 2 && fake.live.count == 1, "keep-awake: resume holds again (one at a time)")
            c.update(autoDuringFocus: true, focusRunning: false)
            check(!c.isHolding && fake.live.isEmpty, "keep-awake: focus ends (break / finish) releases")
            c.update(autoDuringFocus: true, focusRunning: true)
            c.update(autoDuringFocus: false, focusRunning: true)
            check(!c.isHolding && fake.live.isEmpty, "keep-awake: turning the setting off mid-focus releases")
        }

        // Manual on survives the timer ending
        do {
            let fake = FakeDisplaySleepAsserter()
            let c = KeepAwakeController(asserter: fake)
            c.update(autoDuringFocus: true, focusRunning: true)
            c.setManual(true)
            c.update(autoDuringFocus: true, focusRunning: false)
            check(c.isHolding && c.isManuallyOn && fake.created == 1 && fake.released.isEmpty, "keep-awake: cup on + focus ends: still held, same assertion")
        }

        // Quit releases; nothing afterwards
        do {
            let fake = FakeDisplaySleepAsserter()
            let c = KeepAwakeController(asserter: fake)
            c.setManual(true)
            c.shutdown()
            check(!c.isHolding && !c.isManuallyOn && fake.live.isEmpty && fake.released.count == 1, "keep-awake: quitting releases the assertion")
            c.setManual(true)
            c.update(autoDuringFocus: true, focusRunning: true)
            check(!c.isHolding && fake.created == 1, "keep-awake: nothing is created after shutdown")
            c.shutdown()
            check(fake.released.count == 1, "keep-awake: a second shutdown releases nothing twice")
        }

        // The system refusing the assertion
        do {
            let fake = FakeDisplaySleepAsserter()
            fake.refuse = true
            let c = KeepAwakeController(asserter: fake)
            c.setManual(true)
            check(c.isManuallyOn && !c.isHolding, "keep-awake: a refused assertion is not shown as held")
            fake.refuse = false
            c.update(autoDuringFocus: false, focusRunning: false)
            check(c.isHolding && fake.created == 1, "keep-awake: retried on the next change")
            c.setManual(false)
            check(fake.live.isEmpty, "keep-awake: and released normally")
        }

        // Setting: off by default, old files, round trip
        do {
            check(!TimerSettings().keepAwakeDuringFocus, "keep-awake: setting is off by default")
            let old = try? JSONDecoder().decode(TimerSettings.self, from: Data(#"{"focusMinutes":30,"soundEnabled":true}"#.utf8))
            check(old?.keepAwakeDuringFocus == false && old?.focusMinutes == 30, "keep-awake: settings saved before it existed read as off")
            let junk = try? JSONDecoder().decode(TimerSettings.self, from: Data(#"{"keepAwakeDuringFocus":"yes"}"#.utf8))
            check(junk?.keepAwakeDuringFocus == false, "keep-awake: a wrong type falls back to off")
            var on = TimerSettings()
            on.keepAwakeDuringFocus = true
            let back = (try? JSONEncoder().encode(on)).flatMap { try? JSONDecoder().decode(TimerSettings.self, from: $0) }
            check(back?.keepAwakeDuringFocus == true, "keep-awake: setting survives save and load")
            check(TimerStore.clamped(on).keepAwakeDuringFocus, "keep-awake: clamping keeps the setting")
        }

        // Where the small cup sits
        check(!KeepAwakePolicy.indicatorOnTrailing(slotMode: .centerPrimary, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland), "keep-awake: centre pill: cup on the left")
        check(KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland), "keep-awake: right bubble (music): cup on the right, away from the system island")
        check(KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightSecondaryCamera, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland), "keep-awake: right bubble (camera): cup on the right")
        check(!KeepAwakePolicy.indicatorOnTrailing(slotMode: .leftCompactPill, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland), "keep-awake: left pill: cup on the left")
        check(!KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightSecondaryMusic, presentationStyle: .legacyNotch, cutoutStyle: .dynamicIsland), "keep-awake: classic notch: cup on the left")
        check(!KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .none), "keep-awake: no-cutout pill: cup on the left")

        // Strings in every language
        let strings: [(zh: String, en: String)] = [
            ("专注计时时自动常亮", "Keep Display Awake During Focus"),
            ("专注计时进行时屏幕不会自动熄灭；暂停、结束或进入休息后恢复正常。岛卡片上的咖啡杯可以随时手动开关常亮。",
             "While a focus session runs, the display won't go to sleep on its own; that stops when you pause, finish or take a break. The coffee cup on the island card turns this on or off by hand at any time."),
            ("保持屏幕常亮", "Keep display awake"),
            ("屏幕常亮：已开启（点按关闭）", "Keep display awake: on (click to turn off)"),
            ("专注期间自动常亮中（点按改为一直常亮）", "Kept awake during focus (click to keep it on)"),
            ("屏幕常亮中", "Display kept awake"),
            ("已开启", "On"),
            ("已关闭", "Off")
        ]
        check(L10n.t(strings[0].zh, strings[0].en, language: .zhHans) == "专注计时时自动常亮", "keep-awake: Simplified Chinese setting title")
        check(L10n.t(strings[0].zh, strings[0].en, language: .zhHant) == "專注計時時自動常亮", "keep-awake: Traditional Chinese setting title")
        check(L10n.t(strings[2].zh, strings[2].en, language: .zhHant) == "保持螢幕常亮" || L10n.t(strings[2].zh, strings[2].en, language: .zhHant) == "保持屏幕常亮", "keep-awake: Traditional Chinese button label")
        for (zh, en) in strings {
            for lang in ResolvedLanguage.allCases {
                let text = L10n.t(zh, en, language: lang)
                switch lang {
                case .zhHans: check(text == zh, "keep-awake: zh-Hans \(en)")
                case .zhHant: check(!text.isEmpty && text != en, "keep-awake: zh-Hant \(en)")
                case .english: check(text == en, "keep-awake: English \(en)")
                case .japanese, .french, .spanish, .korean:
                    check(L10nCatalog.translate(en, to: lang) != nil && text != en, "keep-awake: \(lang) \(en)")
                }
            }
        }
    }
}
