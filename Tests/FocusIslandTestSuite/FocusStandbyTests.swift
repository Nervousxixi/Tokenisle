import Foundation
import TokenisleCore

extension TokenisleTestRunner {
    static func runFocusStandbyTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 1. FocusStandbyStyle Codable & metadata
        for style in FocusStandbyStyle.allCases {
            let encoded = try? JSONEncoder().encode(style)
            let decoded = encoded.flatMap { try? JSONDecoder().decode(FocusStandbyStyle.self, from: $0) }
            check(decoded == style, "FocusStandbyStyle Codable round-trip for \(style.rawValue)")
            check(!style.displayName(language: .english).isEmpty && !style.displayName(language: .zhHans).isEmpty, "FocusStandbyStyle \(style.rawValue) has localized titles")
        }

        // 2. SurfaceSettings standby defaults & backward-compatible decode
        let defaults = SurfaceSettings()
        check(defaults.standbyStyle == .minimalDigits, "default standbyStyle is .minimalDigits")
        check(defaults.standbyShowUsage == true, "default standbyShowUsage is true")
        check(defaults.standbyDimOtherScreens == false, "default standbyDimOtherScreens is false")

        let legacyJSON = #"{"showDynamicIsland":true}"#.data(using: .utf8)!
        let legacy = try? JSONDecoder().decode(SurfaceSettings.self, from: legacyJSON)
        check(legacy?.standbyStyle == .minimalDigits && legacy?.standbyShowUsage == true && legacy?.standbyDimOtherScreens == false, "legacy SurfaceSettings decodes with standby defaults")

        var custom = SurfaceSettings()
        custom.standbyStyle = .flipClock
        custom.standbyShowUsage = false
        custom.standbyDimOtherScreens = true
        let round = (try? JSONEncoder().encode(custom)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
        check(round?.standbyStyle == .flipClock && round?.standbyShowUsage == false && round?.standbyDimOtherScreens == true, "SurfaceSettings standby fields round-trip")

        // 3. FocusStandbyFormatter.flipDigits
        let underHour = FocusStandbyFormatter.flipDigits(forSeconds: 25 * 60 + 9)
        check(underHour.hours == nil && underHour.minutes == "25" && underHour.seconds == "09", "flipDigits under 1h omits hours")
        let overHour = FocusStandbyFormatter.flipDigits(forSeconds: 2 * 3600 + 20 * 60 + 5)
        check(overHour.hours == "02" && overHour.minutes == "20" && overHour.seconds == "05", "flipDigits >= 1h includes padded hours")

        // 4. TimerStore.liveElapsedSeconds & liveCompletedFraction sub-second monotonic sweep
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FocusStandbyLiveTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var fakeNow: TimeInterval = 1000.0
        let store = TimerStore(
            paths: PersistencePaths(baseDirectory: tempDir),
            enableSystemAlerts: false,
            monotonicNow: { fakeNow },
            wallNow: { Date(timeIntervalSince1970: 1_700_000_000 + fakeNow) }
        )
        store.setMode(.pomodoro)
        store.setCustomFocusDuration(seconds: 60)
        check(store.liveElapsedSeconds == 0 && store.liveCompletedFraction == 0, "live progress starts at 0 when paused")

        store.start()
        fakeNow = 1000.25
        check(abs(store.liveElapsedSeconds - 0.25) < 0.001, "liveElapsedSeconds advances at +0.25s")
        check(abs(store.liveCompletedFraction - (0.25 / 60.0)) < 0.0001, "liveCompletedFraction advances smoothly at +0.25s")

        fakeNow = 1000.50
        check(abs(store.liveElapsedSeconds - 0.50) < 0.001, "liveElapsedSeconds advances at +0.50s")
        check(abs(store.liveCompletedFraction - (0.50 / 60.0)) < 0.0001, "liveCompletedFraction advances smoothly at +0.50s")

        fakeNow = 1000.75
        check(abs(store.liveElapsedSeconds - 0.75) < 0.001, "liveElapsedSeconds advances at +0.75s")
        check(abs(store.liveCompletedFraction - (0.75 / 60.0)) < 0.0001, "liveCompletedFraction advances smoothly at +0.75s")

        fakeNow = 1075.0
        check(abs(store.liveElapsedSeconds - 60.0) < 0.001 && store.liveCompletedFraction == 1.0, "Pomodoro live progress clamps at totalPhaseDuration and 1.0")

        store.pause()
        check(abs(store.liveElapsedSeconds - store.elapsedSeconds) < 0.001 && abs(store.liveCompletedFraction - store.completedFraction) < 0.0001, "paused live progress matches elapsedSeconds/completedFraction")

        store.reset()
        store.setMode(.stopwatch)
        store.settings.stopwatchCycleMinutes = 1
        fakeNow = 2000.0
        store.start()
        fakeNow = 2075.0 // 15s into second 60s cycle -> 0.25
        check(abs(store.liveElapsedSeconds - 75.0) < 0.001, "Stopwatch liveElapsedSeconds tracks 75s")
        check(abs(store.liveCompletedFraction - 0.25) < 0.0001, "Stopwatch liveCompletedFraction wraps smoothly modulo cycle")
        store.pause()

        // 5. Full-Screen Focus global shortcut (default ⌃⌥F, decoding, registrationPlan)
        check(HotkeyBinding.defaultToggleStandby.displayString == "⌃⌥F", "defaultToggleStandby reads as ⌃⌥F")

        let legacyHotkeys = (try? JSONDecoder().decode(SurfaceSettings.self, from: legacyJSON))
        check(legacyHotkeys?.hotkeyToggleStandby == .defaultToggleStandby, "legacy SurfaceSettings decodes defaultToggleStandby")

        var customHotkeySettings = SurfaceSettings()
        let customStandbyBinding = HotkeyBinding(keyCode: 14, modifiers: HotkeyBinding.commandBit | HotkeyBinding.shiftBit) // ⇧⌘E
        customHotkeySettings.hotkeyToggleStandby = customStandbyBinding
        let decodedHotkeySettings = (try? JSONEncoder().encode(customHotkeySettings)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
        check(decodedHotkeySettings?.hotkeyToggleStandby == customStandbyBinding, "SurfaceSettings hotkeyToggleStandby round-trips")

        let threeDistinct = HotkeyBinding.registrationPlan(
            enabled: true,
            timerModuleEnabled: true,
            islandEnabled: true,
            toggleTimer: .defaultToggleTimer,
            toggleIsland: .defaultToggleIsland,
            toggleStandby: .defaultToggleStandby
        )
        check(threeDistinct.register.map { $0.0 } == [.toggleTimer, .toggleIsland, .toggleStandby] && threeDistinct.duplicates.isEmpty, "three distinct shortcuts all register")

        let dupWithTimer = HotkeyBinding.registrationPlan(
            enabled: true,
            timerModuleEnabled: true,
            islandEnabled: true,
            toggleTimer: .defaultToggleTimer,
            toggleIsland: .defaultToggleIsland,
            toggleStandby: .defaultToggleTimer
        )
        check(dupWithTimer.duplicates == [.toggleStandby] && dupWithTimer.register.count == 2, "toggleStandby matching toggleTimer is flagged as duplicate")

        let dupWithIsland = HotkeyBinding.registrationPlan(
            enabled: true,
            timerModuleEnabled: true,
            islandEnabled: true,
            toggleTimer: .defaultToggleTimer,
            toggleIsland: .defaultToggleIsland,
            toggleStandby: .defaultToggleIsland
        )
        check(dupWithIsland.duplicates == [.toggleStandby] && dupWithIsland.register.count == 2, "toggleStandby matching toggleIsland is flagged as duplicate")

        let timerDisabledPlan = HotkeyBinding.registrationPlan(
            enabled: true,
            timerModuleEnabled: false,
            islandEnabled: true,
            toggleTimer: .defaultToggleTimer,
            toggleIsland: .defaultToggleIsland,
            toggleStandby: .defaultToggleStandby
        )
        check(timerDisabledPlan.register.map { $0.0 } == [.toggleIsland, .toggleStandby], "toggleStandby stays registered when timerModuleEnabled is false (AI-only board)")

        // 5b. StandbyBoardLayout row partitioning
        check(StandbyBoardLayout.rowCounts(for: 0) == [], "0 platforms -> empty rows")
        check(StandbyBoardLayout.rowCounts(for: 1) == [1], "1 platform -> [1]")
        check(StandbyBoardLayout.rowCounts(for: 2) == [2], "2 platforms -> [2]")
        check(StandbyBoardLayout.rowCounts(for: 3) == [3], "3 platforms -> [3]")
        check(StandbyBoardLayout.rowCounts(for: 4) == [2, 2], "4 platforms -> [2, 2]")
        check(StandbyBoardLayout.rowCounts(for: 5) == [3, 2], "5 platforms -> [3, 2]")
        check(StandbyBoardLayout.rowCounts(for: 6) == [3, 3], "6 platforms -> [3, 3]")
        check(StandbyBoardLayout.rowCounts(for: 7) == [3, 3, 1], "7 platforms -> [3, 3, 1]")

        // 5c. StandbyBoardLayout 2D slotFrames & cross-row drag targetIndex
        let cardSize = CGSize(width: 200, height: 240)
        let board5 = StandbyBoardLayout.boardSize(itemCount: 5, cardSize: cardSize, colSpacing: 20, rowSpacing: 20)
        check(abs(board5.width - 640) < 0.01 && abs(board5.height - 500) < 0.01, "5-card 3+2 board size is 640x500")
        let frames5 = StandbyBoardLayout.slotFrames(itemCount: 5, cardSize: cardSize, colSpacing: 20, rowSpacing: 20)
        check(frames5.count == 5, "5-card board produces 5 slot frames")
        if frames5.count == 5 {
            check(abs(frames5[0].minX - 0) < 0.01 && abs(frames5[1].minX - 220) < 0.01 && abs(frames5[2].minX - 440) < 0.01, "top row of 5-card board spans 0, 220, 440")
            check(abs(frames5[3].minX - 110) < 0.01 && abs(frames5[4].minX - 330) < 0.01, "bottom row of 5-card board is centered at 110 and 330")
            check(abs(frames5[3].minY - 260) < 0.01 && abs(frames5[4].minY - 260) < 0.01, "bottom row starts at y = 260")

            let platforms5: [AIPlatform] = [.claude, .gemini, .muse, .antigravity, .grokBot]
            let frameMap = Dictionary(uniqueKeysWithValues: zip(platforms5, frames5))
            let dropOnRow2 = CGPoint(x: frames5[4].midX, y: frames5[4].midY)
            check(UsageGridGeometry.targetIndex(for: dropOnRow2, dragging: .claude, orderedPlatforms: platforms5, frames: frameMap) == 4, "dragging row-1 card over row-2 card resolves target index 4")
        }

        // 6. StandbyTransitionSpring: clean enter, clean exit, mid-flight reversal, and 100-toggle spam storm
        var spring = StandbyTransitionSpring()
        check(spring.phase == .hidden && spring.progress == 0 && !spring.wantsWindowVisible, "spring starts hidden")

        spring.beginEnter()
        check(spring.phase == .entering && spring.wantsWindowVisible, "beginEnter moves to entering")
        for _ in 0..<90 {
            spring.step(dt: 1.0 / 60.0)
        }
        check(spring.phase == .presented && spring.progress == 1.0 && !spring.isAnimating, "spring settles to presented within 90 frames")

        spring.beginExit()
        check(spring.phase == .exiting, "beginExit moves to exiting")
        for _ in 0..<75 {
            spring.step(dt: 1.0 / 60.0)
        }
        check(spring.phase == .hidden && spring.progress == 0.0 && !spring.wantsWindowVisible && !spring.isAnimating, "spring settles to hidden within 75 frames")

        // Mid-flight reversal: enter 12 frames -> toggle -> exit cleanly
        spring.beginEnter()
        for _ in 0..<12 { spring.step(dt: 1.0 / 60.0) }
        let midEnterProgress = spring.progress
        check(midEnterProgress > 0.05 && midEnterProgress < 0.95, "mid-flight enter progress is between 0 and 1")
        let reversedToExit = spring.toggle()
        check(reversedToExit == .exiting && abs(spring.progress - midEnterProgress) < 0.0001, "mid-flight toggle preserves progress without jumping")
        for _ in 0..<90 { spring.step(dt: 1.0 / 60.0) }
        check(spring.phase == .hidden && spring.progress == 0.0, "mid-flight reversal settles cleanly to hidden")

        // Mid-flight reversal from exit -> enter
        spring.snapPresented()
        spring.beginExit()
        for _ in 0..<10 { spring.step(dt: 1.0 / 60.0) }
        let reversedToEnter = spring.toggle()
        check(reversedToEnter == .entering, "mid-flight exit reversal enters")
        for _ in 0..<90 { spring.step(dt: 1.0 / 60.0) }
        check(spring.phase == .presented && spring.progress == 1.0, "mid-flight exit reversal settles cleanly to presented")

        // 100-toggle rapid spam storm with varying step counts
        spring.snapHidden()
        var boundsValid = true
        for i in 0..<100 {
            spring.toggle()
            let steps = (i % 6) + 1
            for _ in 0..<steps {
                spring.step(dt: 1.0 / 60.0)
                if spring.progress.isNaN || spring.velocity.isNaN || spring.progress < 0 || spring.progress > 1 {
                    boundsValid = false
                }
            }
        }
        check(boundsValid, "100-toggle spam storm stays finite and clamped in [0, 1]")
        for _ in 0..<120 { spring.step(dt: 1.0 / 60.0) }
        // 100 toggles from hidden -> even count -> final phase is hidden
        check(spring.phase == .hidden && spring.progress == 0.0 && !spring.isAnimating, "100-toggle spam storm settles cleanly to hidden")

        // Odd 101st toggle settles cleanly to presented
        spring.toggle()
        for _ in 0..<120 { spring.step(dt: 1.0 / 60.0) }
        check(spring.phase == .presented && spring.progress == 1.0 && !spring.isAnimating, "101st toggle settles cleanly to presented")

        // 7. StandbyWaveMath curves & curtain coverage
        check(StandbyWaveMath.smoothstep(0.2, 0.8, 0.0) == 0 && StandbyWaveMath.smoothstep(0.2, 0.8, 1.0) == 1, "smoothstep clamps endpoints")
        check(abs(StandbyWaveMath.ambientAuraOpacity(for: 0.999) - StandbyWaveMath.ambientAuraOpacity(for: 1.0)) < 0.001, "ambientAuraOpacity is continuous at settle")
        check(StandbyWaveMath.wavefrontOpacity(for: 0) == 0 && StandbyWaveMath.wavefrontOpacity(for: 1) < 1e-9 && StandbyWaveMath.wavefrontOpacity(for: 0.5) > 0.4, "wavefrontOpacity peaks mid-flight and vanishes at endpoints")

        for (w, h) in [(1512.0, 993.0), (3840.0, 2160.0), (3440.0, 1440.0)] {
            let size = CGSize(width: w, height: h)
            let origin = CGPoint(x: w * 0.5, y: h - 22.0)
            let maxR = StandbyWaveMath.maxCurtainRadius(for: size, origin: origin)
            let solidR = maxR * 0.68
            let farthest = hypot(w * 0.5, h - 22.0)
            check(solidR >= farthest, "solid OLED stop covers all corners for \(Int(w))x\(Int(h))")
        }

        // 8. Adaptive sub-pixel progressRefreshInterval & SystemMediaMonitor suspend/resume
        check(abs(StandbyWaveMath.progressRefreshInterval(totalDurationSeconds: 60, isRing: true) - 0.05) < 0.001, "60s ring refresh is 20 FPS (0.05s)")
        check(abs(StandbyWaveMath.progressRefreshInterval(totalDurationSeconds: 1500, isRing: true) - 0.25) < 0.001, "25m ring refresh is 4 FPS (0.25s)")
        check(abs(StandbyWaveMath.progressRefreshInterval(totalDurationSeconds: 3600, isRing: true) - 0.50) < 0.001, "60m ring refresh caps at 2 FPS (0.50s)")
        check(abs(StandbyWaveMath.progressRefreshInterval(totalDurationSeconds: 60, isRing: false) - (1.0 / 12.0)) < 0.001, "60s beam refresh is 12 FPS")
        check(abs(StandbyWaveMath.progressRefreshInterval(totalDurationSeconds: 1500, isRing: false) - 0.50) < 0.001, "25m beam refresh caps at 2 FPS (0.50s)")

        let monitor = SystemMediaMonitor()
        monitor.setSuspended(true)
        monitor.setSuspended(true)
        monitor.setSuspended(false)
        monitor.shutdown()
        check(true, "SystemMediaMonitor setSuspended toggles cleanly without crashing")

        // 9. TimerStore.setCurrentPhaseDuration & nudgeCurrentPhaseDuration
        store.reset()
        store.setMode(.pomodoro)
        store.setCurrentPhaseDuration(seconds: 45 * 60)
        check(store.settings.effectiveFocusDurationSeconds == 45 * 60, "setCurrentPhaseDuration updates focus duration")
        store.nudgeCurrentPhaseDuration(deltaSeconds: 300)
        check(store.settings.effectiveFocusDurationSeconds == 50 * 60, "nudgeCurrentPhaseDuration adds 5m in focus")

        // Short break & long break editing
        store.skipPhase() // -> shortBreak
        store.setCurrentPhaseDuration(seconds: 12 * 60)
        check(store.settings.shortBreakMinutes == 12, "setCurrentPhaseDuration updates shortBreakMinutes")
        store.nudgeCurrentPhaseDuration(deltaSeconds: -60)
        check(store.settings.shortBreakMinutes == 11, "nudgeCurrentPhaseDuration subtracts 1m in shortBreak")
        store.setCurrentPhaseDuration(seconds: 999 * 60)
        check(store.settings.shortBreakMinutes == TimerStore.shortBreakMinutesRange.upperBound, "shortBreakMinutes clamps to upperBound")

        store.skipPhase() // -> focus
        store.start()
        let lockedBefore = store.settings.effectiveFocusDurationSeconds
        store.nudgeCurrentPhaseDuration(deltaSeconds: 300)
        check(store.settings.effectiveFocusDurationSeconds == lockedBefore, "nudgeCurrentPhaseDuration is ignored while session is active")
        store.pause()
        store.reset()

        store.setMode(.stopwatch)
        let beforeStopwatch = store.settings.effectiveFocusDurationSeconds
        store.nudgeCurrentPhaseDuration(deltaSeconds: 300)
        check(store.settings.effectiveFocusDurationSeconds == beforeStopwatch, "nudgeCurrentPhaseDuration is ignored in stopwatch mode")
    }
}
