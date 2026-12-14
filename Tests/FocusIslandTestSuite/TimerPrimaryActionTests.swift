import Foundation
import TokenisleCore

/// 057: the big play / pause button says "Resume" for a timer paused part-way and "Start" only for
/// a fresh one (`TimerPrimaryAction`), in every timer state and language.
extension TokenisleTestRunner {
    static func runTimerPrimaryActionTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        typealias A = TimerPrimaryAction

        // MARK: Pure policy
        check(A.resolve(isRunning: false, elapsedSeconds: 0) == .start, "fresh timer: Start")
        check(A.resolve(isRunning: true, elapsedSeconds: 0) == .pause, "running, just started: Pause")
        check(A.resolve(isRunning: true, elapsedSeconds: 1800) == .pause, "running part-way: Pause")
        check(A.resolve(isRunning: false, elapsedSeconds: 1815) == .resume, "paused part-way: Resume")
        check(A.resolve(isRunning: false, elapsedSeconds: 0.4) == .resume, "paused after a fraction of a second (ring and clock still look full): Resume")
        check(A.resolve(isRunning: false, elapsedSeconds: 6000) == .resume, "paused exactly at the full duration (not completed yet): Resume")
        check(A.start.systemImage == "play.fill" && A.resume.systemImage == "play.fill" && A.pause.systemImage == "pause.fill", "icons: play for Start / Resume, pause for Pause")

        // MARK: Labels in every language
        let expected: [(ResolvedLanguage, String, String, String)] = [
            (.zhHans, "开始", "继续", "暂停"),
            (.zhHant, "開始", "繼續", "暫停"),
            (.english, "Start", "Resume", "Pause"),
            (.japanese, "開始", "再開", "一時停止"),
            (.french, "Démarrer", "Reprendre", "Pause"),
            (.spanish, "Iniciar", "Reanudar", "Pausar"),
            (.korean, "시작", "재개", "일시정지"),
        ]
        check(expected.count == ResolvedLanguage.allCases.count, "labels: every language covered")
        for (lang, start, resume, pause) in expected {
            check(A.start.title(language: lang) == start, "label \(lang) start == \(start) (got \(A.start.title(language: lang)))")
            check(A.resume.title(language: lang) == resume, "label \(lang) resume == \(resume) (got \(A.resume.title(language: lang)))")
            check(A.pause.title(language: lang) == pause, "label \(lang) pause == \(pause) (got \(A.pause.title(language: lang)))")
        }
        for lang in ResolvedLanguage.allCases {
            check(A.resume.title(language: lang) != A.start.title(language: lang), "label \(lang): Resume differs from Start")
        }
        check(L10nCatalog.translate("Resume", to: .japanese) == "再開", "catalog: Resume has its own entry")

        // MARK: Real TimerStore states
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            store.setCustomFocusMinutes(105)

            // Pomodoro focus
            check(store.primaryAction == .start, "pomodoro focus fresh: Start")
            store.start()
            check(store.primaryAction == .pause, "pomodoro focus running: Pause")
            store.simulateElapsed(15)
            store.pause()
            check(store.primaryAction == .resume, "pomodoro focus paused at 104:45 left: Resume")
            check(store.primaryAction.title(language: .zhHans) == "继续", "paused (zh-Hans): 继续")
            check(store.primaryAction.title(language: .zhHant) == "繼續", "paused (zh-Hant): 繼續")
            check(store.primaryAction.title(language: .english) == "Resume", "paused (en): Resume")
            store.start()
            check(store.primaryAction == .pause, "pomodoro focus resumed: Pause")
            store.pause()
            store.reset()
            check(store.primaryAction == .start, "after Reset: Start")

            // Paused a fraction of a second in: the clock still shows the full time, but there is progress
            store.start()
            store.simulateElapsed(0.4)
            store.pause()
            check(store.formattedTime == "105:00", "paused 0.4s in: clock still shows the full 105:00")
            check(store.primaryAction == .resume, "paused 0.4s in: Resume (real state, not what the clock shows)")
            store.reset()

            // Completion: the phase finishes, the next one is fresh
            store.start()
            store.simulateElapsed(105 * 60)
            check(store.phase != .focus && !store.isRunning, "focus completed: moved to a break, not running")
            check(store.primaryAction == .start, "after completion (next phase fresh): Start")

            // Break
            store.start()
            check(store.primaryAction == .pause, "break running: Pause")
            store.simulateElapsed(60)
            store.pause()
            check(store.primaryAction == .resume, "break paused part-way: Resume")
            store.skipPhase()
            check(store.primaryAction == .start, "after Skip: Start")

            // Stopwatch
            store.setMode(.stopwatch)
            check(store.primaryAction == .start, "stopwatch fresh: Start")
            store.start()
            check(store.primaryAction == .pause, "stopwatch running: Pause")
            store.simulateElapsed(90)
            store.pause()
            check(store.primaryAction == .resume, "stopwatch paused part-way: Resume")
            store.reset()
            check(store.primaryAction == .start, "stopwatch after Reset: Start")

            // Switching mode with progress starts the other mode fresh
            store.start()
            store.simulateElapsed(30)
            store.pause()
            store.setMode(.pomodoro)
            check(store.primaryAction == .start, "mode switch: the new mode starts fresh (Start)")
        }
    }
}
