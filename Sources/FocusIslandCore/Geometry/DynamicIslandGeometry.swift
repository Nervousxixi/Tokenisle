import Foundation
import AppKit

public enum CutoutStyle: Equatable, Sendable {
    /// OLED pill cutout (narrow top camera cutout with ~59pt cutoutGapWidth)
    case dynamicIsland
    /// Classic wide notch (> 110pt)
    case notch
    /// External or standard display with no top cutout
    case none
}

public enum IslandPresentationStyle: String, Codable, Equatable, Sendable {
    case floatingPill
    case legacyNotch
}

public enum HardwareStyleOverride: String, Codable, CaseIterable, Equatable, Sendable {
    case automatic
    case dynamicIslandOLED
    case legacyNotch

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .automatic:
            return L10n.t("自动识别屏幕硬件 (推荐)", "Auto-Detect Display (Recommended)", language: language)
        case .dynamicIslandOLED:
            return L10n.t("OLED 悬浮专注岛", "OLED Floating Tokenisle", language: language)
        case .legacyNotch:
            return L10n.t("经典刘海屏 (Notch 贴顶融合)", "Classic Notch (Flush Top)", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }

    /// The style actually used: the manual choice, or for `.automatic` what the display reports.
    public func resolved(detected: IslandPresentationStyle) -> IslandPresentationStyle {
        switch self {
        case .automatic: return detected
        case .dynamicIslandOLED: return .floatingPill
        case .legacyNotch: return .legacyNotch
        }
    }
}

/// What the island is currently showing, independent of where it sits.
public enum IslandVisualState: String, Codable, Equatable, Sendable {
    case hidden
    case collapsed
    case completionAlert
    /// Small control card: what one click on the island opens.
    case compact
    case expanded

    public var isCard: Bool {
        self == .expanded || self == .completionAlert || self == .compact
    }
}

public enum IslandSlotMode: String, Codable, CaseIterable, Equatable, Sendable {
    case centerPrimary
    /// One system audio island (~133pt wide) owns the center: sit right of it.
    case rightSecondaryMusic
    /// One system capture island (~149pt wide, extends further right) owns the center.
    case rightSecondaryCamera
    /// System owns both center and right: sit left.
    case leftCompactPill
    /// The system shows its own activity in the notch (AirPods connecting, other notch HUDs,
    /// see `NotchYieldReason`): a small bubble in the music bubble's place, close beside the
    /// system island, on every display style (classic notch included: the music bubble's gap
    /// from the notch shape), until the activity is over.
    case rightYieldBubble

    public var isRightBubble: Bool {
        self == .rightSecondaryMusic || self == .rightSecondaryCamera || self == .rightYieldBubble
    }

    /// The bubble that makes way for a system notch activity.
    public var isNotchYieldBubble: Bool { self == .rightYieldBubble }
}

public enum IslandSlotOverride: String, Codable, CaseIterable, Equatable, Sendable {
    case automatic
    case alwaysYieldWhenMediaActive
    case forceCenter
    case forceRightBubble
    case forceLeftPill

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .automatic:
            return L10n.t(
                "自动适配（菜单栏隐藏占主岛，移上去回副岛）",
                "Auto (Center in Full Screen)",
                language: language
            )
        case .alwaysYieldWhenMediaActive:
            return L10n.t("有音乐/摄像头时始终在副岛", "Side Bubble During Media or Camera", language: language)
        case .forceCenter:
            return L10n.t("始终占领居中主岛", "Always Center Island", language: language)
        case .forceRightBubble:
            return L10n.t("始终右侧正圆副岛", "Always Right Side Bubble", language: language)
        case .forceLeftPill:
            return L10n.t("始终左侧紧凑微胶囊", "Always Left Compact Pill", language: language)
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

/// Pure layout math for the island: sizes of the collapsed pill / side bubble / cards, where they
/// sit inside the fixed canvas panel, hit rects, and window level offsets. Kept free of AppKit
/// windows so it can be unit-tested. The calibrated constants below were measured on one OLED
/// cutout MacBook Pro; other displays may need small adjustments.
public struct DynamicIslandGeometry: Equatable, Sendable {
    public let screenFrame: CGRect
    public let safeAreaTop: CGFloat
    public let cutoutRect: CGRect
    public let cutoutStyle: CutoutStyle

    public init(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxLeftRect: CGRect?,
        auxRightRect: CGRect?
    ) {
        self.screenFrame = screenFrame
        self.safeAreaTop = safeAreaTop

        if safeAreaTop > 0,
           let left = auxLeftRect,
           let right = auxRightRect,
           !left.isEmpty,
           !right.isEmpty,
           right.minX > left.maxX {
            let gap = right.minX - left.maxX
            let centerX = (left.maxX + right.minX) * 0.5
            self.cutoutRect = CGRect(
                x: centerX - gap * 0.5,
                y: screenFrame.maxY - safeAreaTop,
                width: gap,
                height: safeAreaTop
            )
            self.cutoutStyle = gap <= 110 ? .dynamicIsland : .notch
        } else {
            self.cutoutRect = CGRect(
                x: screenFrame.midX - 30,
                y: screenFrame.maxY - 34,
                width: 60,
                height: 30
            )
            self.cutoutStyle = .none
        }
    }

    public init(screen: NSScreen) {
        self.init(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxLeftRect: screen.auxiliaryTopLeftArea,
            auxRightRect: screen.auxiliaryTopRightArea
        )
    }

    public var hasHardwareCutout: Bool {
        cutoutStyle != .none
    }

    public var presentationStyle: IslandPresentationStyle {
        cutoutStyle == .notch ? .legacyNotch : .floatingPill
    }

    public func effectivePresentationStyle(override: HardwareStyleOverride = .automatic) -> IslandPresentationStyle {
        override.resolved(detected: presentationStyle)
    }

    /// What "Detect display hardware" picks on the display the island uses
    /// (`preferredScreen`). `.floatingPill` when there is no screen at all.
    public static func detectedPresentationStyle(from screens: [NSScreen] = NSScreen.screens) -> IslandPresentationStyle {
        guard let screen = preferredScreen(from: screens) else { return .floatingPill }
        return DynamicIslandGeometry(screen: screen).presentationStyle
    }

    // MARK: - Classic notch (collapsed)
    //
    // Collapsed layout, left to right, mirrored around the hardware notch so the shape needs no
    // horizontal offset to sit dead-center over it:
    //
    //   | fillet | ear | hardware notch (legacyNotchWidth) | ear | fillet |
    //
    // The fillet is the concave top corner of `AppleNotchShape`; nothing is laid out inside it.

    /// Narrowest hardware notch assumed (MacBook Air); also used when the style is forced on a
    /// display without a wide notch.
    public static let legacyNotchMinCutoutWidth: CGFloat = 184
    /// Concave top corner radius of the collapsed notch shape, on each side.
    public static let legacyNotchCollapsedTopFillet: CGFloat = 10
    /// Convex bottom corner radius of the collapsed notch shape.
    public static let legacyNotchCollapsedBottomRadius: CGFloat = 15
    /// Timer mode: a small progress dot on the left, the time on the right ("25:00", or
    /// "1:40:00" scaled down a little). Was 64pt with the tag name, which made the collapsed
    /// shape ~333pt wide and covered menu bar items beside the notch. 44 (was 40) so the time,
    /// centered in its ear, keeps ~5pt clear of both the notch and the outline instead of
    /// sitting ~3pt from the notch.
    public static let legacyNotchEarWidthTimer: CGFloat = 44
    /// Usage-only mode shows a ring + platform logo on the left ear and a percentage on the
    /// right ear, keeping both ears compact and symmetric around the hardware notch.
    public static let legacyNotchEarWidthUsage: CGFloat = 48

    /// Width of each ear beside the hardware notch. Both ears are the same width.
    public static func legacyNotchEarWidth(usageOnly: Bool) -> CGFloat {
        usageOnly ? legacyNotchEarWidthUsage : legacyNotchEarWidthTimer
    }

    /// Width reserved for the hardware notch in the middle of the collapsed shape.
    public var legacyNotchWidth: CGFloat {
        max(cutoutWidth, Self.legacyNotchMinCutoutWidth)
    }

    /// Flush with the hardware notch / menu bar: exactly `max(safeAreaTop, 32)` tall, so nothing
    /// hangs below the menu bar into app title bars.
    public func legacyNotchCollapsedSize(usageOnly: Bool) -> CGSize {
        let side = Self.legacyNotchEarWidth(usageOnly: usageOnly) + Self.legacyNotchCollapsedTopFillet
        return CGSize(
            width: legacyNotchWidth + side * 2,
            height: Self.legacyNotchTopClearance(safeAreaTop: safeAreaTop)
        )
    }

    // MARK: - Calibration measured from OLED cutout display screenshots (2x Retina)
    //
    // System islands are vertically centered 23pt below the screen top.
    // Music island: 133 x 33pt spanning -68.25...+64.75pt around the cutout center.
    // Camera island: 149 x 36pt spanning -67.25...+81.75pt.
    // System secondary circle: 33pt diameter, 7.5pt away from the main island.
    // System expanded Music card: 286pt wide (+/-143pt), corners already +/-131.5pt wide 10pt down.

    public static let nativeIslandCenterY: CGFloat = 23
    public static let nativeIslandGap: CGFloat = 7.5

    /// Compact no-cutout mini-pill dimensions for external displays and non-notched Macs (<= 28pt tall).
    public static let noCutoutPillWidthTimer: CGFloat = 98
    public static let noCutoutPillWidthUsage: CGFloat = 88
    public static let noCutoutPillHeight: CGFloat = 24
    public static let noCutoutTopInset: CGFloat = 2

    public func collapsedPrimarySize(
        presentationStyle: IslandPresentationStyle,
        usageOnly: Bool
    ) -> CGSize {
        if presentationStyle == .legacyNotch {
            return legacyNotchCollapsedSize(usageOnly: usageOnly)
        }
        if cutoutStyle == .none {
            return CGSize(
                width: usageOnly ? Self.noCutoutPillWidthUsage : Self.noCutoutPillWidthTimer,
                height: Self.noCutoutPillHeight
            )
        }
        let leftWing = Self.primaryLeftWing(usageOnly: usageOnly)
        let rightWing = Self.primaryRightWing(usageOnly: usageOnly)
        return CGSize(
            width: cutoutWidth + leftWing + rightWing,
            height: Self.primaryPillHeight
        )
    }

    /// 39pt tall, 3.0...42.0pt below the screen top (center 22.5pt): keeps the 3.0pt top inset
    /// while trimming 1pt off the bottom edge, clearing macOS's 40.0pt safeAreaTop by +2.0pt and
    /// the idle `MenuBarAgent` cutout mask (39.5pt) by +2.5pt inside the 45–46pt menu bar.
    public static let primaryPillHeight: CGFloat = 39
    /// Timer mode: 32 + 59 + 50 = 141pt on a 59pt cutout, proportioned for the r = 19pt capsule ends.
    public static let primaryLeftWing: CGFloat = 32
    /// Usage-only mode shows a ring + platform logo on the left wing (`56pt`), matching the
    /// `56pt` right wing so the pill sits dead-center over the camera cutout (`171 x 38pt`) with
    /// generous clearance outside the hover-swollen system cutout mask.
    public static let primaryLeftWingUsage: CGFloat = 56
    /// 32 + 59 + 50 = 141pt: 50pt right wing gives the time comfortable breathing room inside the
    /// r = 19pt right cap while keeping the +9pt right offset.
    public static let primaryRightWing: CGFloat = 50
    /// Usage-only mode shows only the percentage on the right wing (`56pt`), mirroring the left.
    public static let primaryRightWingUsage: CGFloat = 56

    public static func primaryLeftWing(usageOnly: Bool) -> CGFloat {
        usageOnly ? primaryLeftWingUsage : primaryLeftWing
    }

    public static func primaryRightWing(usageOnly: Bool) -> CGFloat {
        usageOnly ? primaryRightWingUsage : primaryRightWing
    }

    /// The pill shifts horizontally by half the difference between its right and left wings.
    /// In timer mode (`28` vs `46`), it shifts `+9pt` right; in usage-only mode (`46` vs `46`), `0pt`.
    public static func primaryOffsetX(
        leftWing: CGFloat = primaryLeftWing,
        rightWing: CGFloat = primaryRightWing
    ) -> CGFloat {
        (rightWing - leftWing) * 0.5
    }

    public static let compactCardWidth: CGFloat = 336

    /// Physical clearance from the top screen edge needed so card headers sit below a classic
    /// hardware notch (~184–200pt wide, ~32–38pt tall) instead of being hidden behind it.
    public static func legacyNotchTopClearance(safeAreaTop: CGFloat) -> CGFloat {
        max(safeAreaTop, 32)
    }

    /// Gap between the bottom of the hardware notch and the first row of the full dashboard.
    public static let legacyNotchDashboardGap: CGFloat = 8
    /// The usage-only header is a short row of small icons, so it can sit a little closer.
    public static let legacyNotchDashboardGapUsageOnly: CGFloat = 6

    /// Extra top padding the full dashboard adds on top of its own all-round `basePadding` on a
    /// classic notch, so its first row starts the same small gap below the notch on every model
    /// (32pt MacBook Air, 38pt 14"/16" MacBook Pro) instead of stacking both paddings.
    public static func legacyNotchDashboardTopPadding(
        safeAreaTop: CGFloat,
        basePadding: CGFloat = 18,
        usageOnly: Bool = false
    ) -> CGFloat {
        let gap = usageOnly ? legacyNotchDashboardGapUsageOnly : legacyNotchDashboardGap
        return max(legacyNotchTopClearance(safeAreaTop: safeAreaTop) + gap - basePadding, 0)
    }

    /// Whether a card header splits left/right around the camera cutout on the top row.
    /// Only fits the narrow OLED pill cutout; a classic wide notch leaves too little width on
    /// either side, so `.legacyNotch` drops the header below the notch instead.
    public static func cardHeaderWrapsCutout(
        slotMode: IslandSlotMode,
        presentationStyle: IslandPresentationStyle
    ) -> Bool {
        slotMode == .centerPrimary && presentationStyle == .floatingPill
    }

    /// The small card is laid out in fixed rows, so its height follows from which modules are on
    /// (plus top notch clearance in `.legacyNotch` so the header sits below the physical notch).
    public static func compactCardSize(
        showTimer: Bool,
        showUsage: Bool,
        presentationStyle: IslandPresentationStyle = .floatingPill,
        safeAreaTop: CGFloat = 0
    ) -> CGSize {
        let height: CGFloat
        switch (showTimer, showUsage) {
        case (true, true): height = 150
        case (true, false): height = 124
        default: height = 142
        }
        let extra = presentationStyle == .legacyNotch ? legacyNotchTopClearance(safeAreaTop: safeAreaTop) : 0
        return CGSize(width: compactCardWidth, height: height + extra)
    }

    public static let expandedCardWidth: CGFloat = 344
    /// Upper bound fits the dashboard with five or six usage platforms (three rows of cards).
    public static let expandedCardHeightRange: ClosedRange<CGFloat> = 180...720

    public static func clampedExpandedHeight(_ measured: CGFloat) -> CGFloat {
        min(max(measured.rounded(.up), expandedCardHeightRange.lowerBound), expandedCardHeightRange.upperBound)
    }
    /// 3.0pt: top inset of the 39pt collapsed pill (`3.0...42.0pt`, center 22.5pt).
    public static let primaryPillTopInset: CGFloat = 3.0

    public static let secondaryTopInset: CGFloat = 6.5
    public static let rightBubbleDiameter: CGFloat = 33
    public static let rightBubbleMusicOffsetX: CGFloat = 89.0
    public static let rightBubbleCameraOffsetX: CGFloat = 105.5
    /// Right edge 7.5pt left of the system island (-67.25pt); kept narrow so the rounded left cap
    /// stays inside the corner of the system's expanded card.
    public static let leftCompactSize = CGSize(width: 58, height: 33)
    public static let leftCompactOffsetX: CGFloat = -103.75

    /// Centre of the yield bubble on a classic notch, relative to the cutout centre. The music
    /// bubble is not drawn on a classic notch, so this keeps its spacing instead: right edge of the
    /// collapsed classic-notch shape (narrowest notch 184 / 2 + timer ear 44 + fillet 10 = 146pt),
    /// plus the music bubble's gap to the system island (`nativeIslandGap`, 7.5pt), plus the
    /// bubble radius (16.5pt) = 170pt. On pill-cutout and no-cutout screens the yield bubble uses
    /// the music bubble's own offset (`rightBubbleMusicOffsetX`).
    public static let notchYieldLegacyBubbleOffsetX: CGFloat =
        legacyNotchMinCutoutWidth * 0.5 + legacyNotchEarWidthTimer + legacyNotchCollapsedTopFillet
        + nativeIslandGap + rightBubbleDiameter * 0.5
    /// On a classic notch the activity is flush with the top edge; the bubble sits 2.5pt below it
    /// so it stays inside the 32–38pt menu bar.
    public static let notchYieldBubbleLegacyTopInset: CGFloat = 2.5

    /// Cards drop from just under the system island when one is present. Centered, they start 2pt
    /// from the screen edge: the system's cutout shape (layer 26, under our cards) swells up to
    /// about 3pt from the edge when the pointer is over it, and a card starting lower lets that
    /// swelling show above the card.
    public static let centerCardTopInset: CGFloat = 2
    public static let splitCardTopInset: CGFloat = 48
    public static let expandedCardSize = CGSize(width: 344, height: 548)
    public static let completionCardSize = CGSize(width: 336, height: 132)

    public static func completionCardSize(
        presentationStyle: IslandPresentationStyle,
        safeAreaTop: CGFloat = 0
    ) -> CGSize {
        let extra = presentationStyle == .legacyNotch ? legacyNotchTopClearance(safeAreaTop: safeAreaTop) : 0
        return CGSize(width: completionCardSize.width, height: completionCardSize.height + extra)
    }

    /// The outer `AppleNotchShape` shell already strokes the perimeter on classic-notch displays,
    /// so the inset `MainDashboardView` skips its own rounded-rect border there to avoid nested frames.
    public static func expandedInnerDrawsBorder(presentationStyle: IslandPresentationStyle) -> Bool {
        presentationStyle != .legacyNotch
    }

    /// Extra clickable margin around the drawn collapsed shape (kept below `nativeIslandGap`).
    public static let collapsedHitMargin: CGFloat = 2

    /// Window level offset relative to mainMenu (24):
    /// +3 (layer 27, above MenuBarAgent 26) when holding centerPrimary so touches over the camera cutout
    /// reach our hit panel; +1 (layer 25, below MenuBarAgent 26) when beside a system island so an
    /// expanded system card covers us and takes its own clicks/touches.
    public static func collapsedHitLayerOffset(for slotMode: IslandSlotMode) -> Int {
        slotMode == .centerPrimary ? 3 : 1
    }

    /// Whether an open card puts a full-screen invisible backdrop under itself. Never: the
    /// backdrop used the click that closed the card, so that click never reached the window or
    /// menu it was aimed at, and the app felt stuck. Clicks outside an open card are watched by the
    /// click-outside monitors instead, which close the card and let the click through.
    public static func shouldShowDismissBackdrop(for visualState: IslandVisualState) -> Bool {
        false
    }

    public static func collapsedDrawnSize(
        slotMode: IslandSlotMode,
        primarySize: CGSize,
        presentationStyle: IslandPresentationStyle = .floatingPill,
        cutoutStyle: CutoutStyle = .dynamicIsland
    ) -> CGSize {
        // The yield bubble is the one slot every display style draws (see `.rightYieldBubble`).
        if slotMode == .rightYieldBubble {
            return CGSize(width: rightBubbleDiameter, height: rightBubbleDiameter)
        }
        if presentationStyle == .legacyNotch || (cutoutStyle == .none && presentationStyle == .floatingPill) {
            return primarySize
        }
        switch slotMode {
        case .centerPrimary:
            return primarySize
        case .rightSecondaryMusic, .rightSecondaryCamera, .rightYieldBubble:
            return CGSize(width: rightBubbleDiameter, height: rightBubbleDiameter)
        case .leftCompactPill:
            return leftCompactSize
        }
    }

    /// Horizontal center of the collapsed shape relative to the cutout center.
    public static func collapsedOffsetX(
        slotMode: IslandSlotMode,
        primaryLeftWing: CGFloat = DynamicIslandGeometry.primaryLeftWing,
        primaryRightWing: CGFloat = DynamicIslandGeometry.primaryRightWing,
        presentationStyle: IslandPresentationStyle = .floatingPill,
        cutoutStyle: CutoutStyle = .dynamicIsland,
        yieldBubbleOffsetX: CGFloat? = nil
    ) -> CGFloat {
        // The yield bubble sits exactly where the music bubble sits on a pill cutout, close beside
        // the system island; a classic notch keeps the music bubble's gap from its own shape.
        if slotMode == .rightYieldBubble {
            if let custom = yieldBubbleOffsetX, custom.isFinite {
                return custom
            }
            return presentationStyle == .legacyNotch ? notchYieldLegacyBubbleOffsetX : rightBubbleMusicOffsetX
        }
        if presentationStyle == .legacyNotch || (cutoutStyle == .none && presentationStyle == .floatingPill) {
            return 0
        }
        switch slotMode {
        case .centerPrimary: return primaryOffsetX(leftWing: primaryLeftWing, rightWing: primaryRightWing)
        case .rightSecondaryMusic, .rightYieldBubble: return rightBubbleMusicOffsetX
        case .rightSecondaryCamera: return rightBubbleCameraOffsetX
        case .leftCompactPill: return leftCompactOffsetX
        }
    }

    public static func collapsedTopInset(
        slotMode: IslandSlotMode,
        presentationStyle: IslandPresentationStyle = .floatingPill,
        cutoutStyle: CutoutStyle = .dynamicIsland
    ) -> CGFloat {
        if slotMode == .rightYieldBubble {
            if presentationStyle == .legacyNotch { return notchYieldBubbleLegacyTopInset }
            return cutoutStyle == .none ? noCutoutTopInset : secondaryTopInset
        }
        if presentationStyle == .legacyNotch { return 0 }
        if cutoutStyle == .none { return noCutoutTopInset }
        return slotMode == .centerPrimary ? primaryPillTopInset : secondaryTopInset
    }

    public static func cardTopInset(
        slotMode: IslandSlotMode,
        presentationStyle: IslandPresentationStyle = .floatingPill
    ) -> CGFloat {
        if presentationStyle == .legacyNotch { return 0 }
        return slotMode == .centerPrimary ? centerCardTopInset : splitCardTopInset
    }

    public var cutoutCenterX: CGFloat {
        cutoutRect.midX
    }

    public var cutoutWidth: CGFloat {
        cutoutRect.width
    }

    /// Size of the island's transparent canvas panel; large enough for the tallest card.
    /// 520pt wide (widened from 440 for an earlier, farther yield bubble). The yield bubble now
    /// sits where the music bubble does (centre 89pt right of the cutout; 170pt on a classic
    /// notch), so 440 would fit too; 520 is kept to avoid moving anything else.
    public static let fixedCanvasSize = CGSize(width: 520, height: 780)

    /// Fixed transparent canvas rect used by the Dynamic Island NSPanel so it NEVER resizes during expand/collapse/split.
    public func fixedCanvasRect(
        width: CGFloat = DynamicIslandGeometry.fixedCanvasSize.width,
        height: CGFloat = DynamicIslandGeometry.fixedCanvasSize.height,
        topMargin: CGFloat = 0
    ) -> CGRect {
        let clampedX = min(
            max(cutoutCenterX - width * 0.5, screenFrame.minX + 8),
            screenFrame.maxX - width - 8
        )
        let y = screenFrame.maxY - topMargin - height
        return CGRect(x: clampedX, y: y, width: width, height: height)
    }

    /// Active clickable/hoverable hit rect inside the fixed canvas (AppKit bottom-left origin coordinates).
    /// The canvas top edge is the screen top edge, so top insets are measured from `panelSize.height`.
    public static func activeHitRectInPanel(
        presentationStyle: IslandPresentationStyle = .floatingPill,
        cutoutStyle: CutoutStyle = .dynamicIsland,
        visualState: IslandVisualState,
        slotMode: IslandSlotMode,
        panelSize: CGSize,
        collapsedSize: CGSize = CGSize(width: 141, height: DynamicIslandGeometry.primaryPillHeight),
        primaryLeftWing: CGFloat = DynamicIslandGeometry.primaryLeftWing,
        primaryRightWing: CGFloat = DynamicIslandGeometry.primaryRightWing,
        yieldBubbleOffsetX: CGFloat? = nil,
        expandedHeight: CGFloat = DynamicIslandGeometry.expandedCardSize.height,
        compactSize: CGSize = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true),
        completionSize: CGSize = DynamicIslandGeometry.completionCardSize
    ) -> CGRect {
        let midX = panelSize.width * 0.5
        switch visualState {
        case .expanded, .completionAlert, .compact:
            let baseSize: CGSize
            switch visualState {
            case .expanded: baseSize = CGSize(width: expandedCardWidth, height: expandedHeight)
            case .compact: baseSize = compactSize
            default: baseSize = completionSize
            }
            let width = baseSize.width + (presentationStyle == .legacyNotch ? 24 : 0)
            let top = cardTopInset(slotMode: slotMode, presentationStyle: presentationStyle)
            return CGRect(
                x: midX - width * 0.5,
                y: panelSize.height - top - baseSize.height,
                width: width,
                height: baseSize.height
            )
        case .hidden:
            // Hidden while a system activity is in the notch: nothing to wake from until it ends.
            if slotMode == .rightYieldBubble { return .zero }
            if presentationStyle == .legacyNotch {
                // A classic notch has no system island beside it, so the slot never matters: the
                // hidden island always wakes from the notch. The rect stays inside the hardware
                // notch's own footprint, so it never takes clicks meant for menu bar items.
                let w = min(collapsedSize.width, legacyNotchMinCutoutWidth)
                let h = collapsedSize.height
                return CGRect(x: midX - w * 0.5, y: panelSize.height - h, width: w, height: h)
            }
            // Only wake from the center; never sit on top of a system island.
            guard slotMode == .centerPrimary else { return .zero }
            let w: CGFloat = 96
            let h = primaryPillTopInset + primaryPillHeight
            return CGRect(x: midX - w * 0.5, y: panelSize.height - h, width: w, height: h)
        case .collapsed:
            let drawn = collapsedDrawnSize(slotMode: slotMode, primarySize: collapsedSize, presentationStyle: presentationStyle, cutoutStyle: cutoutStyle)
            let top = collapsedTopInset(slotMode: slotMode, presentationStyle: presentationStyle, cutoutStyle: cutoutStyle)
            let m = collapsedHitMargin
            let w = drawn.width + m * 2
            // Reaches up to the screen edge so a pointer slammed to the top still hits. The classic
            // notch is flush with the menu bar, so it gets no margin below: the hit area must not
            // reach into the title bars of windows underneath.
            let bottomMargin: CGFloat = presentationStyle == .legacyNotch ? 0 : m
            let h = top + drawn.height + bottomMargin
            return CGRect(
                x: midX + collapsedOffsetX(slotMode: slotMode, primaryLeftWing: primaryLeftWing, primaryRightWing: primaryRightWing, presentationStyle: presentationStyle, cutoutStyle: cutoutStyle, yieldBubbleOffsetX: yieldBubbleOffsetX) - w * 0.5,
                y: panelSize.height - h,
                width: w,
                height: h
            )
        }
    }

    public static func hoverKeepAliveRectInPanel(
        presentationStyle: IslandPresentationStyle = .floatingPill,
        cutoutStyle: CutoutStyle = .dynamicIsland,
        visualState: IslandVisualState,
        slotMode: IslandSlotMode,
        panelSize: CGSize,
        collapsedSize: CGSize = CGSize(width: 141, height: DynamicIslandGeometry.primaryPillHeight),
        primaryLeftWing: CGFloat = DynamicIslandGeometry.primaryLeftWing,
        primaryRightWing: CGFloat = DynamicIslandGeometry.primaryRightWing,
        yieldBubbleOffsetX: CGFloat? = nil,
        expandedHeight: CGFloat = DynamicIslandGeometry.expandedCardSize.height,
        compactSize: CGSize = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true),
        completionSize: CGSize = DynamicIslandGeometry.completionCardSize,
        margin: CGFloat = 12
    ) -> CGRect {
        let cardRect = activeHitRectInPanel(
            presentationStyle: presentationStyle,
            cutoutStyle: cutoutStyle,
            visualState: visualState,
            slotMode: slotMode,
            panelSize: panelSize,
            collapsedSize: collapsedSize,
            primaryLeftWing: primaryLeftWing,
            primaryRightWing: primaryRightWing,
            yieldBubbleOffsetX: yieldBubbleOffsetX,
            expandedHeight: expandedHeight,
            compactSize: compactSize,
            completionSize: completionSize
        )
        guard visualState.isCard else { return cardRect }

        let triggerRect = activeHitRectInPanel(
            presentationStyle: presentationStyle,
            cutoutStyle: cutoutStyle,
            visualState: .collapsed,
            slotMode: slotMode,
            panelSize: panelSize,
            collapsedSize: collapsedSize,
            primaryLeftWing: primaryLeftWing,
            primaryRightWing: primaryRightWing,
            yieldBubbleOffsetX: yieldBubbleOffsetX,
            expandedHeight: expandedHeight,
            compactSize: compactSize,
            completionSize: completionSize
        )
        let combined = cardRect.union(triggerRect)
        return CGRect(
            x: combined.minX - margin,
            y: combined.minY - margin,
            width: combined.width + margin * 2,
            height: panelSize.height - (combined.minY - margin)
        )
    }

    /// Floating capsule pill frame in global AppKit coordinates (bottom-left origin).
    /// Reserves `cutoutWidth` in the middle so nothing is drawn behind the physical camera pill.
    public func collapsedIslandRect(
        leftWingWidth: CGFloat = DynamicIslandGeometry.primaryLeftWing,
        rightWingWidth: CGFloat = DynamicIslandGeometry.primaryRightWing,
        islandHeight: CGFloat = DynamicIslandGeometry.primaryPillHeight,
        topMargin: CGFloat = DynamicIslandGeometry.primaryPillTopInset
    ) -> CGRect {
        let totalWidth = cutoutWidth + leftWingWidth + rightWingWidth
        let x = cutoutCenterX - cutoutWidth * 0.5 - leftWingWidth
        let y = screenFrame.maxY - topMargin - islandHeight
        return CGRect(x: x, y: y, width: totalWidth, height: islandHeight)
    }

    /// Picks the built-in display with hardware Dynamic Island / Notch first, falling back to main screen.
    public static func preferredScreen(from screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        if let cutoutScreen = screens.first(where: {
            $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil
        }) {
            return cutoutScreen
        }
        return NSScreen.main ?? screens.first
    }
}

/// Window levels of the collapsed island, as offsets above `NSWindow.Level.mainMenu` (24).
/// `canvasOffset` is the drawn canvas panel, `hitOffset` the invisible collapsed hit panel.
public struct IslandCollapsedLevels: Equatable, Sendable {
    public let canvasOffset: Int
    public let hitOffset: Int

    public init(canvasOffset: Int, hitOffset: Int) {
        self.canvasOffset = canvasOffset
        self.hitOffset = hitOffset
    }
}

/// Screen type + slot → window levels of the collapsed island. One pure function shared by the
/// panel and the tests, so the drawn canvas and its hit panel can never disagree by accident.
///
/// `MenuBarAgent` (the system) keeps a full-screen window at layer 26 (mainMenu + 2) and draws the
/// system islands, the cutout mask and notch activities (AirPods connecting) inside it:
/// - offset 1 (layer 25) is under that window: anything the system draws there covers us;
/// - offset 3 (layer 27) is above it: we cover whatever the system draws there.
public enum IslandWindowLevelPolicy {
    /// Layer 25: under the system's layer-26 window.
    public static let belowSystemOffset = 1
    /// Layer 27: above the system's layer-26 window (also used by open cards).
    public static let aboveSystemOffset = 3

    /// `TOKENISLE_YIELD_ABOVE_SYSTEM=1` (also `true` / `yes` / `on`): an A/B switch for real-machine
    /// tests on a pill-cutout display, putting the yield bubble above the system layer there too.
    /// Off by default (the bubble stays under the system activity, like the Music bubble).
    public static func yieldBubbleAboveSystem(environment: [String: String]) -> Bool {
        let raw = (environment["TOKENISLE_YIELD_ABOVE_SYSTEM"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
    }

    /// - Classic notch (`.legacyNotch`): always above the system layer, the yield bubble included.
    ///   The centre shape has always used layer 27 there; the yield bubble used layer 25 in 054.
    /// - Full-Screen Space with hidden menu bar (`!menuBarVisible`): macOS hides system islands and
    ///   raises `MenuBarAgent`'s opaque black `1512×45` top bar to layer 25 (`belowSystemOffset`),
    ///   so the collapsed canvas and hit panel must sit at layer 27 (`aboveSystemOffset`) until the
    ///   menu bar slides back in.
    /// - Pill cutout / no cutout (`.floatingPill`):
    ///   - yield bubble: under the system layer (it sits beside a system notch activity, like the
    ///     Music bubble), unless `yieldBubbleAboveSystem`;
    ///   - other slots: canvas under the system layer unless the slot override is "always centre";
    ///     hit panel above it in the centre slot (taps over the cutout must reach us) and under it
    ///     beside a system island (`DynamicIslandGeometry.collapsedHitLayerOffset`).
    public static func collapsedLevels(
        presentationStyle: IslandPresentationStyle,
        slotMode: IslandSlotMode,
        slotOverride: IslandSlotOverride,
        yieldBubbleAboveSystem: Bool = false,
        menuBarVisible: Bool = true
    ) -> IslandCollapsedLevels {
        if presentationStyle == .legacyNotch {
            return IslandCollapsedLevels(canvasOffset: aboveSystemOffset, hitOffset: aboveSystemOffset)
        }
        if !menuBarVisible {
            return IslandCollapsedLevels(canvasOffset: aboveSystemOffset, hitOffset: aboveSystemOffset)
        }
        if slotMode.isNotchYieldBubble {
            let offset = yieldBubbleAboveSystem ? aboveSystemOffset : belowSystemOffset
            return IslandCollapsedLevels(canvasOffset: offset, hitOffset: offset)
        }
        let canvas = slotOverride == .forceCenter ? aboveSystemOffset : belowSystemOffset
        return IslandCollapsedLevels(
            canvasOffset: canvas,
            hitOffset: DynamicIslandGeometry.collapsedHitLayerOffset(for: slotMode)
        )
    }
}

/// Pure decision rule for collapsing an open island card when a global mouse/touch event
/// arrives for another process.
public enum OutsideDismissPolicy {
    public static let openGraceSeconds: TimeInterval = 0.22

    /// Global monitors only receive events targeted at OTHER processes (never our own layer-27
    /// card). So any outside event targeting another app collapses the card immediately even when
    /// a touchscreen tap leaves `NSEvent.mouseLocation` stale inside the card rect. Only events
    /// aimed at `MenuBarAgent` inside the card rect (cutout overlap), within the open grace
    /// window, or while an auxiliary popover/menu is open are ignored.
    public static func shouldCollapseOnGlobalEvent(
        elapsedSinceOpen: TimeInterval,
        targetOwnerName: String?,
        systemIslandOwnerName: String = "MenuBarAgent",
        pointInsideCard: Bool,
        hasOpenPopup: Bool
    ) -> Bool {
        guard elapsedSinceOpen >= openGraceSeconds, !hasOpenPopup else { return false }
        if targetOwnerName == systemIslandOwnerName && pointInsideCard {
            return false
        }
        return true
    }
}
