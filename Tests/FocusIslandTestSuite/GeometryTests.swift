import Foundation
import TokenisleCore

/// Island geometry (OLED pill / side bubbles / spacing, hit rects and layers, classic notch,
/// dismiss backdrop, hover keep-alive, compact card) and the edge panel's placement.
extension TokenisleTestRunner {
    static func runGeometryTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 2. Geometry tests (OLED Dynamic Island + Edge Snap)
        do {
            let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 993)
            let auxLeft = CGRect(x: 0, y: 953, width: 726.5, height: 40)
            let auxRight = CGRect(x: 785.5, y: 953, width: 726.5, height: 40)
            let geo = DynamicIslandGeometry(screenFrame: screenFrame, safeAreaTop: 40, auxLeftRect: auxLeft, auxRightRect: auxRight)
            check(geo.hasHardwareCutout && geo.cutoutStyle == .dynamicIsland, "OLED cutout dynamicIsland style")
            check(geo.presentationStyle == .floatingPill, "OLED cutout floatingPill presentation")
            check(abs(geo.cutoutWidth - 59.0) < 0.01 && abs(geo.cutoutCenterX - 756.0) < 0.01, "OLED cutout 59pt cutout")

            // Canvas top == screen top; system islands are centered 23pt below it.
            let panelSize = CGSize(width: 440, height: 620)
            let midX: CGFloat = 220
            let islandRowY: CGFloat = 620 - DynamicIslandGeometry.nativeIslandCenterY
            func hit(_ state: IslandVisualState, _ slot: IslandSlotMode) -> CGRect {
                DynamicIslandGeometry.activeHitRectInPanel(visualState: state, slotMode: slot, panelSize: panelSize)
            }

            let hitNormal = hit(.collapsed, .centerPrimary)
            check(hitNormal.contains(CGPoint(x: midX, y: islandRowY)), "normal pill center hit")
            check(hitNormal.contains(CGPoint(x: midX, y: 619.5)), "normal pill hit reaches the screen top edge")
            check(!hitNormal.contains(CGPoint(x: 40, y: 300)), "outside normal pill passes through")

            let hitMusic = hit(.collapsed, .rightSecondaryMusic)
            check(hitMusic.contains(CGPoint(x: midX + 89, y: islandRowY)), "music-side circle hit at +89pt")
            check(!hitMusic.contains(CGPoint(x: midX, y: islandRowY)), "center music island passes through")
            check(!hitMusic.contains(CGPoint(x: midX + 64, y: islandRowY)), "music island right edge (+64.75pt) passes through")

            let hitCamera = hit(.collapsed, .rightSecondaryCamera)
            check(hitCamera.contains(CGPoint(x: midX + 105.5, y: islandRowY)), "camera-side circle hit at +105.5pt")
            check(!hitCamera.contains(CGPoint(x: midX + 81, y: islandRowY)), "camera island right edge (+81.75pt) passes through")

            let hitLeftPill = hit(.collapsed, .leftCompactPill)
            check(hitLeftPill.contains(CGPoint(x: midX - 103.75, y: islandRowY)), "left compact pill hit at -103.75pt")
            check(!hitLeftPill.contains(CGPoint(x: midX - 68, y: islandRowY)), "system island left edge (-68.25pt) passes through")
            check(!hitLeftPill.contains(CGPoint(x: midX + 105.5, y: islandRowY)), "right system circle passes through in left pill mode")

            // Native spacing: 7.5pt between our secondary shape and the system island edge.
            let gap = DynamicIslandGeometry.nativeIslandGap
            let r = DynamicIslandGeometry.rightBubbleDiameter * 0.5
            check(abs((DynamicIslandGeometry.rightBubbleMusicOffsetX - r) - (64.75 + gap)) < 0.5, "music-side gap is 7.5pt")
            check(abs((DynamicIslandGeometry.rightBubbleCameraOffsetX - r) - (81.75 + gap)) < 0.5, "camera-side gap is 7.5pt")
            let leftHalf = DynamicIslandGeometry.leftCompactSize.width * 0.5
            check(abs((DynamicIslandGeometry.leftCompactOffsetX + leftHalf) - (-67.25 - gap)) < 0.5, "left pill gap is 7.5pt")

            // Every secondary shape stays inside the system's expanded Music card so the card hides it
            // fully: 140.5pt half-width on the island row, 124.75pt where our rounded caps begin.
            for slot in [IslandSlotMode.rightSecondaryMusic, .rightSecondaryCamera, .leftCompactPill] {
                let size = DynamicIslandGeometry.collapsedDrawnSize(slotMode: slot, primarySize: .zero)
                let cx = DynamicIslandGeometry.collapsedOffsetX(slotMode: slot)
                let capRadius = size.height * 0.5
                check(abs(cx) + size.width * 0.5 + 3 < 140.5, "\(slot.rawValue) widest row hidden by expanded system card")
                check(abs(cx) + size.width * 0.5 - capRadius < 124.75, "\(slot.rawValue) top row hidden by expanded system card")
                let centerY = DynamicIslandGeometry.collapsedTopInset(slotMode: slot) + capRadius
                check(abs(centerY - DynamicIslandGeometry.nativeIslandCenterY) < 0.01, "\(slot.rawValue) on the system island row")
            }

            let hitExpanded = hit(.expanded, .centerPrimary)
            check(hitExpanded.contains(CGPoint(x: midX, y: 300)), "expanded dashboard hit")
            check(abs(hitExpanded.maxY - (620 - 2)) < 0.01, "centered dashboard covers the system cutout shape from 2pt down")

            let hitSplitExpanded = hit(.expanded, .rightSecondaryMusic)
            check(!hitSplitExpanded.contains(CGPoint(x: midX, y: islandRowY)), "split dashboard clears the system island")
            check(abs(hitSplitExpanded.maxY - (620 - 48)) < 0.01, "split dashboard starts 48pt down")

            let hitAlert = hit(.completionAlert, .centerPrimary)
            check(hitAlert.size == DynamicIslandGeometry.completionCardSize && hitAlert.contains(CGPoint(x: midX, y: 560)), "completion card hit")
            check(!hit(.completionAlert, .leftCompactPill).contains(CGPoint(x: midX, y: islandRowY)), "split completion card clears the system island")

            check(hit(.hidden, .centerPrimary).contains(CGPoint(x: midX, y: islandRowY)), "hidden island wakes from center")
            check(hit(.hidden, .rightSecondaryMusic).isEmpty, "hidden island never covers a system island")

            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: false, captureActive: false) == .centerPrimary, "slot: desktop idle -> center")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: false) == .rightSecondaryMusic, "slot: desktop music -> right of music island")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: false, captureActive: true) == .rightSecondaryCamera, "slot: desktop camera -> right of camera island")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: true, captureActive: true) == .leftCompactPill, "slot: desktop cam+music -> left compact pill")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: false, audioActive: true, captureActive: false) == .centerPrimary, "slot: fullscreen -> center when audio only")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: false, audioActive: false, captureActive: true) == .rightSecondaryCamera, "slot: fullscreen -> right camera bubble when mic/camera active")
            check(SystemMediaMonitor.resolveSlot(override: .automatic, menuBarVisible: false, audioActive: true, captureActive: true) == .rightSecondaryCamera, "slot: fullscreen -> right camera bubble when mic/camera + audio active")
            check(SystemMediaMonitor.resolveSlot(override: .forceRightBubble, menuBarVisible: true, audioActive: false, captureActive: false) == .rightSecondaryMusic, "slot: forced right")

            let collapsed = geo.collapsedIslandRect()
            check(abs(collapsed.width - 141) < 0.01 && abs(collapsed.height - 39) < 0.01, "collapsed pill is 141 x 39pt")
            check(DynamicIslandGeometry.primaryPillHeight == 39 && DynamicIslandGeometry.primaryLeftWing == 32 && DynamicIslandGeometry.primaryLeftWingUsage == 56 && DynamicIslandGeometry.primaryRightWing == 50 && DynamicIslandGeometry.primaryRightWingUsage == 56 && DynamicIslandGeometry.primaryPillTopInset == 3.0, "compact pill: 39pt tall, wings 32/50pt (56/56pt usage-only), 3.0pt top inset")
            check(abs(collapsed.minX - (756.0 - 61.5)) < 0.01 && abs(collapsed.maxX - (756.0 + 79.5)) < 0.01 && abs(collapsed.maxY - 990.0) < 0.01, "collapsed pill spans -61.5...+79.5pt around the cutout, 3.0pt down")
            check(hitNormal.contains(CGPoint(x: midX + 76, y: islandRowY)) && !hitNormal.contains(CGPoint(x: midX - 76, y: islandRowY)), "pill hit area follows its longer right wing")
            check(abs((993 - collapsed.midY) - 22.5) < 0.01, "collapsed pill is centered at 22.5pt (3.0...42.0pt)")
            check(abs((993 - collapsed.minY) - 42.0) < 0.01 && abs((993 - collapsed.maxY) - 3.0) < 0.01, "collapsed pill spans 3.0...42.0pt below the screen top, enveloping the 40pt camera cutout")
            check((993 - collapsed.minY) >= 40.0 && (993 - collapsed.minY) >= 39.5 + 2.5 - 0.01, "pill clears both safeAreaTop (40pt) and the 39.5pt idle MenuBarAgent mask by +2.5pt")
            let usagePill = geo.collapsedPrimarySize(presentationStyle: .floatingPill, usageOnly: true)
            check(abs(usagePill.width - 171) < 0.01 && abs(usagePill.height - 39) < 0.01, "usage-only pill is symmetric 171 x 39pt")
            check(DynamicIslandGeometry.primaryOffsetX(leftWing: DynamicIslandGeometry.primaryLeftWingUsage, rightWing: DynamicIslandGeometry.primaryRightWingUsage) == 0, "usage-only pill sits dead-center over the camera cutout")
            check(geo.fixedCanvasRect().maxY == 993, "canvas flush with screen top")
            check(abs(PaletteConfig.defaultLight.glassOpacity - 0.42) < 0.001 && abs(PaletteConfig.defaultDark.glassOpacity - 0.50) < 0.001, "crystal glass opacity defaults")

            let extGeo = DynamicIslandGeometry(screenFrame: CGRect(x: -301, y: 993, width: 2048, height: 1280), safeAreaTop: 0, auxLeftRect: nil, auxRightRect: nil)
            check(!extGeo.hasHardwareCutout && extGeo.cutoutStyle == .none, "external display no cutout")

            let vis = CGRect(x: 0, y: 77, width: 1512, height: 870)
            check(EdgeSnapGeometry.evaluateSnap(windowFrame: CGRect(x: 8, y: 85, width: 332, height: 454), visibleFrame: vis) == .bottomLeft, "snap bottomLeft")
            check(EdgeSnapGeometry.evaluateSnap(windowFrame: CGRect(x: 1512 - 332 - 12, y: 300, width: 332, height: 454), visibleFrame: vis) == .right, "snap right")
            check(EdgeSnapGeometry.evaluateSnap(windowFrame: CGRect(x: 500, y: 300, width: 332, height: 454), visibleFrame: vis) == .none, "center free float")
        }

        // 2e. Compact card
        do {
            let panelSize = CGSize(width: 440, height: 620)
            check(IslandVisualState.compact.isCard, "compact card counts as a card")
            let both = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true)
            let timerOnly = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: false)
            check(timerOnly.height < both.height && both.height < 200, "compact card is small and shrinks without usage")
            let hitCompact = DynamicIslandGeometry.activeHitRectInPanel(visualState: .compact, slotMode: .centerPrimary, panelSize: panelSize, compactSize: timerOnly)
            check(abs(hitCompact.height - timerOnly.height) < 0.01 && abs(hitCompact.maxY - 618) < 0.01 && abs(hitCompact.midX - 220) < 0.01, "compact hit area matches the card")
            let legacy = #"{"showMenuBar":true}"#.data(using: .utf8)!
            check((try? JSONDecoder().decode(SurfaceSettings.self, from: legacy))?.enableGlobalHotkeys == true, "older settings: global hotkeys on")
        }

        // 4. Collapsed hit layer offset & tight collapsed hit rects
        do {
            check(DynamicIslandGeometry.collapsedHitLayerOffset(for: .centerPrimary) == 3, "centerPrimary collapsed hit sits at mainMenu + 3 (layer 27, above MenuBarAgent)")
            check(DynamicIslandGeometry.collapsedHitLayerOffset(for: .rightSecondaryMusic) == 1, "rightSecondaryMusic collapsed hit sits at mainMenu + 1 (layer 25, below MenuBarAgent)")
            check(DynamicIslandGeometry.collapsedHitLayerOffset(for: .rightSecondaryCamera) == 1, "rightSecondaryCamera collapsed hit sits at mainMenu + 1 (layer 25, below MenuBarAgent)")
            check(DynamicIslandGeometry.collapsedHitLayerOffset(for: .leftCompactPill) == 1, "leftCompactPill collapsed hit sits at mainMenu + 1 (layer 25, below MenuBarAgent)")

            let panelSize = CGSize(width: 440, height: 620)
            for slot in IslandSlotMode.allCases {
                let hit = DynamicIslandGeometry.activeHitRectInPanel(
                    visualState: .collapsed,
                    slotMode: slot,
                    panelSize: panelSize
                )
                check(!hit.isEmpty && hit.width <= 160 && hit.height <= 46, "collapsed hit rect for \(slot) is non-empty and tight")
            }
        }

        // 5. Legacy Notch compatibility & HardwareStyleOverride
        do {
            let notchGeo = DynamicIslandGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                safeAreaTop: 38,
                auxLeftRect: CGRect(x: 0, y: 944, width: 660, height: 38),
                auxRightRect: CGRect(x: 852, y: 944, width: 660, height: 38)
            )
            check(notchGeo.cutoutStyle == .notch, "wide 192pt cutout is detected as legacy notch")
            check(notchGeo.effectivePresentationStyle(override: .automatic) == .legacyNotch, "automatic chooses legacyNotch on notched MacBook")
            check(notchGeo.effectivePresentationStyle(override: .dynamicIslandOLED) == .floatingPill, "manual OLED override works")

            let oledGeo = DynamicIslandGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 993),
                safeAreaTop: 40,
                auxLeftRect: CGRect(x: 0, y: 953, width: 726.5, height: 40),
                auxRightRect: CGRect(x: 785.5, y: 953, width: 726.5, height: 40)
            )
            check(oledGeo.cutoutStyle == .dynamicIsland, "59pt cutout is detected as dynamicIsland")
            check(oledGeo.effectivePresentationStyle(override: .automatic) == .floatingPill, "automatic chooses floatingPill on 14\" OLED")
            check(oledGeo.effectivePresentationStyle(override: .legacyNotch) == .legacyNotch, "manual legacyNotch override works on OLED for preview")

            let notchSize = notchGeo.legacyNotchCollapsedSize(usageOnly: false)
            check(abs(notchSize.width - (notchGeo.legacyNotchWidth + 108)) < 0.01 && notchSize.height == 38, "legacyNotchCollapsedSize leaves 54pt ears on both sides of the notch and stays flush with the 38pt menu bar")
            check(DynamicIslandGeometry.collapsedTopInset(slotMode: .rightSecondaryMusic, presentationStyle: .legacyNotch) == 0, "legacyNotch sits flush at screen top")
            check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, presentationStyle: .legacyNotch) == 0, "legacyNotch remains centered on the physical notch")

            let legacyJSON = #"{"showMenuBar":true}"#.data(using: .utf8)!
            let decoded = try? JSONDecoder().decode(SurfaceSettings.self, from: legacyJSON)
            check(decoded?.hardwareStyleOverride == .automatic, "older settings default hardwareStyleOverride to automatic")
        }

        // 6. Full-screen dismiss backdrop predicate
        do {
            check(!DynamicIslandGeometry.shouldShowDismissBackdrop(for: .compact) && !DynamicIslandGeometry.shouldShowDismissBackdrop(for: .expanded),
                  "no full-screen backdrop under an open card: the click that closes it still reaches its target")
            check(!DynamicIslandGeometry.shouldShowDismissBackdrop(for: .collapsed), "dismiss backdrop is off when collapsed")
            check(!DynamicIslandGeometry.shouldShowDismissBackdrop(for: .hidden), "dismiss backdrop is off when hidden")
            check(!DynamicIslandGeometry.shouldShowDismissBackdrop(for: .completionAlert), "dismiss backdrop is off for completion banner")

            check(OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.5, targetOwnerName: "Antigravity", pointInsideCard: true, hasOpenPopup: false),
                  "outside click/tap on another app collapses even if stale cursor sits inside card")
            check(OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.5, targetOwnerName: nil, pointInsideCard: false, hasOpenPopup: false),
                  "outside click/tap with unknown owner collapses")
            check(!OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.5, targetOwnerName: "MenuBarAgent", pointInsideCard: true, hasOpenPopup: false),
                  "MenuBarAgent click inside card cutout area does not collapse")
            check(OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.5, targetOwnerName: "MenuBarAgent", pointInsideCard: false, hasOpenPopup: false),
                  "MenuBarAgent click outside card collapses")
            check(!OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.1, targetOwnerName: "Finder", pointInsideCard: false, hasOpenPopup: false),
                  "events within open grace window do not collapse")
            check(!OutsideDismissPolicy.shouldCollapseOnGlobalEvent(elapsedSinceOpen: 0.5, targetOwnerName: "Finder", pointInsideCard: false, hasOpenPopup: true),
                  "events while auxiliary popup is open do not collapse")
        }

        // 8. Hover keep-alive region (card + collapsed trigger + the bridge between them)
        do {
            let panelSize = CGSize(width: 440, height: 620)
            let compact = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true)
            let bubbleCenter = CGPoint(x: 220 + DynamicIslandGeometry.rightBubbleMusicOffsetX, y: 620 - DynamicIslandGeometry.nativeIslandCenterY)

            // Beside the system Music island: the card drops 48pt down, the bubble stays on the island row.
            let splitCard = DynamicIslandGeometry.activeHitRectInPanel(visualState: .compact, slotMode: .rightSecondaryMusic, panelSize: panelSize, compactSize: compact)
            let splitKeep = DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .compact, slotMode: .rightSecondaryMusic, panelSize: panelSize, compactSize: compact)
            check(!splitCard.contains(bubbleCenter), "split card alone does not cover the bubble that opened it")
            check(splitKeep.contains(bubbleCenter), "keep-alive covers the side bubble trigger")
            check(splitKeep.contains(CGPoint(x: bubbleCenter.x, y: splitCard.maxY + 3)), "keep-alive covers the bridge between bubble and card")
            check(splitKeep.contains(CGPoint(x: splitCard.midX, y: splitCard.midY)), "keep-alive covers the card itself")
            check(abs(splitKeep.minX - (splitCard.minX - 12)) < 0.01 && abs(splitKeep.maxX - (splitCard.maxX + 12)) < 0.01, "keep-alive adds a 12pt margin on both sides")
            check(abs(splitKeep.minY - (splitCard.minY - 12)) < 0.01, "keep-alive adds a 12pt margin below the card")
            check(abs(splitKeep.maxY - 620) < 0.01, "keep-alive reaches the screen top edge")
            check(!splitKeep.contains(CGPoint(x: splitCard.minX - 30, y: splitCard.midY)), "well outside the margin counts as leaving")
            check(!splitKeep.contains(CGPoint(x: splitCard.midX, y: splitCard.minY - 30)), "well below the card counts as leaving")

            let wideMargin = DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .compact, slotMode: .rightSecondaryMusic, panelSize: panelSize, compactSize: compact, margin: 20)
            check(abs(wideMargin.minX - (splitCard.minX - 20)) < 0.01, "keep-alive margin is adjustable")

            // Holding the center: the card starts 2pt down and already covers the pill.
            let centerCard = DynamicIslandGeometry.activeHitRectInPanel(visualState: .compact, slotMode: .centerPrimary, panelSize: panelSize, compactSize: compact)
            let centerKeep = DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .compact, slotMode: .centerPrimary, panelSize: panelSize, compactSize: compact)
            check(centerKeep.contains(CGPoint(x: 220, y: 619.5)), "center keep-alive includes the strip above the card up to the screen edge")
            check(centerKeep.contains(CGPoint(x: centerCard.minX - 6, y: centerCard.midY)), "center keep-alive forgives a pointer grazing the border")
            check(abs(centerKeep.width - (centerCard.width + 24)) < 0.01 && abs(centerKeep.maxY - 620) < 0.01, "center keep-alive is the card plus margin, up to the top")
            check(!centerKeep.contains(CGPoint(x: 220, y: centerCard.minY - 20)), "center keep-alive ends below the card margin")

            let expandedKeep = DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .expanded, slotMode: .centerPrimary, panelSize: panelSize, expandedHeight: 300)
            check(abs(expandedKeep.minY - (620 - 2 - 300 - 12)) < 0.01, "keep-alive follows the measured dashboard height")

            // Not a card: nothing to keep alive, the region is just the normal hit rect.
            for slot in [IslandSlotMode.centerPrimary, .rightSecondaryMusic] {
                let hit = DynamicIslandGeometry.activeHitRectInPanel(visualState: .collapsed, slotMode: slot, panelSize: panelSize)
                let keep = DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .collapsed, slotMode: slot, panelSize: panelSize)
                check(keep == hit, "collapsed \(slot.rawValue) keep-alive equals the hit rect")
            }
            check(DynamicIslandGeometry.hoverKeepAliveRectInPanel(visualState: .hidden, slotMode: .rightSecondaryMusic, panelSize: panelSize).isEmpty, "hidden beside a system island keeps nothing alive")
        }

        // 18. Floating HUD placement after display changes
        do {
            let builtIn = CGRect(x: 0, y: 77, width: 1512, height: 870)
            let external = CGRect(x: 1512, y: 0, width: 2560, height: 1415)
            let card = CGSize(width: 356, height: 540)
            let onExternal = CGPoint(x: 2400, y: 300)
            check(EdgeSnapGeometry.relocatedFreeOrigin(onExternal, cardSize: card, visibleFrames: [builtIn, external], fallback: builtIn) == onExternal, "a card on a connected display is left where it is")
            let moved = EdgeSnapGeometry.relocatedFreeOrigin(onExternal, cardSize: card, visibleFrames: [builtIn], fallback: builtIn)
            check(builtIn.contains(CGRect(origin: moved, size: card)), "a card on an unplugged display moves fully onto the remaining one")
            let nanMoved = EdgeSnapGeometry.relocatedFreeOrigin(CGPoint(x: CGFloat.nan, y: 10), cardSize: card, visibleFrames: [builtIn], fallback: builtIn)
            check(nanMoved.x.isFinite && builtIn.contains(CGRect(origin: nanMoved, size: card)), "a non-finite saved origin is repaired")
            check(EdgeSnapGeometry.sanitizedAnchorRatio(.nan) == 0 && EdgeSnapGeometry.sanitizedAnchorRatio(.infinity) == 0 && EdgeSnapGeometry.sanitizedAnchorRatio(1.7) == 1, "saved anchor ratio is sanitized")
            let hz = EdgeSnapGeometry.collapsedHitZoneFrame(edge: .left, anchorRatio: .nan, visibleFrame: builtIn)
            check(hz.origin.y.isFinite && builtIn.contains(hz), "a NaN anchor never reaches the window frame")
        }

        // 19. Edge HUD customization: style / side enums and the new SurfaceSettings fields
        do {
            check(EdgeHUDStyle.allCases == [.minimalStrip, .sideGlassDock, .floatingPillDock, .obsidianMinimalDock, .compactRailDock], "five edge HUD styles, strip first")
            check(EdgeHUDStyle(rawValue: "sideGlassDock") == .sideGlassDock && EdgeHUDStyle(rawValue: "hologram") == nil, "edge HUD style raw values")
            check(EdgeHUDStyle.minimalStrip.displayName(language: .zhHans) == "极简呼吸条" && EdgeHUDStyle.sideGlassDock.displayName(language: .zhHans) == "侧边玻璃停靠栏", "edge HUD style names (Chinese)")
            check(EdgeHUDStyle.minimalStrip.displayName(language: .english) == "Minimal Strip" && EdgeHUDStyle.sideGlassDock.displayName(english: true) == "Side Glass Dock", "edge HUD style names (English)")

            check(EdgeDockSide.allCases == [.left, .right], "two dock sides, left first")
            check(EdgeDockSide.left.displayName(language: .zhHans) == "屏幕左侧" && EdgeDockSide.right.displayName(language: .zhHans) == "屏幕右侧", "dock side names (Chinese)")
            check(EdgeDockSide.left.displayName(language: .english) == "Left Edge" && EdgeDockSide.right.displayName(english: true) == "Right Edge", "dock side names (English)")
            check(EdgeDockSide.left.dockEdge == .left && EdgeDockSide.right.dockEdge == .right, "a dock side maps to its plain edge")
            check(EdgeDockSide(dockEdge: .bottomLeft) == .left && EdgeDockSide(dockEdge: .topRight) == .right && EdgeDockSide(dockEdge: .right) == .right, "corner and plain edges map to their side")
            check(EdgeDockSide(dockEdge: .none) == nil, "a free-floating HUD has no dock side")

            let dec = JSONDecoder()
            let defaults = SurfaceSettings()
            check(defaults.floatingHUDStyle == .minimalStrip && defaults.floatingHUDStripWidth == 3.0 && defaults.floatingHUDEdgeSide == .left && defaults.floatingHUDVerticalPosition == 0.0, "edge HUD defaults: 3pt strip, left edge, bottom")

            let legacy = try? dec.decode(SurfaceSettings.self, from: Data(#"{"showMenuBar":true}"#.utf8))
            check(legacy?.floatingHUDStyle == .minimalStrip && legacy?.floatingHUDStripWidth == 3.0 && legacy?.floatingHUDEdgeSide == .left && legacy?.floatingHUDVerticalPosition == 0.0, "older settings get the edge HUD defaults")

            let full = try? dec.decode(SurfaceSettings.self, from: Data(#"{"floatingHUDStyle":"sideGlassDock","floatingHUDStripWidth":6,"floatingHUDEdgeSide":"right","floatingHUDVerticalPosition":0.25}"#.utf8))
            check(full?.floatingHUDStyle == .sideGlassDock && full?.floatingHUDStripWidth == 6.0 && full?.floatingHUDEdgeSide == .right && full?.floatingHUDVerticalPosition == 0.25, "edge HUD fields decode")

            let wrong = try? dec.decode(SurfaceSettings.self, from: Data(#"{"showMenuBar":false,"floatingHUDStyle":"hologram","floatingHUDStripWidth":"wide","floatingHUDEdgeSide":7,"floatingHUDVerticalPosition":null}"#.utf8))
            check(wrong != nil && wrong?.showMenuBar == false, "bad edge HUD fields do not reset the other settings")
            check(wrong?.floatingHUDStyle == .minimalStrip && wrong?.floatingHUDStripWidth == 3.0 && wrong?.floatingHUDEdgeSide == .left && wrong?.floatingHUDVerticalPosition == 0.0, "unknown style / wrong types fall back per field")

            let tooBig = try? dec.decode(SurfaceSettings.self, from: Data(#"{"floatingHUDStripWidth":99,"floatingHUDVerticalPosition":4}"#.utf8))
            check(tooBig?.floatingHUDStripWidth == 10.0 && tooBig?.floatingHUDVerticalPosition == 1.0, "decoded width / position are clamped at the top of their ranges")
            let tooSmall = try? dec.decode(SurfaceSettings.self, from: Data(#"{"floatingHUDStripWidth":0.5,"floatingHUDVerticalPosition":-1}"#.utf8))
            check(tooSmall?.floatingHUDStripWidth == 2.0 && tooSmall?.floatingHUDVerticalPosition == 0.0, "decoded width / position are clamped at the bottom of their ranges")

            var custom = SurfaceSettings()
            custom.floatingHUDStyle = .sideGlassDock
            custom.floatingHUDStripWidth = 8
            custom.floatingHUDEdgeSide = .right
            custom.floatingHUDVerticalPosition = 0.6
            let roundTrip = (try? JSONEncoder().encode(custom)).flatMap { try? dec.decode(SurfaceSettings.self, from: $0) }
            check(roundTrip == custom, "edge HUD fields survive an encode / decode round trip")

            check(SurfaceSettings.clampedFloatingHUDStripWidth(.nan) == 3.0 && SurfaceSettings.clampedFloatingHUDStripWidth(1) == 2.0 && SurfaceSettings.clampedFloatingHUDStripWidth(11) == 10.0 && SurfaceSettings.clampedFloatingHUDStripWidth(4.5) == 4.5, "strip width clamp helper")
            check(SurfaceSettings.clampedFloatingHUDVerticalPosition(.infinity) == 0.0 && SurfaceSettings.clampedFloatingHUDVerticalPosition(-0.2) == 0.0 && SurfaceSettings.clampedFloatingHUDVerticalPosition(1.2) == 1.0 && SurfaceSettings.clampedFloatingHUDVerticalPosition(0.4) == 0.4, "vertical position clamp helper")
            var wild = SurfaceSettings()
            wild.floatingHUDStripWidth = 42
            wild.floatingHUDVerticalPosition = .nan
            check(wild.effectiveFloatingHUDStripWidth == 10.0 && wild.effectiveFloatingHUDVerticalPosition == 0.0, "effective values are clamped whatever was assigned")
            check(wild.normalizedModules.floatingHUDStripWidth == 10.0 && wild.normalizedModules.floatingHUDVerticalPosition == 0.0, "normalizing repairs out-of-range edge HUD numbers")
            check(SurfaceSettings().normalizedModules == SurfaceSettings(), "normalizing leaves the defaults alone")

            var hide = SurfaceSettings(floatingHUDInvisibleEdge: true)
            check(hide.floatingHUDInvisibleEdgeControlEnabled && hide.effectiveFloatingHUDInvisibleEdge, "the strip can hide when idle")
            hide.floatingHUDStyle = .sideGlassDock
            check(!hide.floatingHUDInvisibleEdgeControlEnabled && !hide.effectiveFloatingHUDInvisibleEdge, "the side glass dock never hides when idle")

            var dockSettings = SurfaceSettings(showUsageModule: false)
            check(dockSettings.sideDockPlatforms.isEmpty, "no platform rings while the usage module is off")
            dockSettings.showUsageModule = true
            check(dockSettings.sideDockPlatforms == Array(dockSettings.enabledOrderedPlatforms.prefix(6)), "the dock shows the enabled platforms in the user's order, at most six")
            dockSettings.setPlatformEnabled(false, for: .gemini)
            check(!dockSettings.sideDockPlatforms.contains(.gemini), "a platform switched off has no ring")

            // Side glass dock auto-hide: on by default, only for the dock style.
            var autoHide = SurfaceSettings()
            check(autoHide.sideDockAutoHide && !autoHide.effectiveSideDockAutoHide, "auto-hide is on by default but the strip style ignores it")
            autoHide.floatingHUDStyle = .sideGlassDock
            check(autoHide.sideDockAutoHideControlEnabled && autoHide.effectiveSideDockAutoHide, "the side glass dock auto-hides by default")
            autoHide.sideDockAutoHide = false
            check(!autoHide.effectiveSideDockAutoHide, "auto-hide can be turned off")
            autoHide.sideDockAutoHide = true
            autoHide.showFloatingHUD = false
            check(!autoHide.sideDockAutoHideControlEnabled && !autoHide.effectiveSideDockAutoHide, "no auto-hide without the edge panel")
            check(legacy?.sideDockAutoHide == true, "older settings get auto-hide on")
            let noAutoHide = try? dec.decode(SurfaceSettings.self, from: Data(#"{"floatingHUDStyle":"sideGlassDock","sideDockAutoHide":false}"#.utf8))
            check(noAutoHide?.sideDockAutoHide == false && noAutoHide?.effectiveSideDockAutoHide == false, "auto-hide off decodes")
            let badAutoHide = try? dec.decode(SurfaceSettings.self, from: Data(#"{"showMenuBar":false,"sideDockAutoHide":"maybe"}"#.utf8))
            check(badAutoHide?.sideDockAutoHide == true && badAutoHide?.showMenuBar == false, "a bad auto-hide value falls back to on without resetting the rest")

            // Alert thresholds are typed in the display mode and stored as used %.
            let used = UsageDisplayMode.used, left = UsageDisplayMode.remaining
            check(left.displayedThresholds(.default) == (warning: 25, critical: 10) && used.displayedThresholds(.default) == (warning: 75, critical: 90), "defaults read 75 / 90 used, 25 / 10 left")
            check(left.usedPercent(forDisplayedPercent: 25) == 75 && left.usedPercent(forDisplayedPercent: 10) == 90 && used.usedPercent(forDisplayedPercent: 81) == 81, "typed thresholds convert back to used %")
            check(left.usedPercent(forDisplayedPercent: -5) == 100 && left.usedPercent(forDisplayedPercent: 140) == 0, "out-of-range typed values are clamped to 0...100")
            check(left.warningThresholdInputRange == 2...90 && left.criticalThresholdInputRange == 0...89, "remaining-mode input ranges mirror used 10...98 / 11...100")
            check(left.warningThresholdInputRange.allSatisfy { UsageAlertThresholds(warningPercent: left.usedPercent(forDisplayedPercent: $0)).warningPercent == left.usedPercent(forDisplayedPercent: $0) }, "every remaining-mode warning value is a valid used threshold")
            check(used.thresholdComparisonSymbol == "≥" && left.thresholdComparisonSymbol == "≤", "thresholds read ≥ used, ≤ left")
            let custom81 = UsageAlertThresholds(warningPercent: 75, criticalPercent: 81)
            check(left.usedPercent(forDisplayedPercent: left.displayedThresholds(custom81).critical) == 81, "a custom threshold survives a round trip through remaining mode")
        }

        // 20. Edge HUD geometry: custom strip width, side glass dock and its detail card
        do {
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
            let vis = CGRect(x: 0, y: 77, width: 1512, height: 870)

            // Strip width
            check(EdgeSnapGeometry.clampedStripWidth(1) == 2 && EdgeSnapGeometry.clampedStripWidth(25) == 10 && EdgeSnapGeometry.clampedStripWidth(.nan) == 3 && EdgeSnapGeometry.clampedStripWidth(6) == 6, "strip width is clamped to 2...10pt")
            check(EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: 3) == 16 && EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: 2) == 16, "thin strips keep the classic 16pt hit zone")
            check(EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: 6) == 19 && EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: 10) == 23 && EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: 99) == 23, "wide strips get strip + 13pt")
            for edge in [DockEdge.left, .right, .bottomLeft, .topLeft, .bottomRight, .topRight] {
                let classic = EdgeSnapGeometry.collapsedHitZoneFrame(edge: edge, anchorRatio: 0.4, visibleFrame: vis)
                let custom = EdgeSnapGeometry.collapsedHitZoneFrame(edge: edge, anchorRatio: 0.4, visibleFrame: vis, stripWidth: 3)
                check(classic == custom, "a 3pt strip on \(edge.rawValue) uses the classic hit zone")
            }
            let classicLeft = EdgeSnapGeometry.collapsedHitZoneFrame(edge: .bottomLeft, anchorRatio: 0, visibleFrame: vis)
            check(classicLeft == CGRect(x: 0, y: 89, width: 16, height: 76), "classic hit zone is unchanged: 16 x 76pt, 12pt above the bottom")
            let wideRight = EdgeSnapGeometry.collapsedHitZoneFrame(edge: .right, anchorRatio: 1, visibleFrame: vis, stripWidth: 10)
            check(near(wideRight.width, 23) && near(wideRight.maxX, 1512) && near(wideRight.minY, 859) && near(wideRight.height, 76), "a 10pt strip on the right: 23pt hit zone flush with the edge, at the top")
            let wideLeft = EdgeSnapGeometry.collapsedHitZoneFrame(edge: .left, anchorRatio: .nan, visibleFrame: vis, stripWidth: .nan)
            check(wideLeft.origin.y.isFinite && near(wideLeft.width, 16) && vis.contains(wideLeft), "NaN ratio and width still give a valid frame")

            // Docked edge <-> saved vertical position
            check(EdgeSnapGeometry.verticalPosition(edge: .bottomLeft, anchorRatio: 0.7) == 0 && EdgeSnapGeometry.verticalPosition(edge: .bottomRight, anchorRatio: 0.7) == 0, "bottom corners read as position 0")
            check(EdgeSnapGeometry.verticalPosition(edge: .topLeft, anchorRatio: 0.2) == 1 && EdgeSnapGeometry.verticalPosition(edge: .topRight, anchorRatio: 0.2) == 1, "top corners read as position 1")
            check(abs(EdgeSnapGeometry.verticalPosition(edge: .right, anchorRatio: 0.35) - 0.35) < 0.0001 && EdgeSnapGeometry.verticalPosition(edge: .left, anchorRatio: .nan) == 0 && EdgeSnapGeometry.verticalPosition(edge: .left, anchorRatio: 3) == 1, "plain edges read their sanitized anchor ratio")

            // Side glass dock size
            check(EdgeSnapGeometry.sideDockWidth == 58 && EdgeSnapGeometry.sideDockShapeWidth == 56 && EdgeSnapGeometry.sideDockPanelWidth == 64, "dock is 58pt wide (56pt tab, 64pt window)")
            check(near(EdgeSnapGeometry.sideDockHeight(platformCount: 0), 74) && near(EdgeSnapGeometry.sideDockHeight(platformCount: 1), 130) && near(EdgeSnapGeometry.sideDockHeight(platformCount: 4), 298) && near(EdgeSnapGeometry.sideDockHeight(platformCount: 6), 410), "dock height grows 56pt per platform")
            check(near(EdgeSnapGeometry.sideDockHeight(platformCount: 9), 410) && near(EdgeSnapGeometry.sideDockHeight(platformCount: -3), 74), "dock height is clamped to 0...6 platforms")

            let dockLeft = EdgeSnapGeometry.sideDockFrame(edge: .left, anchorRatio: 0.5, platformCount: 4, visibleFrame: vis)
            check(near(dockLeft.minX, 0) && near(dockLeft.width, 58) && near(dockLeft.height, 298) && near(dockLeft.minY, 363), "left dock sits on the edge, centred by ratio 0.5")
            let dockRight = EdgeSnapGeometry.sideDockFrame(edge: .right, anchorRatio: 0.5, platformCount: 4, visibleFrame: vis)
            check(near(dockRight.maxX, 1512) && near(dockRight.minY, dockLeft.minY), "right dock mirrors the left one")
            check(near(EdgeSnapGeometry.sideDockFrame(edge: .bottomLeft, anchorRatio: 0.9, platformCount: 2, visibleFrame: vis).minY, 89), "bottom corner pins the dock 12pt above the bottom")
            let tuckedLeft = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockLeft, isLeftSide: true, visibleFrame: vis)
            check(near(tuckedLeft.minX, vis.minX) && near(tuckedLeft.width, EdgeSnapGeometry.sideDockTuckedWidth) && near(tuckedLeft.minY, dockLeft.minY) && near(tuckedLeft.height, dockLeft.height), "tucked dock (left): a sliver flush with the left edge, as tall as the dock")
            let tuckedRight = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockRight, isLeftSide: false, visibleFrame: vis)
            check(near(tuckedRight.maxX, vis.maxX) && near(tuckedRight.width, EdgeSnapGeometry.sideDockTuckedWidth) && near(tuckedRight.minY, dockRight.minY), "tucked dock (right): a sliver flush with the right edge")
            check(EdgeSnapGeometry.sideDockTuckedStripWidth < EdgeSnapGeometry.sideDockTuckedWidth, "the strip fits inside the tucked window")
            // The tucked window follows the strip's look, wide enough for what is drawn.
            for style in TuckedStripStyle.allCases {
                for size in TuckedStripSize.allCases {
                    let w = EdgeSnapGeometry.sideDockTuckedWidth(style: style, size: size)
                    let drawn = CGFloat(size.thickness(for: style))
                    let needed = style == .classic ? drawn : (style == .edgeGlow ? 12 : EdgeSnapGeometry.tuckedStripInset + drawn)
                    check(w >= needed + 2 && w <= 16, "tucked width fits the \(style.rawValue) \(size.rawValue) strip, and stays a sliver")
                }
            }
            check(EdgeSnapGeometry.sideDockTuckedWidth(style: .glassHandle, thickness: .nan) >= EdgeSnapGeometry.sideDockTuckedWidth, "tucked width: a bad thickness is safe")
            let wide = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockRight, isLeftSide: false, visibleFrame: vis, width: 16)
            check(near(wide.maxX, vis.maxX) && near(wide.width, 16), "tucked dock (right): a wider window stays flush with the edge")
            // Only the strip's own stretch of edge brings the dock back: a short strip, a short window.
            check(TuckedStripSize.allCases.allSatisfy { $0.thickness(for: .hairline) < $0.thickness }, "the hairline is thinner than the bars at every size")
            var lastHeight: CGFloat = 0
            for length in TuckedStripLength.allCases {
                let h = EdgeSnapGeometry.sideDockTuckedWindowHeight(dockHeight: dockLeft.height, fraction: length.fraction)
                let strip = EdgeSnapGeometry.sideDockTuckedStripLength(dockHeight: dockLeft.height, fraction: length.fraction)
                let frame = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockLeft, isLeftSide: true, visibleFrame: vis, width: 9, height: h)
                check(h > lastHeight && h >= strip && h <= strip + 8 && h <= dockLeft.height, "tucked window (\(length.rawValue)): about as tall as the strip, longer strips taller")
                check(near(frame.height, h.rounded(.up)) && abs(frame.midY - dockLeft.midY) <= 1 && near(frame.minX, vis.minX) && near(frame.width, 9),
                      "tucked window (\(length.rawValue)): centred on the dock, flush with the edge")
                lastHeight = h
            }
            let shortFrame = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockLeft, isLeftSide: true, visibleFrame: vis, width: 9,
                height: EdgeSnapGeometry.sideDockTuckedWindowHeight(dockHeight: dockLeft.height, fraction: TuckedStripLength.short.fraction))
            check(!shortFrame.contains(CGPoint(x: vis.minX + 2, y: dockLeft.maxY - 4)) && !shortFrame.contains(CGPoint(x: vis.minX + 2, y: dockLeft.minY + 4)),
                  "a short strip: touching the edge near the dock's ends no longer brings it back")
            check(near(EdgeSnapGeometry.sideDockTuckedStripLength(dockHeight: 40, fraction: 0.35), 36) && near(EdgeSnapGeometry.sideDockTuckedStripLength(dockHeight: 300, fraction: .nan), 180),
                  "strip length: at least 36pt; a bad fraction means medium")
            let fallback = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dockLeft, isLeftSide: true, visibleFrame: vis, width: 9, height: .nan)
            check(near(fallback.height, dockLeft.height) && near(fallback.minY, dockLeft.minY), "tucked window: a bad height falls back to the dock's height")

            // Tucked strip settings: defaults, round trip, bad values.
            let fresh = SurfaceSettings()
            check(fresh.tuckedStripStyle == .hairline && fresh.tuckedStripColor == .neutral && fresh.tuckedStripAlerts == .off && fresh.tuckedStripSize == .regular && fresh.tuckedStripLength == .medium, "tucked strip: hairline, neutral, no alerts, regular, medium by default")
            check(TuckedStripAlerts.off.shown(.critical) == .normal && TuckedStripAlerts.criticalOnly.shown(.warning) == .normal
                  && TuckedStripAlerts.criticalOnly.shown(.critical) == .critical && TuckedStripAlerts.all.shown(.warning) == .warning,
                  "strip alerts: off hides all, critical-only hides warnings, all shows both")
            // Saved by the previous build: the old default glass handle and "follow alerts" color.
            let previous = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(#"{"tuckedStripStyle":"glassHandle","tuckedStripColor":"alerts"}"#.utf8))
            check(previous?.tuckedStripStyle == .hairline && previous?.tuckedStripColor == .neutral && previous?.tuckedStripAlerts == .off,
                  "tucked strip: the previous default glass handle moves to the hairline, follow-alerts becomes neutral")
            let chosen = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(#"{"tuckedStripStyle":"glassHandle","tuckedStripAlerts":"all"}"#.utf8))
            check(chosen?.tuckedStripStyle == .glassHandle && chosen?.tuckedStripAlerts == .all, "tucked strip: a glass handle chosen with the new settings is kept")
            var styled = SurfaceSettings()
            styled.tuckedStripStyle = .segments
            styled.tuckedStripAlerts = .criticalOnly
            styled.tuckedStripColor = .custom
            styled.tuckedStripCustomColor = RGBAColor(r: 0.2, g: 0.4, b: 0.9)
            styled.tuckedStripSize = .bold
            styled.tuckedStripLength = .long
            styled.tuckedStripOpacity = 0.55
            let styledRound = (try? JSONEncoder().encode(styled)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
            check(styledRound?.tuckedStripStyle == .segments && styledRound?.tuckedStripAlerts == .criticalOnly && styledRound?.tuckedStripColor == .custom && styledRound?.tuckedStripSize == .bold
                  && styledRound?.tuckedStripLength == .long && styledRound?.tuckedStripOpacity == 0.55
                  && styledRound?.tuckedStripCustomColor == RGBAColor(r: 0.2, g: 0.4, b: 0.9), "tucked strip: every choice is saved")
            let odd = try? JSONDecoder().decode(SurfaceSettings.self, from: Data(#"{"tuckedStripStyle":"wavy","tuckedStripOpacity":7}"#.utf8))
            check(odd?.tuckedStripStyle == .hairline && odd?.effectiveTuckedStripOpacity == 1, "tucked strip: an unknown style falls back, opacity is clamped")
            var faint = SurfaceSettings()
            faint.tuckedStripOpacity = .nan
            check(faint.effectiveTuckedStripOpacity == 0.9, "tucked strip: NaN opacity becomes the default")
            check(near(EdgeSnapGeometry.sideDockFrame(edge: .topRight, anchorRatio: 0.1, platformCount: 2, visibleFrame: vis).maxY, 935), "top corner pins the dock 12pt below the top")
            let dockPanel = EdgeSnapGeometry.sideDockFrame(edge: .left, anchorRatio: 0.5, platformCount: 4, visibleFrame: vis, width: EdgeSnapGeometry.sideDockPanelWidth)
            check(near(dockPanel.width, 64) && near(dockPanel.minY, 363) && near(dockPanel.maxY, 661), "the dock's window is 64pt wide at the same height")
            for count in 0...6 {
                for ratio in [CGFloat(0), 0.5, 1] {
                    let frame = EdgeSnapGeometry.sideDockFrame(edge: .right, anchorRatio: ratio, platformCount: count, visibleFrame: vis)
                    check(vis.contains(frame), "dock with \(count) platforms at ratio \(ratio) stays on screen")
                }
            }

            // Rings inside the dock
            check(near(EdgeSnapGeometry.sideDockItemMidY(index: 0), 79) && near(EdgeSnapGeometry.sideDockItemMidY(index: 1), 135) && near(EdgeSnapGeometry.sideDockItemMidY(index: 5), 359), "ring centres are 56pt apart below the badge")
            check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 30, platformCount: 3) == nil, "the badge is not a platform ring")
            check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 79, platformCount: 3) == 0 && EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 135, platformCount: 3) == 1 && EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 191, platformCount: 3) == 2, "a pointer on a ring's centre finds that ring")
            check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 247, platformCount: 3) == nil && EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 79, platformCount: 0) == nil && EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: .nan, platformCount: 3) == nil, "below the last ring, no platforms, or NaN: no ring")
            for index in 0..<6 {
                check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: EdgeSnapGeometry.sideDockItemMidY(index: index), platformCount: 6) == index, "ring \(index) centre maps back to index \(index)")
            }

            // Detail card beside the hovered ring
            let cardSize = CGSize(width: 267, height: 200)
            let itemY = dockPanel.maxY - EdgeSnapGeometry.sideDockItemMidY(index: 1)
            let cardLeft = EdgeSnapGeometry.sideDetailCardFrame(dockFrame: dockPanel, itemMidY: itemY, cardSize: cardSize, isLeftSide: true, visibleFrame: vis)
            check(near(cardLeft.minX, 64) && near(cardLeft.midY, itemY) && cardLeft.size == cardSize, "left dock: the card opens to its right, centred on the ring")
            check(near(EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: cardLeft, itemMidY: itemY), 100), "an unclamped card points from its middle")
            let dockPanelRight = EdgeSnapGeometry.sideDockFrame(edge: .right, anchorRatio: 0.5, platformCount: 4, visibleFrame: vis, width: EdgeSnapGeometry.sideDockPanelWidth)
            let cardRight = EdgeSnapGeometry.sideDetailCardFrame(dockFrame: dockPanelRight, itemMidY: itemY, cardSize: cardSize, isLeftSide: false, visibleFrame: vis)
            check(near(cardRight.maxX, dockPanelRight.minX) && near(cardRight.minX, 1181), "right dock: the card opens to its left")
            check(near(EdgeSnapGeometry.sideDetailCardFrame(dockFrame: dockPanel, itemMidY: itemY, cardSize: cardSize, isLeftSide: true, visibleFrame: vis, gap: 4).minX, 68), "the gap to the dock is adjustable")

            let dockTop = EdgeSnapGeometry.sideDockFrame(edge: .topLeft, anchorRatio: 0, platformCount: 4, visibleFrame: vis, width: EdgeSnapGeometry.sideDockPanelWidth)
            let topItemY = dockTop.maxY - EdgeSnapGeometry.sideDockItemMidY(index: 0)
            let cardTop = EdgeSnapGeometry.sideDetailCardFrame(dockFrame: dockTop, itemMidY: topItemY, cardSize: cardSize, isLeftSide: true, visibleFrame: vis)
            check(near(cardTop.maxY, 939) && vis.contains(cardTop), "a card near the top is pushed back inside the screen")
            check(near(EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: cardTop, itemMidY: topItemY), 83), "a clamped card's pointer still aims at the ring")
            check(near(EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: cardTop, itemMidY: cardTop.maxY + 50), 30) && near(EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: cardTop, itemMidY: cardTop.minY - 50), 170), "the pointer stays clear of the card's corners")
            let cardNaN = EdgeSnapGeometry.sideDetailCardFrame(dockFrame: dockPanel, itemMidY: .nan, cardSize: cardSize, isLeftSide: true, visibleFrame: vis)
            check(cardNaN.origin.y.isFinite && vis.contains(cardNaN) && EdgeSnapGeometry.sideDetailPointerOffset(cardFrame: cardNaN, itemMidY: .nan).isFinite, "a NaN ring position never reaches the window frame")

            // Dashboard opened from the dock's badge
            let dashboard = CGSize(width: 356, height: 540)
            let openLeft = EdgeSnapGeometry.sideDockExpandedHUDFrame(dockFrame: dockPanel, edge: .left, cardSize: dashboard, visibleFrame: vis)
            check(near(openLeft.minX, 0) && near(openLeft.maxY, dockPanel.maxY) && openLeft.size == dashboard, "dashboard opens flush with the left edge, level with the dock's top")
            check(openLeft.contains(CGPoint(x: 28, y: dockPanel.maxY - 37)), "the badge that was clicked is inside the opened dashboard")
            let openRight = EdgeSnapGeometry.sideDockExpandedHUDFrame(dockFrame: dockPanelRight, edge: .right, cardSize: dashboard, visibleFrame: vis)
            check(near(openRight.maxX, 1512) && openRight.contains(CGPoint(x: 1512 - 28, y: dockPanelRight.maxY - 37)), "right dock: dashboard flush with the right edge, badge inside")
            let dockBottom = EdgeSnapGeometry.sideDockFrame(edge: .bottomLeft, anchorRatio: 0, platformCount: 1, visibleFrame: vis, width: EdgeSnapGeometry.sideDockPanelWidth)
            let openBottom = EdgeSnapGeometry.sideDockExpandedHUDFrame(dockFrame: dockBottom, edge: .bottomLeft, cardSize: dashboard, visibleFrame: vis)
            check(near(openBottom.minY, 87) && openBottom.contains(CGPoint(x: 28, y: dockBottom.maxY - 37)), "a dock at the bottom: dashboard clamped 10pt above the bottom, badge still inside")
            check(near(EdgeSnapGeometry.sideDockTopInset(windowFrame: openBottom, dockFrame: dockBottom), openBottom.maxY - dockBottom.maxY) && EdgeSnapGeometry.sideDockTopInset(windowFrame: openLeft, dockFrame: dockPanel) == 0, "dock top inset: how far the dashboard reaches above the dock")
            check(EdgeSnapGeometry.sideDockTopInset(windowFrame: dockPanel, dockFrame: openLeft.offsetBy(dx: 0, dy: 50)) == 0 && EdgeSnapGeometry.sideDockTopInset(windowFrame: CGRect(x: 0, y: CGFloat.nan, width: 1, height: 1), dockFrame: dockPanel) == 0, "dock top inset: never negative or NaN")
        }

        // Side glass dock on any display, side, height and platform count (G2 / G3): the tucked
        // sliver stays flush with the docked edge and on screen, and while the window is the
        // dashboard's size the dock (drawn `sideDockTopInset` below its top, against its docked side)
        // lands exactly on its own frame and inside the window — no jump when the window shrinks.
        do {
            let displays: [(String, CGRect)] = [
                ("built-in", CGRect(x: 0, y: 77, width: 1512, height: 870)),
                ("external left, lower", CGRect(x: -1920, y: -200, width: 1920, height: 1055)),
                ("external right, higher", CGRect(x: 1512, y: 300, width: 2560, height: 1415)),
                ("short", CGRect(x: 0, y: 0, width: 1280, height: 700)),
            ]
            let dashboard = CGSize(width: EdgeSnapGeometry.expandedHUDWidth, height: 600)
            var allGood = true
            var failures: [String] = []
            for (name, vis) in displays {
                for edge in [DockEdge.left, .right, .bottomLeft, .topRight] {
                    for ratio in [CGFloat(0), 0.37, 1, .nan] {
                        for count in [0, 1, 6] {
                            let dock = EdgeSnapGeometry.sideDockFrame(edge: edge, anchorRatio: ratio, platformCount: count, visibleFrame: vis, width: EdgeSnapGeometry.sideDockPanelWidth)
                            let tucked = EdgeSnapGeometry.sideDockTuckedFrame(dockFrame: dock, isLeftSide: edge.isLeftSide, visibleFrame: vis)
                            let flush = edge.isLeftSide ? abs(tucked.minX - vis.minX) < 0.01 : abs(tucked.maxX - vis.maxX) < 0.01
                            let tuckOK = vis.contains(tucked) && flush && abs(tucked.minY - dock.minY) < 0.01 && abs(tucked.height - dock.height) < 0.01
                                && tucked.width == EdgeSnapGeometry.sideDockTuckedWidth
                            let open = EdgeSnapGeometry.sideDockExpandedHUDFrame(dockFrame: dock, edge: edge, cardSize: dashboard, visibleFrame: vis)
                            let inset = EdgeSnapGeometry.sideDockTopInset(windowFrame: open, dockFrame: dock)
                            // Where the container draws the dock inside the dashboard-sized window.
                            let drawnX = edge.isLeftSide ? open.minX : open.maxX - dock.width
                            let drawn = CGRect(x: drawnX, y: open.maxY - inset - dock.height, width: dock.width, height: dock.height)
                            let foldOK = vis.contains(open) && inset >= 0 && open.contains(drawn)
                                && abs(drawn.minX - dock.minX) < 0.01 && abs(drawn.minY - dock.minY) < 0.01
                            if !(tuckOK && foldOK) {
                                allGood = false
                                failures.append("\(name) \(edge) \(ratio) \(count): tuck \(tuckOK) fold \(foldOK)")
                            }
                        }
                    }
                }
            }
            check(allGood, "side dock on every display/side/height/count: sliver flush and on screen, dock lands on its own frame inside the dashboard window \(failures.prefix(3))")
        }

        // Classic notch outer shell already strokes the perimeter; inner dashboard skips its border.
        do {
            check(!DynamicIslandGeometry.expandedInnerDrawsBorder(presentationStyle: .legacyNotch), "legacy notch skips inner dashboard border to avoid double nested frame")
            check(DynamicIslandGeometry.expandedInnerDrawsBorder(presentationStyle: .floatingPill), "floating pill keeps existing inner dashboard border")
        }

        // Usage grid geometry: odd trailing card spans full width; drag anchor & target hit-testing stay stable.
        do {
            check(!UsageGridGeometry.isFullWidth(index: 0, count: 3) && !UsageGridGeometry.isFullWidth(index: 1, count: 3) && UsageGridGeometry.isFullWidth(index: 2, count: 3), "3-card grid makes the 3rd card full width")
            check(UsageGridGeometry.isFullWidth(index: 0, count: 1), "1-card grid makes the single card full width")
            check((0..<4).allSatisfy { !UsageGridGeometry.isFullWidth(index: $0, count: 4) }, "4-card grid keeps all cards half width")

            let three = UsageGridGeometry.slotFrames(count: 3, containerWidth: 308, rowHeights: [60, 60], columns: 2, spacing: 8)
            check(three.count == 3 && abs(three[0].width - 150) < 0.01 && abs(three[1].minX - 158) < 0.01 && abs(three[2].width - 308) < 0.01 && abs(three[2].minY - 68) < 0.01, "3-card slotFrames match 150+8+150 and full-width 308")

            let four = UsageGridGeometry.slotFrames(count: 4, containerWidth: 308, rowHeights: [60, 60], columns: 2, spacing: 8)
            check(four.count == 4 && four.allSatisfy { abs($0.width - 150) < 0.01 }, "4-card slotFrames stay 2x2 half width")

            let halfFrame = CGRect(x: 0, y: 0, width: 150, height: 60)
            let fullFrame = CGRect(x: 0, y: 68, width: 308, height: 60)
            let frac = UsageGridGeometry.grabFraction(startLocation: CGPoint(x: 112.5, y: 30), in: halfFrame)
            check(abs(frac.x - 0.75) < 0.01 && abs(frac.y - 0.5) < 0.01, "grabFraction normalizes pointer inside half-width card")
            let morphOffset = UsageGridGeometry.dragOffset(location: CGPoint(x: 231, y: 98), grabFraction: frac, frame: fullFrame)
            check(abs(morphOffset.width) < 0.01 && abs(morphOffset.height) < 0.01, "dragOffset keeps proportional cursor anchor when morphing to full width")

            let frames: [AIPlatform: CGRect] = [
                .claude: three[0],
                .antigravity: three[1],
                .gemini: three[2]
            ]
            let order: [AIPlatform] = [.claude, .antigravity, .gemini]
            check(UsageGridGeometry.targetIndex(for: CGPoint(x: 20, y: 20), dragging: .claude, orderedPlatforms: order, frames: frames) == nil, "targetIndex ignores pointer still inside dragged card's own slot")
            check(UsageGridGeometry.targetIndex(for: CGPoint(x: 200, y: 20), dragging: .claude, orderedPlatforms: order, frames: frames) == 1, "targetIndex picks antigravity when dragging claude onto slot 1")
            check(UsageGridGeometry.targetIndex(for: CGPoint(x: 200, y: 90), dragging: .claude, orderedPlatforms: order, frames: frames) == 2, "targetIndex picks full-width bottom gemini card")
        }

        // Direct collapsed sidebar / strip drag placement
        do {
            let vis = CGRect(x: 0, y: 0, width: 1512, height: 900)
            let dockSize = CGSize(width: EdgeSnapGeometry.sideDockPanelWidth, height: EdgeSnapGeometry.sideDockHeight(platformCount: 3))

            let rightSide = EdgeSnapGeometry.collapsedDragPlacement(
                mouseLocation: CGPoint(x: 900, y: 400),
                grabOffsetY: 50,
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(rightSide.edge == .right && rightSide.frame.maxX == vis.maxX, "drag past midX snaps to right edge")

            let leftSide = EdgeSnapGeometry.collapsedDragPlacement(
                mouseLocation: CGPoint(x: 200, y: 400),
                grabOffsetY: 50,
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(leftSide.edge == .left && leftSide.frame.minX == vis.minX, "drag left of midX snaps to left edge")

            let bottomClamp = EdgeSnapGeometry.collapsedDragPlacement(
                mouseLocation: CGPoint(x: 20, y: -50),
                grabOffsetY: 20,
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(bottomClamp.frame.minY == vis.minY + 12 && bottomClamp.anchorRatio == 0, "drag clamps to 12pt above bottom with ratio 0")

            let topClamp = EdgeSnapGeometry.collapsedDragPlacement(
                mouseLocation: CGPoint(x: 20, y: 950),
                grabOffsetY: 20,
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(topClamp.frame.maxY == vis.maxY - 12 && topClamp.anchorRatio == 1, "drag clamps to 12pt below top with ratio 1")

            let roundTrip = EdgeSnapGeometry.sideDockFrame(
                edge: leftSide.edge,
                anchorRatio: leftSide.anchorRatio,
                platformCount: 3,
                visibleFrame: vis,
                width: EdgeSnapGeometry.sideDockPanelWidth
            )
            check(abs(roundTrip.minY - leftSide.frame.minY) < 0.01 && roundTrip.minX == leftSide.frame.minX, "collapsedDragPlacement round-trips identically with sideDockFrame")

            let safeNaN = EdgeSnapGeometry.collapsedDragPlacement(
                mouseLocation: CGPoint(x: 100, y: CGFloat.nan),
                grabOffsetY: CGFloat.nan,
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(safeNaN.frame.minY.isFinite && safeNaN.anchorRatio.isFinite, "non-finite drag inputs stay finite")
        }

        // 120Hz spring & rubber-band sidebar drag physics
        do {
            let vis = CGRect(x: 0, y: 0, width: 1512, height: 900)
            let dockSize = CGSize(width: EdgeSnapGeometry.sideDockPanelWidth, height: EdgeSnapGeometry.sideDockHeight(platformCount: 3))

            // rubberBand: zero, sign, monotonic, strictly bounded below limit, NaN safe
            check(EdgeSnapGeometry.rubberBand(0, limit: 16) == 0, "rubberBand(0) == 0")
            let rb10 = EdgeSnapGeometry.rubberBand(10, limit: 16)
            let rb100 = EdgeSnapGeometry.rubberBand(100, limit: 16)
            let rbNeg = EdgeSnapGeometry.rubberBand(-40, limit: 16)
            check(rb10 > 0 && rb100 > rb10 && rb100 < 16, "rubberBand grows monotonically and stays strictly below limit")
            check(rbNeg < 0 && rbNeg > -16, "rubberBand preserves negative sign")
            check(EdgeSnapGeometry.rubberBand(.nan, limit: 16) == 0 && EdgeSnapGeometry.rubberBand(10, limit: 0) == 0, "rubberBand handles NaN and non-positive limit safely")

            // sidebarDragTarget: small inward pull (< 64pt) stays attached with rubber-band X give
            let pull30 = EdgeSnapGeometry.sidebarDragTarget(
                mouseLocation: CGPoint(x: 50, y: 400),
                grabOffset: CGPoint(x: 20, y: 50),
                panelSize: dockSize,
                visibleFrame: vis,
                currentEdge: .left,
                currentlyDetached: false
            )
            check(!pull30.isDetached && pull30.edge == .left && pull30.origin.x > vis.minX && pull30.origin.x < vis.minX + 16, "small inward pull stays attached with rubber-band X give")

            // sidebarDragTarget: pulling past 64pt peels off into floating pill
            let peel80 = EdgeSnapGeometry.sidebarDragTarget(
                mouseLocation: CGPoint(x: 100, y: 400),
                grabOffset: CGPoint(x: 20, y: 50),
                panelSize: dockSize,
                visibleFrame: vis,
                currentEdge: .left,
                currentlyDetached: false
            )
            check(peel80.isDetached && abs(peel80.origin.x - 80) < 0.01, "pulling past 64pt detaches from edge")

            // sidebarDragTarget: while detached, approaching within 26pt of opposite edge re-attaches
            let nearRight = EdgeSnapGeometry.sidebarDragTarget(
                mouseLocation: CGPoint(x: vis.maxX - dockSize.width + 10, y: 400),
                grabOffset: CGPoint(x: 20, y: 50),
                panelSize: dockSize,
                visibleFrame: vis,
                currentEdge: .right,
                currentlyDetached: true
            )
            check(!nearRight.isDetached && nearRight.edge == .right && nearRight.origin.x == vis.maxX - dockSize.width, "approaching within 26pt of opposite edge re-attaches cleanly")

            // sidebarDragTarget: vertical overscroll applies rubber-band rather than hard brick-wall
            let overTop = EdgeSnapGeometry.sidebarDragTarget(
                mouseLocation: CGPoint(x: 20, y: 980),
                grabOffset: CGPoint(x: 20, y: 50),
                panelSize: dockSize,
                visibleFrame: vis,
                currentEdge: .left,
                currentlyDetached: false
            )
            let normalMaxY = vis.maxY - dockSize.height - 12
            check(overTop.origin.y > normalMaxY && overTop.origin.y < normalMaxY + 26, "vertical overscroll stretches with rubber-band resistance")

            // sidebarReleaseTarget: flicking leftward with velocity crosses midX and lands on .left
            let flickLeft = EdgeSnapGeometry.sidebarReleaseTarget(
                position: CGPoint(x: 820, y: 400),
                velocity: CGPoint(x: -1500, y: 0),
                panelSize: dockSize,
                visibleFrame: vis
            )
            check(flickLeft.edge == .left && flickLeft.frame.minX == vis.minX, "flicking leftward across midX lands on left edge")

            let gentleRight = EdgeSnapGeometry.sidebarReleaseTarget(
                position: CGPoint(x: vis.maxX - dockSize.width, y: 350),
                velocity: CGPoint(x: 0, y: 20),
                panelSize: dockSize,
                visibleFrame: vis
            )
            let roundTrip = EdgeSnapGeometry.sideDockFrame(
                edge: gentleRight.edge,
                anchorRatio: gentleRight.anchorRatio,
                platformCount: 3,
                visibleFrame: vis,
                width: EdgeSnapGeometry.sideDockPanelWidth
            )
            check(gentleRight.edge == .right && abs(roundTrip.minY - gentleRight.frame.minY) < 0.01 && roundTrip.minX == gentleRight.frame.minX, "gentle release round-trips identically with sideDockFrame")

            // stepSidebarSpring + isSidebarSpringSettled: 120Hz convergence
            var pos = CGPoint(x: 1400, y: 100)
            var vel = CGPoint.zero
            let target = CGPoint(x: 0, y: 500)
            for _ in 0..<120 {
                let stepped = EdgeSnapGeometry.stepSidebarSpring(
                    position: pos,
                    velocity: vel,
                    target: target,
                    stiffness: 300,
                    damping: 29,
                    dt: 1.0 / 120.0
                )
                pos = stepped.position
                vel = stepped.velocity
            }
            check(pos.x.isFinite && pos.y.isFinite && hypot(target.x - pos.x, target.y - pos.y) < 0.5, "120Hz spring converges within 0.5pt in 1 second")
            check(EdgeSnapGeometry.isSidebarSpringSettled(position: pos, velocity: vel, target: target), "spring reports settled after convergence")
        }

        // Five EdgeHUDStyle options and style-aware dock geometry
        do {
            check(EdgeHUDStyle.allCases.count == 5 && !EdgeHUDStyle.minimalStrip.isSideDock, "five EdgeHUDStyle cases; minimalStrip is not a side dock")
            let dockStyles: [EdgeHUDStyle] = [.sideGlassDock, .floatingPillDock, .obsidianMinimalDock, .compactRailDock]
            check(dockStyles.allSatisfy { $0.isSideDock && !$0.displayName(english: true).isEmpty && !$0.displayName(english: false).isEmpty }, "all four dock styles report isSideDock and have EN/ZH names")

            for s in dockStyles {
                var settings = SurfaceSettings()
                settings.floatingHUDStyle = s
                check(settings.sideDockAutoHideControlEnabled && !settings.floatingHUDInvisibleEdgeControlEnabled, "\(s.rawValue) enables auto-hide and disables minimal-strip invisible-when-idle")

                for idx in 0..<5 {
                    let midY = EdgeSnapGeometry.sideDockItemMidY(index: idx, style: s)
                    check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: midY, platformCount: 5, style: s) == idx, "\(s.rawValue) ring \(idx) midY maps back to index \(idx)")
                }
                check(EdgeSnapGeometry.sideDockItemIndex(atDistanceFromTop: 10, platformCount: 5, style: s) == nil, "\(s.rawValue) badge area is not a platform ring")
            }

            check(EdgeSnapGeometry.sideDockShapeWidth(for: .compactRailDock) == 44 && EdgeSnapGeometry.sideDockPanelWidth(for: .compactRailDock) < EdgeSnapGeometry.sideDockPanelWidth(for: .floatingPillDock), "compact rail is narrower than floating pill")
            check(EdgeSnapGeometry.sideDockHeight(platformCount: 4, style: .compactRailDock) < EdgeSnapGeometry.sideDockHeight(platformCount: 4, style: .floatingPillDock), "compact rail is shorter than floating pill")
        }
    }
}
