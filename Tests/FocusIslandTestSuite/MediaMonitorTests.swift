import Foundation
import CoreGraphics
import TokenisleCore

/// Slot decisions, full-screen menu bar probe and hysteresis, paused-music linger, the Now Playing
/// helper's parser and restart back-off, and the idle / running energy checks.
extension TokenisleTestRunner {
    static func runMediaMonitorTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 7. Full-Screen Menu Bar probe & slot override persistence
        do {
            let desktop = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: false, hasVisibleFullscreenTitlebarOverlay: false, mouseDistanceFromTop: 500),
                previouslyRevealedInFullscreen: false
            )
            check(desktop.menuBarVisible && !desktop.nextFullscreenRevealed, "desktop space always reports menuBarVisible == true")

            let fsHidden = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: true, hasVisibleFullscreenTitlebarOverlay: false, mouseDistanceFromTop: 300),
                previouslyRevealedInFullscreen: false
            )
            check(!fsHidden.menuBarVisible && !fsHidden.nextFullscreenRevealed, "full-screen with pointer away hides menu bar")

            let fsTrigger = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: true, hasVisibleFullscreenTitlebarOverlay: false, mouseDistanceFromTop: 2),
                previouslyRevealedInFullscreen: false
            )
            check(fsTrigger.menuBarVisible && fsTrigger.nextFullscreenRevealed, "moving pointer to top edge reveals menu bar")

            let fsHysteresis = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: true, hasVisibleFullscreenTitlebarOverlay: false, mouseDistanceFromTop: 40),
                previouslyRevealedInFullscreen: true
            )
            check(fsHysteresis.menuBarVisible && fsHysteresis.nextFullscreenRevealed, "hysteresis keeps menu bar revealed inside 54pt band")

            let fsExit = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: true, hasVisibleFullscreenTitlebarOverlay: false, mouseDistanceFromTop: 80),
                previouslyRevealedInFullscreen: true
            )
            check(!fsExit.menuBarVisible && !fsExit.nextFullscreenRevealed, "moving pointer past 54pt hides menu bar again")

            let fsOverlay = SystemMediaMonitor.evaluateMenuBarVisible(
                snapshot: .init(hasFullscreenBackdrop: true, hasVisibleFullscreenTitlebarOverlay: true, mouseDistanceFromTop: nil),
                previouslyRevealedInFullscreen: false
            )
            check(fsOverlay.menuBarVisible && fsOverlay.nextFullscreenRevealed, "visible full-screen titlebar overlay keeps menu bar visible")

            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: false, audioActive: true, captureActive: false) == .centerPrimary, "automatic claims center in full-screen when menu bar hidden")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: false, audioActive: true, captureActive: true) == .rightSecondaryCamera, "automatic yields to camera bubble in full-screen while mic/camera privacy pill is active")
            check(SystemMediaMonitor.captureEndDebounceInterval > 0, "captureEndDebounceInterval holds yield briefly while privacy pill shrinks")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: false) == .rightSecondaryMusic, "automatic yields to secondary bubble when menu bar appears")
            check(SystemMediaMonitor.resolveSlot(override: .alwaysYieldWhenMediaActive, menuBarVisible: false, audioActive: true, captureActive: false) == .rightSecondaryMusic, "alwaysYieldWhenMediaActive stays in bubble even in full-screen")
            check(SystemMediaMonitor.resolveSlot(override: .forceCenter, menuBarVisible: true, audioActive: true, captureActive: true) == .centerPrimary, "forceCenter always holds center")

            let legacyJSON = #"{"showMenuBar":true}"#.data(using: .utf8)!
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: legacyJSON))?.islandSlotOverride == .automatic, "older settings default islandSlotOverride to automatic")
            var custom = SurfaceSettings()
            custom.islandSlotOverride = .forceCenter
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(custom))
            check(round?.islandSlotOverride == .forceCenter, "islandSlotOverride survives encode/decode")

            check(SystemMediaMonitor.isFullscreenBackdropSettled(backdropMidX: 756, screenMidX: 756), "settled full-screen backdrop matches center")
            check(SystemMediaMonitor.isFullscreenBackdropSettled(backdropMidX: 776, screenMidX: 756), "small 20pt offset still counts as settled")
            check(!SystemMediaMonitor.isFullscreenBackdropSettled(backdropMidX: 956, screenMidX: 756), "slow mid-swipe 200pt offset does not trigger full-screen claim")
        }

        // 7b. Full-Screen Backdrop window match (with and without Screen Recording permission)
        do {
            let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 993)
            let backdropLayer = SystemMediaMonitor.fullscreenBackdropWindowLayer
            let wallpaperLayer = Int(CGWindowLevelForKey(.desktopWindow)) - 1
            func isBackdrop(name: String?, layer: Int, bounds: CGRect, owner: String = "WindowManager") -> Bool {
                SystemMediaMonitor.isFullscreenBackdropWindow(
                    owner: owner,
                    windowName: name,
                    windowLayer: layer,
                    bounds: bounds,
                    screenFrame: builtIn,
                    screenTopY: 0
                )
            }

            check(backdropLayer == Int(CGWindowLevelForKey(.desktopWindow)) + 1, "backdrop layer sits one above the desktop window level")

            // No Screen Recording permission: the window name is withheld, the layer decides.
            check(isBackdrop(name: nil, layer: backdropLayer, bounds: builtIn), "nameless WindowManager window at the backdrop layer is the Fullscreen Backdrop")
            check(!isBackdrop(name: nil, layer: wallpaperLayer, bounds: builtIn), "nameless Wallpaper window (one below the desktop level) is not a backdrop")
            check(!isBackdrop(name: nil, layer: backdropLayer, bounds: builtIn, owner: "Dock"), "a window not owned by WindowManager is never a backdrop")

            // Screen Recording permission present: the name decides.
            check(isBackdrop(name: "Fullscreen Backdrop", layer: backdropLayer, bounds: builtIn), "named Fullscreen Backdrop is matched")
            check(!isBackdrop(name: "Wallpaper", layer: backdropLayer, bounds: builtIn), "named Wallpaper is not a backdrop")

            // External display stacked above the built-in one: lines up horizontally (midX 723 vs 756) only.
            let stackedAbove = CGRect(x: -301, y: -1280, width: 2048, height: 1280)
            check(abs(stackedAbove.midX - 723) < 0.01 && SystemMediaMonitor.isFullscreenBackdropSettled(backdropMidX: stackedAbove.midX, screenMidX: builtIn.midX), "stacked external backdrop passes the horizontal test alone")
            check(!isBackdrop(name: nil, layer: backdropLayer, bounds: stackedAbove), "backdrop on an external display stacked above is not the built-in one's (no name)")
            check(!isBackdrop(name: "Fullscreen Backdrop", layer: backdropLayer, bounds: stackedAbove), "backdrop on an external display stacked above is not the built-in one's (named)")

            // Mid-swipe between Spaces: the backdrop is still sliding in horizontally.
            let midSwipe = CGRect(x: 200, y: 0, width: 1512, height: 993)
            check(!isBackdrop(name: nil, layer: backdropLayer, bounds: midSwipe), "mid-swipe backdrop offset by 200pt is not settled (no name)")
            check(!isBackdrop(name: "Fullscreen Backdrop", layer: backdropLayer, bounds: midSwipe), "mid-swipe backdrop offset by 200pt is not settled (named)")
        }

        // 10. Paused-music linger
        do {
            check(SystemMediaMonitor.pauseDebounceInterval(for: .pausedWithItem) == 12.0, "paused with a track loaded waits out the lingering system island")
            check(SystemMediaMonitor.pauseDebounceInterval(for: .inactive) == 0.8, "nothing loaded snaps back almost at once")
            check(SystemMediaMonitor.pauseDebounceInterval(for: nil) == 4.0, "unknown Now Playing state uses the middle wait")
            check(SystemMediaMonitor.pauseDebounceInterval(for: .inactive) < SystemMediaMonitor.pauseDebounceInterval(for: nil)
                  && SystemMediaMonitor.pauseDebounceInterval(for: nil) < SystemMediaMonitor.pauseDebounceInterval(for: .pausedWithItem), "debounce grows with how long the system island lingers")
            check(NowPlayingState.playing != NowPlayingState.pausedWithItem && NowPlayingState.pausedWithItem != NowPlayingState.inactive, "Now Playing states are distinct")
        }

        // 17. Now Playing helper: output parsing and restart back-off
        do {
            func drain(_ s: String) -> NowPlayingState?? {
                var buf = Data(s.utf8)
                return NowPlayingOutputParser.drain(&buf)
            }
            check(drain("2\n") == .some(.some(.playing)), "parser: 2 = playing")
            check(drain("1\r\n") == .some(.some(.pausedWithItem)), "parser: CRLF line endings are accepted")
            check(drain("0\n\n\n") == .some(.some(.inactive)), "parser: blank lines after a state do not override it")
            check(drain("\n \n\t\n") == nil, "parser: only blank lines report nothing")
            check(drain("E\n") == .some(nil), "parser: an error line means unknown")
            check(drain("2\n1\n0\n") == .some(.some(.inactive)), "parser: the last line wins")
            var partial = Data("2\n1".utf8)
            check(NowPlayingOutputParser.drain(&partial) == .some(.some(.playing)) && partial == Data("1".utf8), "parser: a partial line waits for its newline")
            partial.append(Data("\n".utf8))
            check(NowPlayingOutputParser.drain(&partial) == .some(.some(.pausedWithItem)) && partial.isEmpty, "parser: the partial line completes on the next chunk")
            var junk = Data([0xFF, 0xFE, 0x00, 0x0A])
            check(NowPlayingOutputParser.drain(&junk) == .some(nil), "parser: invalid UTF-8 is unknown, not a crash")
            var flood = Data(repeating: 0x41, count: NowPlayingOutputParser.maxPendingBytes + 1)
            check(NowPlayingOutputParser.drain(&flood) == .some(nil) && flood.isEmpty, "parser: an endless line is dropped instead of buffered forever")

            let delays = (1...7).map { NowPlayingRestartPolicy.restartDelay(forConsecutiveFailures: $0) }
            check(delays == [5, 10, 20, 40, 80, 160, nil], "restart back-off doubles, then gives up")
            check(NowPlayingRestartPolicy.failureCount(afterExitWithUptime: 2, previous: 3) == 4, "a quick exit counts as another failure")
            check(NowPlayingRestartPolicy.failureCount(afterExitWithUptime: 3600, previous: 5) == 1, "an exit after a healthy run starts the back-off over")
            var failures = 0
            var launches = 0
            while let _ = NowPlayingRestartPolicy.restartDelay(forConsecutiveFailures: NowPlayingRestartPolicy.failureCount(afterExitWithUptime: 0.1, previous: failures)) {
                failures = NowPlayingRestartPolicy.failureCount(afterExitWithUptime: 0.1, previous: failures)
                launches += 1
                if launches > 100 { break }
            }
            check(launches == NowPlayingRestartPolicy.maxQuickFailures, "a helper that always dies at once is relaunched a bounded number of times")
        }

        // Idle / running energy checks (pure logic behind the de-duplicated work)
        do {
            // The fixed positions ignore every signal, so skipping the probes for them is safe.
            let forced: [IslandSlotOverride] = [.forceCenter, .forceRightBubble, .forceLeftPill]
            for override in IslandSlotOverride.allCases {
                check(SystemMediaMonitor.slotNeedsSignals(override) == !forced.contains(override), "slotNeedsSignals \(override.rawValue)")
            }
            for override in forced {
                let reference = SystemMediaMonitor.resolveSlot(override: override, menuBarVisible: true, audioActive: false, captureActive: false)
                var independent = true
                for menu in [false, true] {
                    for audio in [false, true] {
                        for capture in [false, true] {
                            if SystemMediaMonitor.resolveSlot(override: override, menuBarVisible: menu, audioActive: audio, captureActive: capture) != reference {
                                independent = false
                            }
                        }
                    }
                }
                check(independent, "\(override.rawValue) ignores menu bar / audio / camera signals")
            }
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: false)
                  != SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: false, captureActive: false),
                  "automatic does depend on the signals, so it keeps polling")
            check(SystemMediaMonitor.resolveSlot(override: .alwaysYieldWhenMediaActive, menuBarVisible: true, audioActive: true, captureActive: false)
                  != SystemMediaMonitor.resolveSlot(override: .alwaysYieldWhenMediaActive, menuBarVisible: true, audioActive: false, captureActive: false),
                  "always-yield depends on the signals, so it keeps polling")
            check(SystemMediaMonitor.pollInterval == 1.0, "media poll stays once a second")
            check(SystemMediaMonitor.pollTolerance > 0 && SystemMediaMonitor.pollTolerance <= SystemMediaMonitor.pollInterval * 0.1 + 1e-9, "media poll tolerance is at most 10%")

            // Island hit panel only reacts when "session active" flips, not on every tick.
            check(!TimerStore.hasActiveSession(isRunning: false, elapsedSeconds: 0), "idle: no active session")
            check(TimerStore.hasActiveSession(isRunning: true, elapsedSeconds: 0), "just started: active")
            check(TimerStore.hasActiveSession(isRunning: false, elapsedSeconds: 12.5), "paused mid-way: active")
            check(TimerStore.hasActiveSession(isRunning: true, elapsedSeconds: 300), "running: active")
            let ticks: [TimeInterval] = stride(from: 0.25, through: 10, by: 0.25).map { $0 }
            var flips = 0
            var last = TimerStore.hasActiveSession(isRunning: true, elapsedSeconds: 0)
            for e in ticks {
                let now = TimerStore.hasActiveSession(isRunning: true, elapsedSeconds: e)
                if now != last { flips += 1 }
                last = now
            }
            check(flips == 0, "40 running ticks never change the island's collapsed state")

            check(TimerStore.tickInterval == 1.0, "timer ticks once a second with 1s linear ring animation")
            check(TimerStore.tickTolerance > 0 && TimerStore.tickTolerance <= TimerStore.tickInterval * 0.1 + 1e-9, "timer tolerance is at most 10% of a tick")

            check(UsageCoordinator.refreshTolerance(intervalSeconds: 180) == 10, "usage refresh tolerance caps at 10s")
            check(UsageCoordinator.refreshTolerance(intervalSeconds: 60) == 6, "usage refresh tolerance is 10% of a short interval")
            check(UsageCoordinator.refreshTolerance(intervalSeconds: 0) == 0 && UsageCoordinator.refreshTolerance(intervalSeconds: -5) == 0, "usage refresh tolerance never negative")

            // Instance and static forms agree; reset / skip log the time up to the moment pressed.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            check(store.hasActiveSession == TimerStore.hasActiveSession(isRunning: store.isRunning, elapsedSeconds: store.elapsedSeconds), "instance hasActiveSession matches static (idle)")
            store.setMode(.stopwatch)
            store.start()
            check(store.hasActiveSession == TimerStore.hasActiveSession(isRunning: store.isRunning, elapsedSeconds: store.elapsedSeconds), "instance hasActiveSession matches static (running)")
            store.simulateElapsed(61)
            let before = store.sessions.count
            store.reset()
            check(store.sessions.count == before + 1 && store.sessions.last?.durationSeconds == 61, "reset while running logs the stopwatch time")
            check(!store.isRunning && store.elapsedSeconds == 0 && !store.hasActiveSession, "reset while running clears the session")

            store.setMode(.pomodoro)
            store.start()
            store.simulateElapsed(120)
            let beforeSkip = store.sessions.count
            store.skipPhase()
            check(store.sessions.count == beforeSkip + 1 && store.sessions.last?.durationSeconds == 120, "skip while running logs the focus time")
            check(!store.isRunning && store.elapsedSeconds == 0, "skip while running stops the timer")
        }
    }
}
