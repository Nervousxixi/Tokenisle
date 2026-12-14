import Foundation
import TokenisleCore

/// Classic notch (`.legacyNotch`) regressions on the two hardware sizes: MacBook Air (32pt safe
/// area, 184pt notch) and 14"/16" MacBook Pro (38pt safe area, 200pt notch). Covers the flush
/// collapsed height, the centered notch gap with symmetric ears, waking a hidden island whatever
/// the slot, and card clearance below the notch.
extension TokenisleTestRunner {
    static func runClassicNotchTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        func notchGeometry(screen: CGSize, safeAreaTop: CGFloat, cutoutWidth: CGFloat) -> DynamicIslandGeometry {
            let side = (screen.width - cutoutWidth) * 0.5
            let y = screen.height - safeAreaTop
            return DynamicIslandGeometry(
                screenFrame: CGRect(origin: .zero, size: screen),
                safeAreaTop: safeAreaTop,
                auxLeftRect: CGRect(x: 0, y: y, width: side, height: safeAreaTop),
                auxRightRect: CGRect(x: side + cutoutWidth, y: y, width: side, height: safeAreaTop)
            )
        }

        let panelSize = DynamicIslandGeometry.fixedCanvasSize
        let midX = panelSize.width * 0.5
        let fillet = DynamicIslandGeometry.legacyNotchCollapsedTopFillet

        let devices: [(name: String, screen: CGSize, safeAreaTop: CGFloat, cutoutWidth: CGFloat)] = [
            ("MacBook Air", CGSize(width: 1470, height: 956), 32, 184),
            ("MacBook Pro", CGSize(width: 1512, height: 982), 38, 200)
        ]

        for device in devices {
            let name = device.name
            let top = device.safeAreaTop
            let geo = notchGeometry(screen: device.screen, safeAreaTop: top, cutoutWidth: device.cutoutWidth)

            check(geo.cutoutStyle == .notch && geo.presentationStyle == .legacyNotch, "\(name): wide cutout is a classic notch")
            check(abs(geo.cutoutWidth - device.cutoutWidth) < 0.01 && abs(geo.legacyNotchWidth - device.cutoutWidth) < 0.01, "\(name): notch gap is the hardware cutout width")

            // 1. Flush height: exactly the safe area, no overhang below the menu bar.
            for usageOnly in [false, true] {
                let size = geo.collapsedPrimarySize(presentationStyle: .legacyNotch, usageOnly: usageOnly)
                check(size.height == top, "\(name): collapsed notch is flush with the \(Int(top))pt menu bar (usageOnly \(usageOnly))")

                // 2. Symmetric ears: | fillet | ear | notch | ear | fillet |.
                let ear = DynamicIslandGeometry.legacyNotchEarWidth(usageOnly: usageOnly)
                check(abs(size.width - (device.cutoutWidth + (ear + fillet) * 2)) < 0.01, "\(name): collapsed width is notch + two equal ears + two fillets (usageOnly \(usageOnly))")
                let sideWidth = (size.width - geo.legacyNotchWidth) * 0.5
                check(abs(sideWidth - (ear + fillet)) < 0.01 && ear >= 40, "\(name): each side keeps a full ear past the concave top corner (usageOnly \(usageOnly))")
                if !usageOnly {
                    check(size.width <= geo.legacyNotchWidth + 108, "\(name): the timer notch adds at most 54pt per side, so menu bar items beside it stay visible")
                }

                // The drawn shape is centered on the cutout in every slot, so the reserved gap
                // lands exactly on the hardware notch. (The yield bubble, the one slot that moves
                // aside on a classic notch, is covered in NotchYieldTests.)
                for slot in IslandSlotMode.allCases where !slot.isNotchYieldBubble {
                    let drawn = DynamicIslandGeometry.collapsedDrawnSize(slotMode: slot, primarySize: size, presentationStyle: .legacyNotch, cutoutStyle: .notch)
                    let offsetX = DynamicIslandGeometry.collapsedOffsetX(slotMode: slot, presentationStyle: .legacyNotch, cutoutStyle: .notch)
                    let hit = DynamicIslandGeometry.activeHitRectInPanel(
                        presentationStyle: .legacyNotch,
                        cutoutStyle: .notch,
                        visualState: .collapsed,
                        slotMode: slot,
                        panelSize: panelSize,
                        collapsedSize: size
                    )
                    check(drawn == size && offsetX == 0 && abs(hit.midX - midX) < 0.01, "\(name): collapsed notch stays centered in slot \(slot.rawValue) (usageOnly \(usageOnly))")

                    let canvas = geo.fixedCanvasRect()
                    let gapMinX = canvas.minX + midX + offsetX - drawn.width * 0.5 + sideWidth
                    check(abs(gapMinX - geo.cutoutRect.minX) < 0.01 && abs(gapMinX + geo.legacyNotchWidth - geo.cutoutRect.maxX) < 0.01, "\(name): reserved gap sits exactly over the hardware notch in slot \(slot.rawValue) (usageOnly \(usageOnly))")

                    // The hit area must not reach below the menu bar into window title bars.
                    check(abs(hit.minY - (panelSize.height - top)) < 0.01 && abs(hit.maxY - panelSize.height) < 0.01, "\(name): collapsed hit rect is flush, 0pt below the notch, in slot \(slot.rawValue) (usageOnly \(usageOnly))")
                }
            }

            // 4. Hidden island wakes from the notch whatever the slot (no system island exists here),
            // except while a system activity is in the notch (yield bubble: see NotchYieldTests).
            let collapsed = geo.collapsedPrimarySize(presentationStyle: .legacyNotch, usageOnly: false)
            for slot in IslandSlotMode.allCases where !slot.isNotchYieldBubble {
                let wake = DynamicIslandGeometry.activeHitRectInPanel(
                    presentationStyle: .legacyNotch,
                    cutoutStyle: .notch,
                    visualState: .hidden,
                    slotMode: slot,
                    panelSize: panelSize,
                    collapsedSize: collapsed
                )
                check(!wake.isEmpty && wake.contains(CGPoint(x: midX, y: panelSize.height - top * 0.5)), "\(name): hidden classic notch wakes from the center in slot \(slot.rawValue)")
                check(abs(wake.midX - midX) < 0.01 && wake.width <= geo.legacyNotchWidth + 0.01, "\(name): hidden wake rect stays inside the hardware notch footprint in slot \(slot.rawValue)")
                check(abs(wake.minY - (panelSize.height - top)) < 0.01, "\(name): hidden wake rect does not reach below the notch in slot \(slot.rawValue)")

                let keepAlive = DynamicIslandGeometry.hoverKeepAliveRectInPanel(
                    presentationStyle: .legacyNotch,
                    cutoutStyle: .notch,
                    visualState: .hidden,
                    slotMode: slot,
                    panelSize: panelSize,
                    collapsedSize: collapsed
                )
                check(keepAlive == wake, "\(name): hidden hover rect matches the wake rect in slot \(slot.rawValue)")
            }

            // 5. Card clearance below the notch.
            let clearance = DynamicIslandGeometry.legacyNotchTopClearance(safeAreaTop: top)
            check(clearance == top, "\(name): card clearance equals the \(Int(top))pt notch height")

            for (showTimer, showUsage) in [(true, true), (true, false), (false, true)] {
                let pill = DynamicIslandGeometry.compactCardSize(showTimer: showTimer, showUsage: showUsage)
                let notch = DynamicIslandGeometry.compactCardSize(showTimer: showTimer, showUsage: showUsage, presentationStyle: .legacyNotch, safeAreaTop: top)
                check(notch.height == pill.height + clearance && notch.width == pill.width, "\(name): compact card (timer \(showTimer), usage \(showUsage)) adds exactly the notch clearance")
            }
            let completion = DynamicIslandGeometry.completionCardSize(presentationStyle: .legacyNotch, safeAreaTop: top)
            check(completion.height == DynamicIslandGeometry.completionCardSize.height + clearance, "\(name): completion card adds exactly the notch clearance")

            let compact = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true, presentationStyle: .legacyNotch, safeAreaTop: top)
            for slot in IslandSlotMode.allCases {
                let cardHit = DynamicIslandGeometry.activeHitRectInPanel(
                    presentationStyle: .legacyNotch,
                    cutoutStyle: .notch,
                    visualState: .compact,
                    slotMode: slot,
                    panelSize: panelSize,
                    collapsedSize: collapsed,
                    compactSize: compact
                )
                check(abs(cardHit.maxY - panelSize.height) < 0.01 && abs(cardHit.midX - midX) < 0.01 && abs(cardHit.width - (compact.width + 24)) < 0.01, "\(name): compact card starts at the top edge, centered, in slot \(slot.rawValue)")
                // Rows below the clearance band are fully below the notch.
                check(cardHit.height - clearance >= 124, "\(name): compact card keeps its full content height below the notch in slot \(slot.rawValue)")
            }

            // Full dashboard: 18pt all-round padding + the extra top padding put the first row a
            // fixed small gap below the notch, without stacking two full paddings.
            let basePadding: CGFloat = 18
            let firstRow = basePadding + DynamicIslandGeometry.legacyNotchDashboardTopPadding(safeAreaTop: top, basePadding: basePadding)
            check(firstRow == clearance + DynamicIslandGeometry.legacyNotchDashboardGap, "\(name): dashboard first row sits \(Int(DynamicIslandGeometry.legacyNotchDashboardGap))pt below the notch")
            let firstRowUsage = basePadding + DynamicIslandGeometry.legacyNotchDashboardTopPadding(safeAreaTop: top, basePadding: basePadding, usageOnly: true)
            check(firstRowUsage == clearance + DynamicIslandGeometry.legacyNotchDashboardGapUsageOnly, "\(name): usage-only header sits \(Int(DynamicIslandGeometry.legacyNotchDashboardGapUsageOnly))pt below the notch")
            // The OLED dashboard starts 18 + 28 = 46pt down and its height limit fits five or six
            // platforms; the classic notch must not start lower than that.
            check(firstRow > clearance && firstRowUsage > clearance && firstRow <= 46 && firstRowUsage <= 46, "\(name): dashboard clears the notch without using more top space than the OLED layout")

            let tallest = DynamicIslandGeometry.expandedCardHeightRange.upperBound
            let expandedHit = DynamicIslandGeometry.activeHitRectInPanel(
                presentationStyle: .legacyNotch,
                cutoutStyle: .notch,
                visualState: .expanded,
                slotMode: .rightSecondaryCamera,
                panelSize: panelSize,
                collapsedSize: collapsed,
                expandedHeight: tallest
            )
            check(expandedHit.minY >= 0 && abs(expandedHit.maxY - panelSize.height) < 0.01, "\(name): tallest dashboard (five or six platforms) fits the canvas from the top edge")
        }

        // The style can be forced on a display without a wide notch: the gap falls back to 184pt.
        do {
            let oled = notchGeometry(screen: CGSize(width: 1512, height: 993), safeAreaTop: 40, cutoutWidth: 59)
            check(oled.cutoutStyle == .dynamicIsland && oled.legacyNotchWidth == DynamicIslandGeometry.legacyNotchMinCutoutWidth, "forced classic notch on a narrow cutout reserves the 184pt minimum gap")
            let forced = oled.collapsedPrimarySize(presentationStyle: .legacyNotch, usageOnly: false)
            check(forced.height == 40 && abs(forced.width - 292) < 0.01, "forced classic notch is flush with the safe area and 292pt wide (was 332pt)")

            let noCutout = DynamicIslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0, auxLeftRect: nil, auxRightRect: nil)
            check(noCutout.collapsedPrimarySize(presentationStyle: .legacyNotch, usageOnly: false).height == 32, "forced classic notch floors at 32pt without a safe area")
            check(DynamicIslandGeometry.legacyNotchDashboardTopPadding(safeAreaTop: 0) == 22, "dashboard top padding floors with the 32pt clearance")
        }

        // The OLED floating pill keeps yielding to a system island while hidden.
        do {
            for slot in IslandSlotMode.allCases where slot != .centerPrimary {
                let rect = DynamicIslandGeometry.activeHitRectInPanel(visualState: .hidden, slotMode: slot, panelSize: panelSize)
                check(rect.isEmpty, "floating pill hidden beside a system island still has no wake rect (\(slot.rawValue))")
            }
            check(!DynamicIslandGeometry.activeHitRectInPanel(visualState: .hidden, slotMode: .centerPrimary, panelSize: panelSize).isEmpty, "floating pill hidden in the center still wakes")
            let pillHit = DynamicIslandGeometry.activeHitRectInPanel(visualState: .collapsed, slotMode: .centerPrimary, panelSize: panelSize)
            check(abs(pillHit.height - (DynamicIslandGeometry.primaryPillTopInset + DynamicIslandGeometry.primaryPillHeight + DynamicIslandGeometry.collapsedHitMargin)) < 0.01, "floating pill keeps its 2pt hit margin below")
        }
    }
}
