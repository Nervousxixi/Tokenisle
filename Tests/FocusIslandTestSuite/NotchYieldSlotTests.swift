import Foundation
import CoreGraphics
import TokenisleCore

/// 054: the island moves to the yield bubble (instead of hiding) while the system shows an
/// activity in the notch; the Bluetooth signals are merged; diagnostics carry milliseconds.
extension TokenisleTestRunner {
    static func runNotchYieldSlotTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        let airPods = AudioOutputDeviceInfo(uid: "AP-1", transportType: 0x626C_7565) // 'blue'
        let beats = AudioOutputDeviceInfo(uid: "BT-2", transportType: 0x626C_6561) // 'blea'
        let speakers = AudioOutputDeviceInfo(uid: "BuiltInSpeakerDevice", transportType: 0x626C_746E) // 'bltn'
        let usb = AudioOutputDeviceInfo(uid: "USB-DAC", transportType: 0x7573_6220) // 'usb '
        let t0 = Date(timeIntervalSince1970: 3_000_000)

        // MARK: Bluetooth signal merge (first signal wins, the rest are dropped)
        do {
            var m = BluetoothConnectMerger()
            check(m.ingestDefaultOutput(airPods, at: t0).isEmpty, "merge: no trigger before the baseline device list")
            check(m.ingestDeviceList([speakers, airPods], at: t0).isEmpty, "merge: the first device list is the baseline (AirPods connected at launch are not new)")
            check(m.ingestDefaultOutput(airPods, at: t0.addingTimeInterval(1)).isEmpty, "merge: switching output to already-connected AirPods is not a connection")

            var fresh = BluetoothConnectMerger()
            _ = fresh.ingestDeviceList([speakers], at: t0)
            check(fresh.ingestDefaultOutput(airPods, at: t0.addingTimeInterval(1)) == ["AP-1"], "merge: default output switching to new AirPods triggers")
            check(fresh.ingestDeviceList([speakers, airPods], at: t0.addingTimeInterval(1.05)).isEmpty, "merge: the device list for the same AirPods right after is dropped")
            check(fresh.ingestDefaultOutput(airPods, at: t0.addingTimeInterval(1.1)).isEmpty, "merge: a repeated default-output signal is dropped")

            var listFirst = BluetoothConnectMerger()
            _ = listFirst.ingestDeviceList([speakers], at: t0)
            check(listFirst.ingestDeviceList([speakers, airPods], at: t0.addingTimeInterval(1)) == ["AP-1"], "merge: device list gaining AirPods triggers")
            check(listFirst.ingestDefaultOutput(airPods, at: t0.addingTimeInterval(1.2)).isEmpty, "merge: default output after the device list is dropped")
            check(listFirst.ingestDefaultOutput(usb, at: t0.addingTimeInterval(2)).isEmpty, "merge: a USB default output never triggers")
            check(listFirst.ingestDeviceList([speakers, usb, airPods], at: t0.addingTimeInterval(2)).isEmpty, "merge: a new USB device never triggers")
            check(listFirst.ingestDefaultOutput(nil, at: t0.addingTimeInterval(2)).isEmpty, "merge: no default output, no trigger")
            check(listFirst.ingestDeviceList([speakers, airPods, beats], at: t0.addingTimeInterval(3)) == ["BT-2"], "merge: a second Bluetooth device triggers on its own")

            // Drop and reconnect.
            _ = listFirst.ingestDeviceList([speakers], at: t0.addingTimeInterval(3.5))
            check(listFirst.ingestDeviceList([speakers, airPods], at: t0.addingTimeInterval(3.8)).isEmpty, "merge: AirPods dropping and coming back within 3s do not trigger twice")
            _ = listFirst.ingestDeviceList([speakers], at: t0.addingTimeInterval(10))
            check(listFirst.ingestDeviceList([speakers, airPods], at: t0.addingTimeInterval(20)) == ["AP-1"], "merge: AirPods reconnecting later trigger again")
            check(BluetoothConnectMerger.dedupeWindow == 3, "merge: dedupe window is 3s")
        }

        // MARK: Slot while yielding (all overrides, three screen types)
        do {
            let overrides = IslandSlotOverride.allCases
            for o in overrides {
                for (audio, capture) in [(false, false), (true, false), (false, true), (true, true)] {
                    let base = SystemMediaMonitor.resolveSlot(override: o, menuBarVisible: true, audioActive: audio, captureActive: capture)
                    check(NotchYieldPolicy.slot(base: base, reason: nil, screenHasCutout: true) == base, "yield slot: nothing in the notch keeps \(o.rawValue) / \(base.rawValue)")
                    check(NotchYieldPolicy.slot(base: base, reason: .bluetoothAudio, screenHasCutout: true) == .rightYieldBubble, "yield slot: AirPods on a notch screen move \(o.rawValue) (audio \(audio), camera \(capture)) to the yield bubble")
                    check(NotchYieldPolicy.slot(base: base, reason: .systemWindow, screenHasCutout: true) == .rightYieldBubble, "yield slot: a notch window moves \(o.rawValue) to the yield bubble")
                    check(NotchYieldPolicy.slot(base: base, reason: .bluetoothAudio, screenHasCutout: false) == base, "yield slot: no cutout, Bluetooth alone keeps \(o.rawValue) where it is")
                    check(NotchYieldPolicy.slot(base: base, reason: .systemWindow, screenHasCutout: false) == .rightYieldBubble, "yield slot: no cutout, a window seen at the top centre still moves \(o.rawValue)")
                }
            }
            // Fixed setting comes back once the activity is over.
            let fixed = SystemMediaMonitor.resolveSlot(override: .forceLeftPill, menuBarVisible: true, audioActive: false, captureActive: false)
            check(NotchYieldPolicy.slot(base: fixed, reason: nil, screenHasCutout: true) == .leftCompactPill, "yield slot: after the activity a fixed left pill is restored")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: false) == .rightSecondaryMusic, "music still resolves to the music bubble")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: false, captureActive: true) == .rightSecondaryCamera, "FaceTime still resolves to the camera bubble")
        }

        // MARK: Yield bubble geometry on classic notch, pill cutout and no cutout
        do {
            let panel = DynamicIslandGeometry.fixedCanvasSize
            let midX = panel.width * 0.5
            let styles: [(String, IslandPresentationStyle, CutoutStyle)] = [
                ("classic notch", .legacyNotch, .notch),
                ("pill cutout", .floatingPill, .dynamicIsland),
                ("no cutout", .floatingPill, .none),
            ]
            let d = DynamicIslandGeometry.rightBubbleDiameter
            let musicX = DynamicIslandGeometry.rightBubbleMusicOffsetX
            let legacyX = DynamicIslandGeometry.notchYieldLegacyBubbleOffsetX
            check(legacyX == 170, "classic notch: yield bubble centre is 170pt right of the cutout (184/2 + 44 + 10 + 7.5 + 16.5)")
            let legacyShapeRight = DynamicIslandGeometry.legacyNotchMinCutoutWidth * 0.5 + DynamicIslandGeometry.legacyNotchEarWidthTimer + DynamicIslandGeometry.legacyNotchCollapsedTopFillet
            check(legacyX - d * 0.5 - legacyShapeRight == DynamicIslandGeometry.nativeIslandGap, "classic notch: gap from the collapsed notch shape equals the music bubble's 7.5pt gap")
            for (name, style, cutout) in styles {
                let primary = CGSize(width: 290, height: 32)
                let offset = style == .legacyNotch ? legacyX : musicX
                let drawn = DynamicIslandGeometry.collapsedDrawnSize(slotMode: .rightYieldBubble, primarySize: primary, presentationStyle: style, cutoutStyle: cutout)
                check(drawn == CGSize(width: d, height: d), "\(name): yield bubble is a 33pt circle")
                check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightYieldBubble, presentationStyle: style, cutoutStyle: cutout) == offset, "\(name): yield bubble sits where the music bubble sits (classic notch: music gap from the notch shape)")
                let top = DynamicIslandGeometry.collapsedTopInset(slotMode: .rightYieldBubble, presentationStyle: style, cutoutStyle: cutout)
                check(top >= 0 && top + d <= 40, "\(name): yield bubble stays inside the menu bar height")
                let hit = DynamicIslandGeometry.activeHitRectInPanel(presentationStyle: style, cutoutStyle: cutout, visualState: .collapsed, slotMode: .rightYieldBubble, panelSize: panel, collapsedSize: primary)
                check(!hit.isEmpty && abs(hit.midX - (midX + offset)) < 0.01 && hit.width <= d + 5, "\(name): yield bubble hit rect is over the bubble")
                let hidden = DynamicIslandGeometry.activeHitRectInPanel(presentationStyle: style, cutoutStyle: cutout, visualState: .hidden, slotMode: .rightYieldBubble, panelSize: panel, collapsedSize: primary)
                check(hidden.isEmpty, "\(name): a hidden island has nothing to wake from during a system notch activity")
                // Coffee cup: on the right of the bubble, still inside the canvas.
                check(KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightYieldBubble, presentationStyle: style, cutoutStyle: cutout), "\(name): cup sits right of the yield bubble, away from the system activity")
                let cupOuter = offset + d * 0.5 + 6 + 18 // gap + cup diameter (KeepAwakeIndicator)
                check(cupOuter + 4 <= panel.width * 0.5, "\(name): yield bubble and its cup fit inside the canvas")
                // Back in the centre the classic notch is the notch again.
                if style == .legacyNotch {
                    check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .centerPrimary, presentationStyle: style, cutoutStyle: cutout) == 0 && DynamicIslandGeometry.collapsedDrawnSize(slotMode: .centerPrimary, primarySize: primary, presentationStyle: style, cutoutStyle: cutout) == primary, "classic notch: after the activity the island is the centred notch again")
                    check(!KeepAwakePolicy.indicatorOnTrailing(slotMode: .centerPrimary, presentationStyle: style, cutoutStyle: cutout), "classic notch: cup back on the left once centred")
                    check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, presentationStyle: style, cutoutStyle: cutout) == 0, "classic notch: music still does not move the island (no system music island there)")
                }
            }
            check(DynamicIslandGeometry.collapsedHitLayerOffset(for: .rightYieldBubble) == 1, "yield bubble hit panel sits under the system notch layer (mainMenu + 1)")
            check(DynamicIslandGeometry.cardTopInset(slotMode: .rightYieldBubble, presentationStyle: .legacyNotch) == 0, "classic notch cards start at the top edge in any slot")
            check(IslandSlotMode.rightYieldBubble.isNotchYieldBubble && !IslandSlotMode.rightSecondaryMusic.isNotchYieldBubble, "only the yield slot is the yield bubble")
        }

        // MARK: Yield bubble == music bubble, item by item (pill cutout; no cutout uses the same bubble)
        do {
            let panel = DynamicIslandGeometry.fixedCanvasSize
            let primary = CGSize(width: 135, height: 33)
            typealias G = DynamicIslandGeometry
            func parts(_ slot: IslandSlotMode, _ cutout: CutoutStyle) -> (CGSize, CGFloat, CGFloat, CGRect) {
                (G.collapsedDrawnSize(slotMode: slot, primarySize: primary, presentationStyle: .floatingPill, cutoutStyle: cutout),
                 G.collapsedOffsetX(slotMode: slot, presentationStyle: .floatingPill, cutoutStyle: cutout),
                 G.collapsedTopInset(slotMode: slot, presentationStyle: .floatingPill, cutoutStyle: cutout),
                 G.activeHitRectInPanel(presentationStyle: .floatingPill, cutoutStyle: cutout, visualState: .collapsed, slotMode: slot, panelSize: panel, collapsedSize: primary))
            }
            let music = parts(.rightSecondaryMusic, .dynamicIsland)
            let yield = parts(.rightYieldBubble, .dynamicIsland)
            check(yield.0 == music.0, "pill cutout: yield bubble size == music bubble size")
            check(yield.1 == music.1 && yield.1 == G.rightBubbleMusicOffsetX, "pill cutout: yield bubble offset == music bubble offset (89pt)")
            check(yield.2 == music.2, "pill cutout: yield bubble top inset == music bubble top inset")
            check(yield.3 == music.3, "pill cutout: yield bubble hit rect == music bubble hit rect")
            check(KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightYieldBubble, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland) == KeepAwakePolicy.indicatorOnTrailing(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland), "pill cutout: cup on the same side as with the music bubble")
            // No cutout: music never becomes a bubble there, so the yield bubble is the music
            // bubble's circle at the music bubble's offset, at the no-cutout top inset.
            let noCut = parts(.rightYieldBubble, .none)
            check(noCut.0 == music.0 && noCut.1 == music.1, "no cutout: yield bubble size and offset == music bubble")
            check(noCut.2 == G.collapsedTopInset(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .none), "no cutout: yield bubble top inset == the music slot's top inset there")
            check(noCut.3.minX == music.3.minX && noCut.3.width == music.3.width, "no cutout: yield bubble hit rect has the music bubble's x and width")
        }

        // MARK: Diagnostics with milliseconds
        do {
            let stamp = NotchYieldPolicy.diagnosticTimestamp(Date(timeIntervalSince1970: 1_797_000_738.123))
            check(stamp.hasSuffix(".123Z") && stamp.count == 24, "diag: timestamp is ISO 8601 UTC with milliseconds (\(stamp))")
            check(NotchYieldPolicy.milliseconds(from: t0, to: t0.addingTimeInterval(0.0374)) == 37, "diag: elapsed milliseconds are rounded")
            check(NotchYieldPolicy.milliseconds(from: t0, to: t0.addingTimeInterval(-1)) == 0, "diag: elapsed milliseconds never go negative")
            check(NotchYieldPolicy.triggerLine(timestamp: "T", event: "start", source: "bluetooth.defaultOutput", detail: "newBluetoothOutputs=1") == "T trigger start source=bluetooth.defaultOutput newBluetoothOutputs=1", "diag: trigger line")
            check(NotchYieldPolicy.triggerLine(timestamp: "T", event: "end", source: "bluetooth.timer") == "T trigger end source=bluetooth.timer", "diag: trigger line without detail")
            check(NotchYieldPolicy.slotAppliedLine(timestamp: "T", from: .centerPrimary, to: .rightYieldBubble, triggerSource: "bluetooth.deviceList", elapsedMs: 12) == "T slot applied centerPrimary -> rightYieldBubble (move to side bubble) +12ms since trigger bluetooth.deviceList", "diag: move-aside line carries the delay since the trigger")
            check(NotchYieldPolicy.slotAppliedLine(timestamp: "T", from: .rightYieldBubble, to: .leftCompactPill, triggerSource: "bluetooth.timer", elapsedMs: 3).contains("(back from side bubble) +3ms since trigger bluetooth.timer"), "diag: back line carries the delay since the end trigger")
            check(NotchYieldPolicy.slotAppliedLine(timestamp: "T", from: .centerPrimary, to: .rightYieldBubble, triggerSource: nil, elapsedMs: nil) == "T slot applied centerPrimary -> rightYieldBubble (move to side bubble)", "diag: no trigger known, no delay")
        }

        // MARK: Distributed notification sniffer (diagnostics only, names only)
        do {
            check(DistributedNotificationSniffer.isInteresting("com.apple.focus.state-changed"), "sniff: Focus-looking names are kept")
            check(DistributedNotificationSniffer.isInteresting("com.apple.BluetoothAudioAgent.connected"), "sniff: Bluetooth / audio names are kept (case-insensitive)")
            check(DistributedNotificationSniffer.isInteresting("com.apple.controlcenter.something"), "sniff: Control Center names are kept")
            check(!DistributedNotificationSniffer.isInteresting("com.apple.Safari.bookmarksChanged"), "sniff: unrelated names are skipped")
            var s = DistributedNotificationSniffer(maxLines: 2)
            check(s.shouldRecord("com.apple.focus.a", at: t0), "sniff: first sighting is written")
            check(!s.shouldRecord("com.apple.focus.a", at: t0.addingTimeInterval(0.5)), "sniff: the same name within 1s is skipped")
            check(s.shouldRecord("com.apple.focus.a", at: t0.addingTimeInterval(1.5)), "sniff: the same name after 1s is written again")
            check(!s.shouldRecord("com.apple.dnd.b", at: t0.addingTimeInterval(2)), "sniff: stops at the per-launch cap")
            check(DistributedNotificationSniffer.line(timestamp: "T", name: "com.apple.focus.a") == "T distnote name=com.apple.focus.a", "sniff: the line holds the name only")
        }
    }
}
