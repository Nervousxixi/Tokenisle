import Foundation
import CoreGraphics
import TokenisleCore

/// 055: which window level the collapsed island (canvas + hit panel) uses per screen type and slot
/// (`IslandWindowLevelPolicy`), and the new panel / island-frame / own-window diagnostic lines.
extension TokenisleTestRunner {
    static func runYieldRenderLevelTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        typealias P = IslandWindowLevelPolicy
        let above = P.aboveSystemOffset
        let below = P.belowSystemOffset
        check(above == 3 && below == 1, "levels: above the system layer is mainMenu + 3 (27), under it mainMenu + 1 (25)")

        // MARK: Classic notch: always above the system's layer-26 window
        do {
            let centre = P.collapsedLevels(presentationStyle: .legacyNotch, slotMode: .centerPrimary, slotOverride: .automatic)
            check(centre == IslandCollapsedLevels(canvasOffset: above, hitOffset: above), "classic notch centre: canvas and hit panel at layer 27")
            let yield = P.collapsedLevels(presentationStyle: .legacyNotch, slotMode: .rightYieldBubble, slotOverride: .automatic)
            check(yield.canvasOffset == above, "classic notch yield bubble: drawn above the system layer (054 put it at 25)")
            check(yield.hitOffset == above, "classic notch yield bubble: hit panel above the system layer too (visible and clickable)")
            for slot in IslandSlotMode.allCases {
                for o in IslandSlotOverride.allCases {
                    for flag in [false, true] {
                        let l = P.collapsedLevels(presentationStyle: .legacyNotch, slotMode: slot, slotOverride: o, yieldBubbleAboveSystem: flag)
                        check(l.canvasOffset == above && l.hitOffset == above, "classic notch \(slot.rawValue) / \(o.rawValue) / flag \(flag): layer 27 for canvas and hit")
                    }
                }
            }
        }

        // MARK: Pill cutout (and no cutout): unchanged from 054 by default
        do {
            let centre = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .centerPrimary, slotOverride: .automatic)
            check(centre == IslandCollapsedLevels(canvasOffset: below, hitOffset: above), "pill centre: canvas under the system mask (25), hit panel above it (27) for taps over the cutout")
            let forced = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .centerPrimary, slotOverride: .forceCenter)
            check(forced == IslandCollapsedLevels(canvasOffset: above, hitOffset: above), "pill 'always centre': canvas and hit at 27")
            for slot in [IslandSlotMode.rightSecondaryMusic, .rightSecondaryCamera, .leftCompactPill] {
                let l = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: slot, slotOverride: .automatic)
                check(l == IslandCollapsedLevels(canvasOffset: below, hitOffset: below), "pill \(slot.rawValue): canvas and hit under the system island (25), as before")
            }
            for o in IslandSlotOverride.allCases {
                let yield = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .rightYieldBubble, slotOverride: o)
                check(yield == IslandCollapsedLevels(canvasOffset: below, hitOffset: below), "pill yield bubble / \(o.rawValue): canvas and hit both under the system activity (25) by default")
                let ab = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .rightYieldBubble, slotOverride: o, yieldBubbleAboveSystem: true)
                check(ab == IslandCollapsedLevels(canvasOffset: above, hitOffset: above), "pill yield bubble / \(o.rawValue) with TOKENISLE_YIELD_ABOVE_SYSTEM: canvas and hit both at 27")
            }
            let music = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .rightSecondaryMusic, slotOverride: .automatic, yieldBubbleAboveSystem: true)
            check(music == IslandCollapsedLevels(canvasOffset: below, hitOffset: below), "the A/B switch never touches the Music bubble")

            // Full-Screen Space with hidden menu bar: both canvas and hit panel sit at layer 27
            // (above MenuBarAgent's layer-25 opaque 1512x45 full-screen top bar) across all styles/slots/overrides.
            for style in [IslandPresentationStyle.floatingPill, .legacyNotch] {
                for slot in IslandSlotMode.allCases {
                    for o in IslandSlotOverride.allCases {
                        let fs = P.collapsedLevels(
                            presentationStyle: style,
                            slotMode: slot,
                            slotOverride: o,
                            menuBarVisible: false
                        )
                        check(fs == IslandCollapsedLevels(canvasOffset: above, hitOffset: above), "full-screen hidden menu bar \(style.rawValue) / \(slot.rawValue) / \(o.rawValue): layer 27 for canvas and hit")
                    }
                }
            }
            let restored = P.collapsedLevels(presentationStyle: .floatingPill, slotMode: .centerPrimary, slotOverride: .automatic, menuBarVisible: true)
            check(restored == IslandCollapsedLevels(canvasOffset: below, hitOffset: above), "when menu bar is visible again, pill centre returns to normal levels (25/27)")
        }

        // MARK: Same results as the pre-055 code for every slot that is not the yield bubble
        do {
            for style in [IslandPresentationStyle.legacyNotch, .floatingPill] {
                for slot in IslandSlotMode.allCases where !slot.isNotchYieldBubble {
                    for o in IslandSlotOverride.allCases {
                        let l = P.collapsedLevels(presentationStyle: style, slotMode: slot, slotOverride: o)
                        let oldCanvas = style == .legacyNotch ? 3 : (o == .forceCenter ? 3 : 1)
                        let oldHit = style == .legacyNotch ? 3 : DynamicIslandGeometry.collapsedHitLayerOffset(for: slot)
                        check(l.canvasOffset == oldCanvas && l.hitOffset == oldHit, "levels unchanged for \(style.rawValue) \(slot.rawValue) / \(o.rawValue)")
                    }
                }
            }
        }

        // MARK: A/B switch parsing
        do {
            check(!P.yieldBubbleAboveSystem(environment: [:]), "A/B switch: off by default")
            for v in ["1", "true", "YES", " on "] {
                check(P.yieldBubbleAboveSystem(environment: ["TOKENISLE_YIELD_ABOVE_SYSTEM": v]), "A/B switch: '\(v)' turns it on")
            }
            for v in ["0", "", "no", "off", "2"] {
                check(!P.yieldBubbleAboveSystem(environment: ["TOKENISLE_YIELD_ABOVE_SYSTEM": v]), "A/B switch: '\(v)' leaves it off")
            }
        }

        // MARK: Geometry the render probe measured (055 offscreen ImageRenderer run)
        do {
            let canvas = DynamicIslandGeometry.fixedCanvasSize
            for (style, cutout) in [(IslandPresentationStyle.floatingPill, CutoutStyle.dynamicIsland), (.legacyNotch, .notch), (.floatingPill, .none)] {
                let size = DynamicIslandGeometry.collapsedDrawnSize(slotMode: .rightYieldBubble, primarySize: CGSize(width: 293, height: 38), presentationStyle: style, cutoutStyle: cutout)
                let x = DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightYieldBubble, presentationStyle: style, cutoutStyle: cutout)
                let left = canvas.width / 2 + x - size.width / 2
                let expectedX: CGFloat = style == .legacyNotch ? 170 : DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland)
                check(size == CGSize(width: 33, height: 33) && x == expectedX, "\(style.rawValue)/\(cutout): yield bubble is a 33pt circle at the music bubble's offset (classic notch: 170pt)")
                check(left == (style == .legacyNotch ? 413.5 : 332.5) && left + size.width <= canvas.width, "\(style.rawValue)/\(cutout): yield bubble spans canvas x \(left)…\(left + 33), inside the 520pt canvas")
            }
            // Toby's display (1512pt wide, 59pt pill cutout centred): canvas at x 496, bubble at x 828.5
            // (the music bubble's x in notch-diag.log, 2026-12-12T04:05Z).
            let geo = DynamicIslandGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 993), safeAreaTop: 40,
                auxLeftRect: CGRect(x: 0, y: 953, width: 726.5, height: 40),
                auxRightRect: CGRect(x: 785.5, y: 953, width: 726.5, height: 40))
            check(geo.cutoutStyle == .dynamicIsland && geo.presentationStyle == .floatingPill, "Toby's 59pt cutout is a pill cutout (floatingPill), not a classic notch")
            let rect = geo.fixedCanvasRect()
            check(rect == CGRect(x: 496, y: 213, width: 520, height: 780), "Toby's display: canvas at x 496, 520×780 (the live window list showed the same)")
            let q = NotchYieldPolicy.quartzFrame(ofCanvasRect: CGRect(x: 332.5, y: 6.5, width: 33, height: 33), panelFrame: rect, primaryScreenHeight: 993)
            check(q == CGRect(x: 828.5, y: 6.5, width: 33, height: 33), "Toby's display: the yield bubble lands at screen x 828.5…861.5 (same as the music bubble), 6.5…39.5pt from the top")
        }

        // MARK: Diagnostic lines (no titles, no personal data)
        do {
            let ts = "2026-12-12T01:31:34.269Z"
            let panel = NotchYieldPolicy.panelStateLine(
                timestamp: ts, phase: "after", slot: .rightYieldBubble,
                panelFrame: CGRect(x: 496, y: 213, width: 520, height: 780), level: 25, isVisible: true, alpha: 1,
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 993),
                hitFrame: CGRect(x: 942, y: 951.5, width: 37, height: 37), hitLevel: 25, hitVisible: true)
            check(panel == "2026-12-12T01:31:34.269Z panel after slot=rightYieldBubble frame=[x 496 y 213 w 520 h 780] level=25 visible=1 alpha=1.00 screen=[x 0 y 0 w 1512 h 993] hit=[x 942 y 952 w 37 h 37] hitLevel=25 hitVisible=1", "diag: panel state line format")
            let noHit = NotchYieldPolicy.panelStateLine(
                timestamp: ts, phase: "before", slot: .centerPrimary,
                panelFrame: .zero, level: 27, isVisible: false, alpha: 0, screenFrame: .zero,
                hitFrame: nil, hitLevel: nil, hitVisible: false)
            check(noHit.hasSuffix("level=27 visible=0 alpha=0.00 screen=[x 0 y 0 w 0 h 0] hit=-"), "diag: panel line without a hit panel")
            let island = NotchYieldPolicy.islandFrameLine(timestamp: ts, slot: .rightYieldBubble, state: "collapsed",
                                                          canvasFrame: CGRect(x: 448, y: 6.5, width: 33, height: 33),
                                                          quartzFrame: CGRect(x: 944, y: 6.5, width: 33, height: 33))
            check(island == "2026-12-12T01:31:34.269Z island frame slot=rightYieldBubble state=collapsed canvas=[x 448 y 6 w 33 h 33] screen=[x 944 y 6 w 33 h 33]", "diag: island frame line format")
            let own = NotchYieldPolicy.ownWindowsLine(timestamp: ts, label: "settled rightYieldBubble", windows: [
                NotchWindowSample(ownerName: "Tokenisle", ownerPID: 23322, layer: 25, alpha: 1, bounds: CGRect(x: 496, y: 0, width: 520, height: 780)),
                NotchWindowSample(ownerName: "Tokenisle", ownerPID: 23322, layer: 25, alpha: 1, bounds: CGRect(x: 942, y: 4.5, width: 37, height: 37)),
            ])
            check(own == "2026-12-12T01:31:34.269Z own windows settled rightYieldBubble Tokenisle[pid 23322 layer 25 alpha 1.00 x 496 y 0 w 520 h 780] Tokenisle[pid 23322 layer 25 alpha 1.00 x 942 y 4 w 37 h 37]", "diag: own windows line format")
            check(NotchYieldPolicy.ownWindowsLine(timestamp: ts, label: "x", windows: []).hasSuffix("own windows x -"), "diag: no own windows prints '-'")
        }
    }
}
