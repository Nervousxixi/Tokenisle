import Foundation
import CoreGraphics
import TokenisleCore

/// System notch activities (AirPods connecting and other notch HUDs): which windows count, the
/// enter / exit debounce, the Bluetooth fallback timer, and that music / FaceTime slots are untouched.
extension TokenisleTestRunner {
    static func runNotchYieldTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // A 1512×982 notch MacBook as the primary display (Quartz coordinates, top-left origin).
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchCutout = CGRect(x: 756 - 92.5, y: 0, width: 185, height: 32)
        let notch = NotchRegion(cutoutRect: notchCutout, screenRect: screen, hostsSystemMediaIslands: false)
        // A Dynamic-Island-style cutout that hosts the system Music / camera islands.
        let pillCutout = CGRect(x: 756 - 50, y: 0, width: 100, height: 32)
        let pill = NotchRegion(cutoutRect: pillCutout, screenRect: screen, hostsSystemMediaIslands: true)
        // No cutout at all: the 60pt stand-in at the top centre.
        let flat = NotchRegion(cutoutRect: CGRect(x: 726, y: 4, width: 60, height: 30), screenRect: screen, hostsSystemMediaIslands: false)
        let ownPID: Int32 = 4242

        func win(_ owner: String, pid: Int32 = 100, layer: Int = 26, alpha: Double = 1,
                 x: CGFloat, y: CGFloat = 0, w: CGFloat, h: CGFloat = 38) -> NotchWindowSample {
            NotchWindowSample(ownerName: owner, ownerPID: pid, layer: layer, alpha: alpha,
                              bounds: CGRect(x: x, y: y, width: w, height: h))
        }

        // AirPods-style widened notch: icon on the left, battery ring on the right, ~340pt wide.
        let airPods = win("MenuBarAgent", x: 756 - 170, w: 340)
        check(NotchActivityDetector.isActivityWindow(airPods, region: notch, ownPID: ownPID), "AirPods-style widened notch window counts on a notch screen")
        check(NotchActivityDetector.isActivityWindow(airPods, region: pill, ownPID: ownPID), "AirPods-style widened window counts on a pill-cutout screen")
        check(NotchActivityDetector.isActivityWindow(airPods, region: flat, ownPID: ownPID), "AirPods-style window counts on a screen without a cutout")
        let controlCenterHUD = win("Control Center", layer: 101, x: 756 - 120, w: 240, h: 60)
        check(NotchActivityDetector.isActivityWindow(controlCenterHUD, region: notch, ownPID: ownPID), "other system HUD at the notch counts whatever its owner")

        // The whole menu bar is not an activity.
        let menuBar = win("Window Server", layer: 24, x: 0, w: 1512, h: 37)
        check(!NotchActivityDetector.isActivityWindow(menuBar, region: notch, ownPID: ownPID), "full-width menu bar does not count")
        let wideBar = win("SomeApp", layer: 25, x: 0, w: 1400, h: 37)
        check(!NotchActivityDetector.isActivityWindow(wideBar, region: notch, ownPID: ownPID), "a window wider than 60% of the screen does not count")
        // Tokenisle's own windows are not an activity.
        let ownIsland = win("Tokenisle", pid: ownPID, layer: 27, x: 756 - 149, w: 298)
        check(!NotchActivityDetector.isActivityWindow(ownIsland, region: notch, ownPID: ownPID), "Tokenisle's own island window does not count")
        check(NotchActivityDetector.topCenterWindows([ownIsland, airPods], region: notch, ownPID: ownPID) == [airPods], "diagnostic list leaves out Tokenisle's own windows")
        // Ignored owners, normal windows, invisible windows, tall windows, windows below the top.
        check(!NotchActivityDetector.isActivityWindow(win("Dock", x: 600, w: 300), region: notch, ownPID: ownPID), "Dock windows do not count")
        check(!NotchActivityDetector.isActivityWindow(win("WindowManager", x: 600, w: 300), region: notch, ownPID: ownPID), "WindowManager windows do not count")
        check(!NotchActivityDetector.isActivityWindow(win("Safari", layer: 0, x: 600, w: 300), region: notch, ownPID: ownPID), "ordinary app windows (layer 0) do not count")
        check(!NotchActivityDetector.isActivityWindow(win("MenuBarAgent", alpha: 0, x: 600, w: 300), region: notch, ownPID: ownPID), "a transparent system window does not count")
        check(!NotchActivityDetector.isActivityWindow(win("MenuBarAgent", x: 600, w: 300, h: 400), region: notch, ownPID: ownPID), "a tall window is a card, not a notch HUD")
        check(!NotchActivityDetector.isActivityWindow(win("Spotlight", layer: 101, x: 600, y: 200, w: 300), region: notch, ownPID: ownPID), "a window below the top edge (Spotlight) does not count")
        check(!NotchActivityDetector.isActivityWindow(win("SomeApp", layer: 101, x: 600, y: 37, w: 300), region: notch, ownPID: ownPID), "a menu opening under the menu bar does not count")
        check(!NotchActivityDetector.isActivityWindow(win("Wi-Fi", layer: 25, x: 1200, w: 30), region: notch, ownPID: ownPID), "a status item away from the centre does not count")
        check(!NotchActivityDetector.isActivityWindow(win("MenuBarAgent", x: 600, w: 150), region: notch, ownPID: ownPID), "a window that does not straddle the centre does not count")
        // On another display above the island's one: outside this screen.
        check(!NotchActivityDetector.isActivityWindow(win("MenuBarAgent", x: 586, y: -1080, w: 340), region: notch, ownPID: ownPID), "a HUD on another display does not count")

        // Music / FaceTime islands on a pill-cutout screen keep the slot logic, not the yield.
        let musicIsland = win("MenuBarAgent", x: 756 - 66.5, w: 133, h: 37)
        let cameraIsland = win("MenuBarAgent", x: 756 - 66.5, w: 149, h: 37)
        check(!NotchActivityDetector.isActivityWindow(musicIsland, region: pill, ownPID: ownPID), "system Music island does not trigger a yield")
        check(!NotchActivityDetector.isActivityWindow(cameraIsland, region: pill, ownPID: ownPID), "system camera / FaceTime island does not trigger a yield")
        check(NotchActivityDetector.activityWindow(in: [menuBar, ownIsland, musicIsland], region: pill, ownPID: ownPID) == nil, "menu bar + own island + music island: nothing to yield to")
        check(NotchActivityDetector.activityWindow(in: [menuBar, ownIsland, musicIsland, airPods], region: pill, ownPID: ownPID) == airPods, "AirPods HUD found among the other windows")
        check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: false) == .rightSecondaryMusic, "music still moves the island to the right bubble")
        check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: false, captureActive: true) == .rightSecondaryCamera, "FaceTime still moves the island to the camera bubble")
        check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: true) == .leftCompactPill, "music + FaceTime still move the island to the left pill")

        // Debounce: two sightings in a row to yield, 0.5s gone to come back.
        do {
            let t0 = Date(timeIntervalSince1970: 1_000_000)
            var d = NotchYieldDebouncer()
            check(!d.record(detected: true, at: t0), "one sighting does not yield yet")
            check(d.isPendingEnter, "one sighting is pending (probe again soon)")
            check(d.record(detected: true, at: t0.addingTimeInterval(0.2)), "second sighting in a row yields")
            check(!d.isPendingEnter, "no longer pending once yielding")
            check(d.record(detected: false, at: t0.addingTimeInterval(0.4)), "gone for 0.2s: still yielding")
            check(d.isPendingExit(at: t0.addingTimeInterval(0.4)), "exit is pending until the delay is over")
            check(!d.record(detected: false, at: t0.addingTimeInterval(0.7)), "gone for 0.5s: island comes back")
            check(!d.isPendingExit(at: t0.addingTimeInterval(0.7)), "nothing pending after coming back")

            var flicker = NotchYieldDebouncer()
            flicker.record(detected: true, at: t0)
            flicker.record(detected: false, at: t0.addingTimeInterval(1))
            check(!flicker.record(detected: true, at: t0.addingTimeInterval(2)), "sightings that are not in a row do not yield")

            var stay = NotchYieldDebouncer()
            stay.record(detected: true, at: t0)
            stay.record(detected: true, at: t0.addingTimeInterval(0.3))
            stay.record(detected: false, at: t0.addingTimeInterval(0.5))
            check(stay.record(detected: true, at: t0.addingTimeInterval(0.6)), "a HUD that flickers back within the exit delay keeps the island away")
            check(NotchYieldDebouncer(enterSamples: 0).enterSamples == 1, "enterSamples is at least 1")
        }

        // Bluetooth fallback: a new Bluetooth output yields for a fixed time.
        do {
            let airPodsDev = AudioOutputDeviceInfo(uid: "AA-BB-CC:output", transportType: 0x626C_7565) // 'blue'
            let beatsLE = AudioOutputDeviceInfo(uid: "LE-1", transportType: 0x626C_6561) // 'blea'
            let speakers = AudioOutputDeviceInfo(uid: "BuiltInSpeakerDevice", transportType: 0x626C_746E) // 'bltn'
            let usb = AudioOutputDeviceInfo(uid: "USB-DAC", transportType: 0x7573_6220) // 'usb '
            check(airPodsDev.isBluetooth && beatsLE.isBluetooth && !speakers.isBluetooth && !usb.isBluetooth, "Bluetooth and Bluetooth LE transports are recognised")
            check(BluetoothAudioYield.newBluetoothDevices(knownUIDs: [], current: [speakers, airPodsDev]) == ["AA-BB-CC:output"], "newly connected AirPods are reported")
            check(BluetoothAudioYield.newBluetoothDevices(knownUIDs: ["AA-BB-CC:output"], current: [speakers, airPodsDev]).isEmpty, "already connected AirPods are not new")
            check(BluetoothAudioYield.newBluetoothDevices(knownUIDs: [], current: [speakers, usb]).isEmpty, "a new USB / built-in device does not yield")
            check(BluetoothAudioYield.bluetoothUIDs(in: [speakers, airPodsDev, beatsLE]) == ["AA-BB-CC:output", "LE-1"], "known set holds only Bluetooth UIDs")

            let t0 = Date(timeIntervalSince1970: 2_000_000)
            let until = BluetoothAudioYield.yieldDeadline(appearedAt: t0, existing: nil)
            check(abs(until.timeIntervalSince(t0) - BluetoothAudioYield.yieldDuration) < 0.001, "yield lasts the fixed duration")
            check(BluetoothAudioYield.yieldDuration == 9.0, "fixed Bluetooth yield is 9 seconds (macOS AirPods animation ~8–10s)")
            let later = BluetoothAudioYield.yieldDeadline(appearedAt: t0.addingTimeInterval(3), existing: until)
            check(abs(later.timeIntervalSince(t0) - 12) < 0.001, "a second device 3s in extends the yield to 12s")
            check(BluetoothAudioYield.yieldDeadline(appearedAt: t0.addingTimeInterval(1), existing: later) == later, "a device inside a longer running yield does not shorten it")
            check(BluetoothAudioYield.yieldDeadline(appearedAt: t0, existing: t0.addingTimeInterval(20)) == t0.addingTimeInterval(20), "a running longer yield is never shortened")

            check(NotchYieldPolicy.reason(windowYielding: false, bluetoothYieldUntil: until, now: t0.addingTimeInterval(1)) == .bluetoothAudio, "during the Bluetooth window the island yields")
            check(NotchYieldPolicy.reason(windowYielding: false, bluetoothYieldUntil: until, now: t0.addingTimeInterval(6)) == .bluetoothAudio, "6s in (052's old end) the island is still aside")
            check(NotchYieldPolicy.reason(windowYielding: false, bluetoothYieldUntil: until, now: t0.addingTimeInterval(8.9)) == .bluetoothAudio, "8.9s in: still aside")
            check(NotchYieldPolicy.reason(windowYielding: false, bluetoothYieldUntil: until, now: t0.addingTimeInterval(9)) == nil, "after 9s the island comes back")
            check(NotchYieldPolicy.reason(windowYielding: true, bluetoothYieldUntil: nil, now: t0) == .systemWindow, "a detected notch window yields")
            check(NotchYieldPolicy.reason(windowYielding: true, bluetoothYieldUntil: until, now: t0) == .systemWindow, "window signal is reported first")
            check(NotchYieldPolicy.reason(windowYielding: false, bluetoothYieldUntil: nil, now: t0) == nil, "nothing going on: no yield")
        }

        // Diagnostics switch and log line.
        do {
            check(!NotchYieldPolicy.diagnosticsEnabled(environment: [:]), "notch diagnostics are off by default")
            check(NotchYieldPolicy.diagnosticsEnabled(environment: ["TOKENISLE_NOTCH_DIAG": "1"]), "TOKENISLE_NOTCH_DIAG=1 turns diagnostics on")
            check(!NotchYieldPolicy.diagnosticsEnabled(environment: ["TOKENISLE_NOTCH_DIAG": "0"]), "TOKENISLE_NOTCH_DIAG=0 keeps diagnostics off")
            let line = NotchYieldPolicy.diagnosticLine(windows: [airPods], reason: .systemWindow, timestamp: "T")
            check(!line.lowercased().contains("title") && !line.contains("name="), "diagnostic window line carries no window titles")
            check(line == "T yield=systemWindow windows=MenuBarAgent[pid 100 layer 26 alpha 1.00 x 586 y 0 w 340 h 38]", "diagnostic line holds owner, pid, layer, alpha and bounds only")
            check(NotchYieldPolicy.diagnosticLine(windows: [], reason: nil, timestamp: "T") == "T yield=none windows=-", "empty diagnostic line")

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tokenisle-notch-diag-\(UUID().uuidString)")
            let log = NotchDiagnosticsLog(directory: dir)
            log.append("one")
            log.append("two")
            let text = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
            check(text == "one\ntwo\n", "diagnostic log appends lines")
        }

        // Quartz conversion used for the notch region.
        check(NotchRegion.quartzRect(fromAppKit: CGRect(x: 663.5, y: 950, width: 185, height: 32), primaryScreenHeight: 982) == CGRect(x: 663.5, y: 0, width: 185, height: 32), "AppKit cutout rect converts to Quartz top-left coordinates")

        // Enhanced Live Activity pixel-strip analyzer & opt-in policy
        do {
            // 1. Idle 60pt camera cutout centered in 360px row -> no system island
            var idleRow = [UInt8](repeating: 0, count: 360)
            for i in 150...209 { idleRow[i] = 255 }
            let idle = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(idleRow, cutoutWidth: 59)
            check(!idle.hasSystemIsland && idle.opaqueWidth == 60, "idle 60pt cutout does not trigger Live Activity yield")

            // 2. Wide 200pt iPhone Phone Call Live Activity (80...279) -> triggers yield, rightEdgeFromCenter = 99
            var callRow = [UInt8](repeating: 0, count: 360)
            for i in 80...279 { callRow[i] = 255 }
            let call = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(callRow, cutoutWidth: 59)
            check(call.hasSystemIsland && call.opaqueWidth == 200 && abs(call.rightEdgeFromCenter - 99) < 0.01, "wide 200pt phone call Live Activity is detected with exact right edge")

            // 3. Empty / all-zero row and tiny 4px noise spec
            check(!MenuBarAgentIslandAnalyzer.analyzeAlphaRow([], cutoutWidth: 59).hasSystemIsland, "empty alpha row is ignored")
            var noiseRow = [UInt8](repeating: 0, count: 360)
            for i in 10...13 { noiseRow[i] = 255 }
            let noise = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(noiseRow, cutoutWidth: 59)
            check(!noise.hasSystemIsland && noise.opaqueWidth == 0, "tiny 4px alpha spec is ignored")

            // 4. Dynamic yieldBubbleOffsetX
            check(MenuBarAgentIslandAnalyzer.yieldBubbleOffsetX(measuredRightEdge: nil, presentationStyle: .floatingPill) == DynamicIslandGeometry.rightBubbleMusicOffsetX, "nil measured edge falls back to music bubble offset")
            check(MenuBarAgentIslandAnalyzer.yieldBubbleOffsetX(measuredRightEdge: nil, presentationStyle: .legacyNotch) == DynamicIslandGeometry.notchYieldLegacyBubbleOffsetX, "nil measured edge on legacy notch falls back to legacy yield offset")
            check(abs(MenuBarAgentIslandAnalyzer.yieldBubbleOffsetX(measuredRightEdge: 99, presentationStyle: .floatingPill) - 123.0) < 0.01, "99pt right edge places bubble at 123pt")
            check(MenuBarAgentIslandAnalyzer.yieldBubbleOffsetX(measuredRightEdge: 250, presentationStyle: .floatingPill) == MenuBarAgentIslandAnalyzer.maxYieldBubbleOffsetX, "huge measured edge clamps to maxYieldBubbleOffsetX")

            // 5. Policy & geometry wiring
            let t0 = Date(timeIntervalSince1970: 2_000_000)
            check(NotchYieldPolicy.reason(windowYielding: false, pixelYielding: true, bluetoothYieldUntil: nil, now: t0) == .systemIslandPixel, "pixelYielding produces .systemIslandPixel")
            check(NotchYieldPolicy.slot(base: .leftCompactPill, reason: .systemIslandPixel, screenHasCutout: true) == .leftCompactPill, "pixel yield keeps .leftCompactPill on the left")
            check(NotchYieldPolicy.slot(base: .centerPrimary, reason: .systemIslandPixel, screenHasCutout: true) == .rightYieldBubble, "pixel yield moves .centerPrimary to .rightYieldBubble")
            check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightYieldBubble, yieldBubbleOffsetX: 123) == 123, "collapsedOffsetX uses custom yieldBubbleOffsetX when provided")

            // 6. SurfaceSettings opt-in default & round-trip
            let defaults = SurfaceSettings()
            check(!defaults.enhancedLiveActivityDetection && !defaults.effectiveEnhancedLiveActivityDetection, "enhancedLiveActivityDetection is off by default")
            var custom = SurfaceSettings()
            custom.enhancedLiveActivityDetection = true
            let round = try? JSONDecoder().decode(SurfaceSettings.self, from: JSONEncoder().encode(custom))
            check(round?.enhancedLiveActivityDetection == true, "enhancedLiveActivityDetection survives save and load")
            let legacy = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(#"{"showDynamicIsland":true}"#.utf8))
            check(legacy?.enhancedLiveActivityDetection == false, "legacy settings default enhancedLiveActivityDetection to false")

            // 7. Full-Screen black bar rejection & menuBarVisible gating
            let fullBlackRow = [UInt8](repeating: 255, count: 360)
            let fullBlack = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(fullBlackRow, cutoutWidth: 59)
            check(!fullBlack.hasSystemIsland && fullBlack.opaqueWidth == 360, "full-width 360px opaque bar is rejected as non-pill")

            var nearFullRow = [UInt8](repeating: 0, count: 360)
            for i in 1...358 { nearFullRow[i] = 255 }
            let nearFull = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(nearFullRow, cutoutWidth: 59)
            check(!nearFull.hasSystemIsland && nearFull.opaqueWidth == 358, "358px opaque bar is rejected as non-pill")

            var wideLiveRow = [UInt8](repeating: 0, count: 360)
            for i in 40...319 { wideLiveRow[i] = 255 }
            let wideLive = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(wideLiveRow, cutoutWidth: 59)
            check(wideLive.hasSystemIsland && wideLive.opaqueWidth == 280, "wide 280px Live Activity is still detected")

            check(!MenuBarAgentIslandAnalyzer.shouldRunPixelProbe(enhancedEnabled: true, menuBarVisible: false, hasHardwareCutout: true), "pixel probe is suppressed when menu bar is hidden (Full-Screen)")
            check(MenuBarAgentIslandAnalyzer.shouldRunPixelProbe(enhancedEnabled: true, menuBarVisible: true, hasHardwareCutout: true), "pixel probe runs when enhanced mode, menu bar, and cutout are active")

            check(MenuBarAgentIslandAnalyzer.pixelProbeInterval(isYielding: true, pollInterval: 1.0) == 0.4, "active yield pixel probe polls at 0.4s")
            check(MenuBarAgentIslandAnalyzer.pixelProbeInterval(isYielding: false, pollInterval: 1.0) == 0.8, "idle pixel probe polls at 0.8s on AC")
            check(MenuBarAgentIslandAnalyzer.pixelProbeInterval(isYielding: false, pollInterval: 2.0) == 2.0, "eco idle pixel probe throttles to max(pollInterval, 1.5)")

            // Multi-row alpha merge catches pills slightly above/below y=23
            var rowA = [UInt8](repeating: 0, count: 360)
            let rowB = [UInt8](repeating: 0, count: 360)
            var rowC = [UInt8](repeating: 0, count: 360)
            for i in 110...180 { rowA[i] = 255 }
            for i in 181...242 { rowC[i] = 255 }
            let merged = MenuBarAgentIslandAnalyzer.mergeAlphaRows([rowA, rowB, rowC])
            let mergedMeasure = MenuBarAgentIslandAnalyzer.analyzeAlphaRow(merged, cutoutWidth: 59)
            check(mergedMeasure.hasSystemIsland && mergedMeasure.opaqueWidth == 133, "multi-row alpha merge detects 133px pill across rows")
        }
    }
}
