import SwiftUI
import TokenisleCore

@MainActor
final class DynamicIslandViewModel: ObservableObject {
    @Published var state: IslandVisualState = .collapsed
    @Published var cutoutStyle: CutoutStyle = .dynamicIsland
    @Published var cutoutWidth: CGFloat = 59
    @Published var safeAreaTop: CGFloat = 32
    @Published var collapsedSize: CGSize = CGSize(width: 141, height: DynamicIslandGeometry.primaryPillHeight)
    @Published var isHovering: Bool = false
    @Published var slotMode: IslandSlotMode = .centerPrimary
    @Published var presentationStyle: IslandPresentationStyle = .floatingPill
    var usesCompactNoCutoutPill: Bool {
        presentationStyle == .floatingPill && cutoutStyle == .none
    }
    /// Briefly true after a right-click / Option-click quick toggle, for a tactile squeeze.
    @Published var quickPulse: Bool = false
    /// Timer module off: the collapsed island shows the busiest AI platform instead of the timer.
    @Published var usageOnly: Bool = false
    @Published var primaryLeftWing: CGFloat = DynamicIslandGeometry.primaryLeftWing
    @Published var primaryRightWing: CGFloat = DynamicIslandGeometry.primaryRightWing
    @Published var yieldBubbleOffsetX: CGFloat? = nil
    /// Measured height of the dashboard, so the card is exactly as tall as what is switched on.
    @Published var expandedHeight: CGFloat = DynamicIslandGeometry.expandedCardSize.height
    @Published var compactSize: CGSize = DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true)
    @Published var completionSize: CGSize = DynamicIslandGeometry.completionCardSize
    /// Cards are mounted only while open or animating open/closed so collapsed state never renders
    /// invisible offscreen blur/gradient subtrees every second.
    @Published var mountExpandedCard: Bool = false
    @Published var mountCompactCard: Bool = false
    /// Set by the panel only under `TOKENISLE_NOTCH_DIAG=1`: told where SwiftUI laid out the island
    /// shell (canvas coordinates, offset included) whenever that frame changes.
    var onIslandFrameChange: ((CGRect) -> Void)?
}

/// Frame of the island shell in the canvas, for the 055 diagnostics.
private struct IslandFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct DashboardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Traces a rounded capsule perimeter clockwise starting from 12 o'clock top-center
/// so `.trim(from: 0, to: fraction)` highlights exact stage % around the entire Dynamic Island pill.
struct CapsulePerimeterShape: InsettableShape {
    var insetAmount: CGFloat = 0
    /// Part of the top edge (x range in the shape's own frame) the path leaves out. The system
    /// draws its camera-cutout mask over the pill there, so a progress stroke under it would
    /// vanish: the path starts at the gap's right end and ends at its left end, and all of
    /// `trim(0...1)` stays visible. nil runs the full loop from the top middle.
    var topGap: ClosedRange<CGFloat>? = nil

    func inset(by amount: CGFloat) -> CapsulePerimeterShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in fullRect: CGRect) -> Path {
        let rect = fullRect.insetBy(dx: insetAmount, dy: insetAmount)
        var path = Path()
        let r = min(rect.width, rect.height) * 0.5
        let straight = (rect.minX + r)...(rect.maxX - r)
        let startX: CGFloat
        let endX: CGFloat
        if let gap = topGap, gap.lowerBound < gap.upperBound {
            startX = min(max(gap.upperBound, straight.lowerBound), straight.upperBound)
            endX = min(max(gap.lowerBound, straight.lowerBound), startX)
        } else {
            startX = rect.midX
            endX = rect.midX
        }
        let topRightArcCenter = CGPoint(x: rect.maxX - r, y: rect.midY)
        let bottomLeftArcCenter = CGPoint(x: rect.minX + r, y: rect.midY)

        path.move(to: CGPoint(x: startX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: topRightArcCenter,
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(
            center: bottomLeftArcCenter,
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: endX, y: rect.minY))
        return path
    }
}

struct DynamicIslandContentView: View {
    @ObservedObject var vm: DynamicIslandViewModel
    @ObservedObject var timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    @ObservedObject var keepAwake: KeepAwakeController

    let onTapCollapsed: () -> Void
    let onCollapse: () -> Void
    let onDismissCompletion: () -> Void
    let onOpenSettings: () -> Void
    let onConnectPlatform: (AIPlatform) -> Void
    var onOpenHistory: () -> Void = {}
    var onOpenFullScreenFocus: (() -> Void)? = nil

    /// Quick slot whose wheels popover is open (from its right-click menu).

    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private var en: Bool { lang == .english }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }
    private var phaseTitle: String {
        timerStore.mode == .pomodoro
            ? timerStore.phase.displayName(language: lang)
            : TimerMode.stopwatch.displayName(language: lang)
    }

    var body: some View {
        let palette = themeManager.activePalette
        let isExpanded = (vm.state == .expanded)
        let isAlert = (vm.state == .completionAlert)
        let isCompact = (vm.state == .compact)
        let isCard = vm.state.isCard
        let isHidden = (vm.state == .hidden)
        let isNotch = (vm.presentationStyle == .legacyNotch)
        // The yield bubble (system notch activity on screen) is a round bubble on a classic notch
        // too; cards never use that slot (the panel keeps the base slot while a card is open).
        let drawsNotchShape = isNotch && !vm.slotMode.isNotchYieldBubble
        let fraction = timerStore.completedFraction

        let drawn = DynamicIslandGeometry.collapsedDrawnSize(
            slotMode: vm.slotMode,
            primarySize: vm.collapsedSize,
            presentationStyle: vm.presentationStyle,
            cutoutStyle: vm.cutoutStyle
        )
        let targetSize: CGSize = {
            if isExpanded {
                return CGSize(width: DynamicIslandGeometry.expandedCardWidth + (isNotch ? 24 : 0), height: vm.expandedHeight)
            }
            if isAlert {
                return CGSize(
                    width: vm.completionSize.width + (isNotch ? 24 : 0),
                    height: vm.completionSize.height
                )
            }
            if isCompact {
                return CGSize(width: vm.compactSize.width + (isNotch ? 24 : 0), height: vm.compactSize.height)
            }
            return drawn
        }()
        let cornerRadius: CGFloat = isExpanded ? 32 : ((isAlert || isCompact) ? 30 : targetSize.height * 0.5)
        let notchTopRadius: CGFloat = isCard ? 12 : DynamicIslandGeometry.legacyNotchCollapsedTopFillet
        let notchBottomRadius: CGFloat = isCard ? 28 : DynamicIslandGeometry.legacyNotchCollapsedBottomRadius
        let offsetX: CGFloat = isCard
            ? 0
            : DynamicIslandGeometry.collapsedOffsetX(
                slotMode: vm.slotMode,
                primaryLeftWing: vm.primaryLeftWing,
                primaryRightWing: vm.primaryRightWing,
                presentationStyle: vm.presentationStyle,
                cutoutStyle: vm.cutoutStyle,
                yieldBubbleOffsetX: vm.yieldBubbleOffsetX
            )
        let topPad: CGFloat = isCard
            ? DynamicIslandGeometry.cardTopInset(slotMode: vm.slotMode, presentationStyle: vm.presentationStyle)
            : DynamicIslandGeometry.collapsedTopInset(slotMode: vm.slotMode, presentationStyle: vm.presentationStyle, cutoutStyle: vm.cutoutStyle)
        // System islands do not grow under the pointer, so neither does this one; hovering only
        // brightens the edge. The squeeze is feedback for the right-click quick toggle.
        let collapsedScale: CGFloat = (!isCard && vm.quickPulse) ? 0.92 : 1.0

        ZStack(alignment: .top) {
            if !isHidden {
                ZStack(alignment: .top) {
                    // Single continuous pure-OLED black morphing shell
                    if drawsNotchShape {
                        AppleNotchShape(topCornerRadius: notchTopRadius, bottomCornerRadius: notchBottomRadius)
                            .fill(Color.black)
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color.black)
                    }

                    // 1. Collapsed layer (Notch ears, center pill, right 33pt circle, or left compact pill)
                    Group {
                        if drawsNotchShape {
                            legacyNotchCollapsedLayer(palette: palette, fraction: fraction)
                        } else {
                            collapsedLayer(palette: palette, fraction: fraction)
                        }
                    }
                    .frame(width: drawn.width, height: drawn.height)
                    .opacity(isCard ? 0 : 1)
                    // Like the system Dynamic Island: content blurs as it morphs out and sharpens
                    // as it lands, instead of a plain cross-fade.
                    .blur(radius: isCard ? 6 : 0)
                    .scaleEffect(isCard ? 0.96 : 1.0, anchor: .top)
                    .allowsHitTesting(false)

                    // 2. Lazy-mounted expanded dashboard
                    if isExpanded || vm.mountExpandedCard {
                        MainDashboardView(
                            timerStore: timerStore,
                            themeManager: themeManager,
                            usageCoordinator: usageCoordinator,
                            style: .appleIsland,
                            includeShadowPadding: false,
                            isLegacyNotch: isNotch,
                            notchSafeTop: vm.safeAreaTop,
                            isPinned: false,
                            showPinButton: false,
                            onOpenSettings: onOpenSettings,
                            onConnectPlatform: onConnectPlatform,
                            onCollapse: onCollapse,
                            onOpenHistory: onOpenHistory,
                            keepAwake: keepAwake,
                            onOpenFullScreenFocus: onOpenFullScreenFocus
                        )
                        // This view re-renders on every timer tick; the dashboard only re-renders when
                        // its own inputs or observed objects change while open.
                        .equatable()
                        .padding(.horizontal, isNotch ? 12 : 0)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(key: DashboardHeightKey.self, value: proxy.size.height)
                            }
                        )
                        .onPreferenceChange(DashboardHeightKey.self) { measured in
                            guard measured > 0 else { return }
                            let height = DynamicIslandGeometry.clampedExpandedHeight(measured)
                            if abs(vm.expandedHeight - height) > 0.5 {
                                vm.expandedHeight = height
                            }
                        }
                        .opacity(isExpanded ? 1 : 0)
                        .blur(radius: isExpanded ? 0 : 8)
                        .scaleEffect(isExpanded ? 1.0 : 0.95, anchor: .top)
                        .allowsHitTesting(isExpanded)
                    }

                    // 2b. Small control card
                    if isCompact || vm.mountCompactCard {
                        compactCard(palette: palette)
                            .frame(width: vm.compactSize.width, height: vm.compactSize.height)
                            .padding(.horizontal, isNotch ? 12 : 0)
                            .opacity(isCompact ? 1 : 0)
                            .blur(radius: isCompact ? 0 : 8)
                            .scaleEffect(isCompact ? 1.0 : 0.95, anchor: .top)
                            .allowsHitTesting(isCompact)
                    }

                    // 3. Phase-completion card
                    if let info = timerStore.activeCompletionInfo {
                        completionCard(info: info, palette: palette)
                            .frame(
                                width: vm.completionSize.width,
                                height: vm.completionSize.height
                            )
                            .padding(.horizontal, isNotch ? 12 : 0)
                            .opacity(isAlert ? 1 : 0)
                            .blur(radius: isAlert ? 0 : 8)
                            .scaleEffect(isAlert ? 1.0 : 0.95, anchor: .top)
                            .allowsHitTesting(isAlert)
                    }
                }
                .frame(width: targetSize.width, height: targetSize.height, alignment: .top)
                .clipShape(
                    drawsNotchShape
                        ? AnyShape(AppleNotchShape(topCornerRadius: notchTopRadius, bottomCornerRadius: notchBottomRadius))
                        : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                )
                // Outside the clip, so it can run just beyond the pill's edge.
                .overlay {
                    if isMusicStylePill && !drawsNotchShape {
                        outerProgressRing(fraction: fraction)
                            .opacity(isCard ? 0 : 1)
                    }
                }
                .overlay(
                    Group {
                        if drawsNotchShape {
                            NotchPerimeterProgressShape(topCornerRadius: notchTopRadius, bottomCornerRadius: notchBottomRadius)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isCard ? 0.18 : 0.0),
                                            palette.accent.color.opacity(isCard ? 0.24 * palette.glowIntensity : 0.0),
                                            Color.white.opacity(isCard ? 0.07 : 0.0)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: isCard ? 1 : 0
                                )
                        } else {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isCard ? 0.18 : 0.0),
                                            palette.accent.color.opacity(isCard ? 0.24 * palette.glowIntensity : 0.0),
                                            Color.white.opacity(isCard ? 0.07 : 0.0)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: isCard ? 1 : 0
                                )
                        }
                    }
                )
                // Collapsed: no shadow at all, crisp like the system islands.
                .shadow(
                    color: Color.black.opacity(isCard ? 0.52 : 0.0),
                    radius: isCard ? 14 : 0,
                    y: isCard ? 6 : 0
                )
                // Keep-awake cup beside the collapsed shape: it moves with the island (also into the
                // yield bubble, where it sits on the right, away from the system activity).
                .overlay(alignment: indicatorOnTrailing ? .trailing : .leading) {
                    if keepAwake.isHolding {
                        let shift = KeepAwakeIndicator.diameter + KeepAwakeIndicator.gap
                        KeepAwakeIndicator(language: lang)
                            .offset(x: indicatorOnTrailing ? shift : -shift)
                            .opacity(isCard ? 0 : 1)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: keepAwake.isHolding)
                .scaleEffect(collapsedScale)
                .animation(.spring(duration: 0.22, bounce: 0.40), value: vm.quickPulse)
                // Inside the offset and padding, so the reported frame is where the shell lands.
                .background {
                    if vm.onIslandFrameChange != nil {
                        GeometryReader { proxy in
                            Color.clear.preference(key: IslandFrameKey.self, value: proxy.frame(in: .global))
                        }
                    }
                }
                .offset(x: offsetX)
                .padding(.top, topPad)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(IslandFrameKey.self) { frame in
            guard frame != .zero else { return }
            vm.onIslandFrameChange?(frame)
        }
    }

    /// The right-hand bubble has a system island on its left, so its cup goes on the right;
    /// every other shape (centre pill, classic notch, left pill, no-cutout pill) gets it on the left.
    private var indicatorOnTrailing: Bool {
        KeepAwakePolicy.indicatorOnTrailing(slotMode: vm.slotMode, presentationStyle: vm.presentationStyle, cutoutStyle: vm.cutoutStyle)
    }

    // MARK: - Collapsed (Legacy Notch)

    /// Progress strokes use the selected study tag's color, as one soft luminous gradient.
    private func tagProgressColors(_ tagColor: Color) -> [Color] {
        [tagColor, tagColor.opacity(0.75), tagColor]
    }

    /// Hairline rim of the collapsed OLED shapes (pill, side bubble, left compact pill): a
    /// vertical gradient that is virtually invisible on a pure black full-screen bar and still
    /// reads as a delicate dark-glass edge on a light or gray menu bar. Hovering brightens it.
    private static let collapsedRimWidth: CGFloat = 0.75

    private func collapsedRim(hovering: Bool) -> LinearGradient {
        LinearGradient(
            colors: hovering
                ? [Color.white.opacity(0.24), Color.white.opacity(0.14), Color.white.opacity(0.10)]
                : [Color.white.opacity(0.10), Color.white.opacity(0.05), Color.white.opacity(0.03)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    @ViewBuilder
    private func legacyNotchCollapsedLayer(palette: PaletteConfig, fraction: Double) -> some View {
        // Same numbers `legacyNotchCollapsedSize` is built from, so the gap left for the hardware
        // notch is exactly centered: | fillet | ear | notch | ear | fillet |.
        let notchW = max(vm.cutoutWidth, DynamicIslandGeometry.legacyNotchMinCutoutWidth)
        let earW = DynamicIslandGeometry.legacyNotchEarWidth(usageOnly: vm.usageOnly)
        let fillet = DynamicIslandGeometry.legacyNotchCollapsedTopFillet
        let bottomR = DynamicIslandGeometry.legacyNotchCollapsedBottomRadius
        // The layer is clipped to `AppleNotchShape`; strokes are inset so the clip does not cut
        // them (or their glow) in half along the sides and the bottom.
        let strokeInset: CGFloat = 1.5
        // Below the concave top corner the side edge is straight at `fillet`, so at the height of
        // the time the visible black ear runs from the notch edge to the outline: the ear width
        // minus the outline (inset 1.5 + half of the 2.4 progress stroke ≈ 3).
        let timerEarOutlineInset: CGFloat = 3
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
        let headline = usageHeadline
        let alerting = (headline?.alertLevel ?? .normal) != .normal
        let activeColor: Color = vm.usageOnly
            ? alertColor(headline?.alertLevel ?? .normal, palette: palette)
            : tagColor

        ZStack {
            NotchPerimeterProgressShape(topCornerRadius: fillet, bottomCornerRadius: bottomR)
                .inset(by: strokeInset)
                .stroke(Color.white.opacity(vm.isHovering ? 0.28 : 0.14), lineWidth: 1.5)

            if vm.usageOnly {
                if let headline, headline.displayedFraction(mode: usageMode) > 0.002 {
                    NotchPerimeterProgressShape(topCornerRadius: fillet, bottomCornerRadius: bottomR)
                        .inset(by: strokeInset)
                        .trim(from: 0, to: headline.displayedFraction(mode: usageMode))
                        .stroke(activeColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .shadow(color: activeColor.opacity(0.8), radius: 2.5)
                        .animation(.easeOut(duration: 0.3), value: headline.displayedFraction(mode: usageMode))
                }
            } else if timerStore.hasActiveSession && fraction > 0.002 {
                NotchPerimeterProgressShape(topCornerRadius: fillet, bottomCornerRadius: bottomR)
                    .inset(by: strokeInset)
                    .trim(from: 0, to: fraction)
                    .stroke(
                        LinearGradient(
                            colors: tagProgressColors(tagColor),
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                    )
                    .shadow(color: tagColor.opacity(0.85), radius: 2.5)
                    .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
            }

            HStack(spacing: 0) {
                // Left ear: clean glowing tag dot + tag name, like the OLED primary pill (the
                // notch outline already shows the progress).
                HStack(spacing: 4) {
                    if vm.usageOnly {
                        usageRing(headline, color: activeColor, lineWidth: 2.0)
                            .frame(width: 13, height: 13)
                        if let headline {
                            PlatformIconView(platform: headline.platform, size: 13, fallbackTint: activeColor)
                                .clipShape(RoundedRectangle(cornerRadius: 3.2, style: .continuous))
                        }
                    } else {
                        // Just the tag color: a small ring that fills with the session (the
                        // tag name shows when the island opens).
                        ZStack {
                            Circle()
                                .stroke(tagColor.opacity(0.35), lineWidth: 2)
                            Circle()
                                .trim(from: 0, to: timerStore.hasActiveSession ? max(fraction, 0.02) : 1)
                                .stroke(tagColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                        }
                        .frame(width: 11, height: 11)
                        .shadow(color: tagColor.opacity(timerStore.isRunning ? 0.8 : 0.3), radius: 2.5)
                        .accessibilityLabel(timerStore.currentTag?.name ?? t("学习", "Study"))
                    }
                }
                .accessibilityLabel(
                    vm.usageOnly
                        ? (headline?.platform.displayName ?? t("未连接", "Not linked"))
                        : (timerStore.currentTag?.name ?? t("学习", "Study"))
                )
                // Centered in the black ear (mirror of the right ear).
                .padding(.leading, timerEarOutlineInset)
                .frame(width: earW, alignment: .center)

                // Hardware notch: nothing is drawn behind it.
                Color.clear
                    .frame(width: notchW)

                // Right ear
                Group {
                    if vm.usageOnly {
                        Text(headline?.formattedPercent(mode: usageMode, language: lang) ?? "–")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(
                                headline == nil
                                    ? .white.opacity(0.55)
                                    : (alerting ? activeColor : .white.opacity(0.92))
                            )
                    } else {
                        Text(timerStore.collapsedIslandTimeText)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(timerStore.isRunning ? .white : .white.opacity(0.88))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                // Centered between the notch edge and the outline, mirroring the left ear.
                .padding(.trailing, timerEarOutlineInset)
                .frame(width: earW, alignment: .center)
            }
            // The concave top corners take `fillet` on each side; content starts past them.
            .padding(.horizontal, fillet)
            .padding(.bottom, 1)
        }
    }

    // MARK: - Collapsed

    @ViewBuilder
    private func collapsedLayer(palette: PaletteConfig, fraction: Double) -> some View {
        if vm.usageOnly {
            usageCollapsedLayer(palette: palette)
        } else {
            timerCollapsedLayer(palette: palette, fraction: fraction)
        }
    }

    // MARK: - Collapsed (AI usage only)

    /// Used % or remaining %: what the numbers, rings and bars show. Colors still follow the
    /// alert level, which is always worked out from the used percentage.
    private var usageMode: UsageDisplayMode { themeManager.surfaces.usageDisplayMode }

    private var usageHeadline: UsageHeadline? {
        let enabled = themeManager.surfaces.enabledOrderedPlatforms
        return UsageHeadline.top(
            from: enabled.map { usageCoordinator.snapshot(for: $0) },
            order: enabled
        )
    }

    private func alertColor(_ level: AlertLevel, palette: PaletteConfig) -> Color {
        switch level {
        case .normal: return palette.glow.color
        case .warning: return Color(hex: "#FBBF24")
        case .critical: return Color(hex: "#F87171")
        }
    }

    @ViewBuilder
    private func usageRing(_ headline: UsageHeadline?, color: Color, lineWidth: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.20), lineWidth: lineWidth)
            if let headline, headline.displayedFraction(mode: usageMode) > 0.002 {
                Circle()
                    .trim(from: 0, to: headline.displayedFraction(mode: usageMode))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.7), radius: 2)
                    .animation(.easeOut(duration: 0.3), value: headline.displayedFraction(mode: usageMode))
            }
        }
    }

    @ViewBuilder
    private func usageCollapsedLayer(palette: PaletteConfig) -> some View {
        let headline = usageHeadline
        let color = alertColor(headline?.alertLevel ?? .normal, palette: palette)
        let alerting = (headline?.alertLevel ?? .normal) != .normal
        // Same faint edge as the system islands; it takes the alert color once a quota runs low.
        let edge: AnyShapeStyle = alerting
            ? AnyShapeStyle(color.opacity(vm.isHovering ? 0.85 : 0.60))
            : AnyShapeStyle(collapsedRim(hovering: vm.isHovering))
        let edgeWidth: CGFloat = alerting ? 1 : Self.collapsedRimWidth

        ZStack {
            if vm.slotMode.isRightBubble {
                Circle().strokeBorder(edge, lineWidth: edgeWidth)
                usageRing(headline, color: color, lineWidth: 2.2)
                    .padding(3.2)
                Text(headline.map { "\($0.displayedWholePercent(mode: usageMode))" } ?? "–")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 20)
            } else if vm.slotMode == .leftCompactPill {
                Capsule().strokeBorder(edge, lineWidth: edgeWidth)
                HStack(spacing: 4) {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                        .shadow(color: color.opacity(0.8), radius: 2)
                    Text(headline?.formattedPercent(mode: usageMode, language: lang) ?? "–")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.horizontal, 8)
            } else if vm.usesCompactNoCutoutPill {
                Capsule().strokeBorder(edge, lineWidth: edgeWidth)
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        usageRing(headline, color: color, lineWidth: 2.0)
                            .frame(width: 12, height: 12)
                        if let headline {
                            PlatformIconView(platform: headline.platform, size: 13, fallbackTint: color)
                                .clipShape(RoundedRectangle(cornerRadius: 3.2, style: .continuous))
                        }
                    }

                    Spacer(minLength: 6)

                    Text(headline?.formattedPercent(mode: usageMode, language: lang) ?? "–")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)
                        .foregroundStyle(
                            headline == nil
                                ? .white.opacity(0.55)
                                : (alerting ? color : .white.opacity(0.92))
                        )
                }
                .padding(.horizontal, 9)
                .accessibilityLabel(
                    headline.map { "\($0.platform.displayName) \($0.formattedPercent(mode: usageMode, language: lang))" }
                        ?? t("未连接", "Not linked")
                )
            } else {
                Capsule().strokeBorder(edge, lineWidth: edgeWidth)
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Spacer().frame(width: 10)
                        HStack(spacing: 4) {
                            usageRing(headline, color: color, lineWidth: 2.2)
                                .frame(width: 15, height: 15)
                            if let headline {
                                PlatformIconView(platform: headline.platform, size: 15, fallbackTint: color)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: vm.primaryLeftWing)
                    .accessibilityLabel(headline?.platform.displayName ?? t("未连接", "Not linked"))

                    Spacer()
                        .frame(width: vm.cutoutWidth)

                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Text(headline?.formattedPercent(mode: usageMode, language: lang) ?? "–")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                            .foregroundStyle(
                                headline == nil
                                    ? .white.opacity(0.55)
                                    : (alerting ? color : .white.opacity(0.94))
                            )
                        Spacer().frame(width: 11)
                    }
                    .frame(width: vm.primaryRightWing)
                }
            }
        }
    }

    // MARK: - Collapsed (timer)

    /// The timer pill that wraps the camera cutout is drawn like the system Music island: plain
    /// black, no rim, with the progress as a thin line just outside it (`outerProgressRing`), so
    /// the system's cutout mask, which sits inside the pill, never cuts a line.
    private var isMusicStylePill: Bool {
        !vm.usageOnly && vm.slotMode == .centerPrimary && !vm.usesCompactNoCutoutPill
            && vm.presentationStyle != .legacyNotch
    }

    /// How far outside the pill the progress line runs, and how thick it is.
    static let outerRingGap: CGFloat = 1.25
    static let outerRingWidth: CGFloat = 1.4

    @ViewBuilder
    private func outerProgressRing(fraction: Double) -> some View {
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
        let outset = -(Self.outerRingGap + Self.outerRingWidth * 0.5)
        ZStack {
            if timerStore.hasActiveSession {
                CapsulePerimeterShape()
                    .inset(by: outset)
                    .stroke(Color.white.opacity(vm.isHovering ? 0.22 : 0.12), lineWidth: Self.outerRingWidth)
            } else if vm.isHovering {
                CapsulePerimeterShape()
                    .inset(by: outset)
                    .stroke(tagColor.opacity(0.4), lineWidth: Self.outerRingWidth)
            }
            if timerStore.hasActiveSession && fraction > 0.002 {
                CapsulePerimeterShape()
                    .inset(by: outset)
                    .trim(from: 0, to: fraction)
                    .stroke(tagColor, style: StrokeStyle(lineWidth: Self.outerRingWidth, lineCap: .round))
                    .shadow(color: tagColor.opacity(0.6), radius: 1.5)
                    .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
            }
        }
        .animation(.easeOut(duration: 0.2), value: vm.isHovering)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func timerCollapsedLayer(palette: PaletteConfig, fraction: Double) -> some View {
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
        ZStack {
            if vm.slotMode.isRightBubble {
                // Idle: the same faint hairline edge the system islands have. The brighter track
                // only appears once there is progress to show.
                Circle()
                    .strokeBorder(collapsedRim(hovering: vm.isHovering), lineWidth: Self.collapsedRimWidth)
                if timerStore.hasActiveSession {
                    Circle()
                        .inset(by: 1.2)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1.8)
                }

                if timerStore.hasActiveSession && fraction > 0.002 {
                    Circle()
                        .inset(by: 1.2)
                        .trim(from: 0, to: fraction)
                        .stroke(
                            LinearGradient(
                                colors: tagProgressColors(tagColor),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .shadow(color: tagColor.opacity(0.85), radius: 2.5)
                        .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                } else if vm.isHovering {
                    Circle()
                        .strokeBorder(tagColor.opacity(0.40), lineWidth: 1.0)
                }

                if timerStore.hasActiveSession {
                    if timerStore.isRunning {
                        // Time with unit (`45m`, or `36s` in the final minute): readable at 33pt.
                        Text(timerStore.compactSideBubbleText)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.65)
                            .lineLimit(1)
                            .foregroundStyle(.white.opacity(0.94))
                            .frame(width: 24)
                    } else {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                } else {
                    Circle()
                        .fill(tagColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: tagColor.opacity(0.4), radius: 3)
                }
            } else {
                if !isMusicStylePill {
                Capsule()
                    .strokeBorder(collapsedRim(hovering: vm.isHovering), lineWidth: Self.collapsedRimWidth)
                if timerStore.hasActiveSession {
                    CapsulePerimeterShape()
                        .inset(by: 1.1)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1.8)
                }

                if timerStore.hasActiveSession && fraction > 0.002 {
                    CapsulePerimeterShape()
                        .inset(by: 1.1)
                        .trim(from: 0, to: fraction)
                        .stroke(
                            LinearGradient(
                                colors: tagProgressColors(tagColor),
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                        )
                        .shadow(color: tagColor.opacity(0.85), radius: 2.5)
                        .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                } else if vm.isHovering {
                    Capsule()
                        .strokeBorder(tagColor.opacity(0.40), lineWidth: 1.0)
                }
                }

                if vm.slotMode == .leftCompactPill {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(tagColor)
                            .frame(width: 6, height: 6)
                            .shadow(color: tagColor.opacity(timerStore.isRunning ? 0.9 : 0.3), radius: 2)
                        Text(timerStore.collapsedIslandTimeText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(timerStore.isRunning ? .white : .white.opacity(0.88))
                    }
                    .padding(.horizontal, 8)
                } else if vm.usesCompactNoCutoutPill {
                    // No-cutout mini pill (external / non-notched displays): dot and time side by side.
                    HStack(spacing: 0) {
                        Circle()
                            .fill(tagColor)
                            .frame(width: 7, height: 7)
                            .shadow(color: tagColor.opacity(timerStore.isRunning ? 0.85 : 0.3), radius: 2.5)

                        Spacer(minLength: 6)

                        Text(timerStore.collapsedIslandTimeText)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(timerStore.isRunning ? .white : .white.opacity(0.88))
                    }
                    .padding(.horizontal, 10)
                } else {
                    // Centered pill wrapping the camera cutout: clean tag ring on the short left wing,
                    // time on the longer right wing (outer capsule already shows the progress ring).
                    HStack(spacing: 0) {
                        // 32pt left wing: 16pt ring concentric with the r = 19pt left cap.
                        HStack(spacing: 0) {
                            Spacer()
                                .frame(width: 10)
                            ZStack {
                                Circle()
                                    .stroke(tagColor.opacity(0.3), lineWidth: 2.3)
                                Circle()
                                    .trim(from: 0, to: timerStore.hasActiveSession ? max(fraction, 0.02) : 1)
                                    .stroke(tagColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                            }
                            .frame(width: 16, height: 16)
                            .accessibilityLabel(timerStore.currentTag?.name ?? t("学习", "Study"))
                            Spacer(minLength: 0)
                        }
                        .frame(width: DynamicIslandGeometry.primaryLeftWing)

                        Spacer()
                            .frame(width: vm.cutoutWidth)

                        // 50pt right wing: time ends 12pt from the right cap.
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Text(timerStore.collapsedIslandTimeText)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.80)
                                .foregroundStyle(timerStore.isRunning ? .white : .white.opacity(0.88))
                            Spacer()
                                .frame(width: 12)
                        }
                        .frame(width: DynamicIslandGeometry.primaryRightWing)
                    }
                }
            }
        }
    }

    // MARK: - Compact Card

    private func roundButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private func compactCard(palette: PaletteConfig) -> some View {
        let surfaces = themeManager.surfaces
        let isNotch = (vm.presentationStyle == .legacyNotch)
        let wrapsCutout = DynamicIslandGeometry.cardHeaderWrapsCutout(slotMode: vm.slotMode, presentationStyle: vm.presentationStyle)
        let headline = usageHeadline
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)

        VStack(spacing: 0) {
            if isNotch {
                Color.clear
                    .frame(height: DynamicIslandGeometry.legacyNotchTopClearance(safeAreaTop: vm.safeAreaTop))
            }

            // Header sits on the pill's own row (or below the hardware notch on classic notch screens) and opens the full dashboard.
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    if surfaces.showTimerModule {
                        Circle()
                            .fill(timerStore.isRunning ? tagColor : Color.white.opacity(0.45))
                            .frame(width: 6, height: 6)
                        Text(phaseTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(timerStore.currentTag?.name ?? "")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .truncationMode(.tail)
                    } else {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.glow.color)
                        Text(t("AI 用量", "AI Usage"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                if wrapsCutout {
                    Spacer().frame(width: vm.cutoutWidth + 10)
                }

                Group {
                    if surfaces.showTimerModule {
                        Text(timerStore.formattedTime)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                    } else if let headline {
                        Text("\(headline.platform.displayName) \(headline.formattedPercent(mode: usageMode, language: lang))")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(alertColor(headline.alertLevel, palette: palette))
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: isNotch ? 32 : DynamicIslandGeometry.primaryPillHeight)
            .contentShape(Rectangle())
            .onTapGesture { onTapCollapsed() }

            if surfaces.showTimerModule {
                HStack(spacing: 8) {
                    roundButton("arrow.counterclockwise", help: t("重置", "Reset")) { timerStore.reset() }

                    Button {
                        timerStore.togglePlayPause()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: timerStore.primaryAction.systemImage)
                                .font(.system(size: 11.5, weight: .bold))
                            Text(timerStore.primaryAction.title(language: lang))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            Capsule().fill(
                                LinearGradient(
                                    colors: [palette.accent.color, palette.glow.color],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if timerStore.mode == .stopwatch {
                        // Stopwatch: Done logs what was timed and returns to zero.
                        let canFinish = timerStore.hasActiveSession
                        let doneHelp = t("完成并记录本段", "Finish and log session")
                        Button {
                            timerStore.finishStopwatchSession()
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(hex: "#34D399"))
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(Color(hex: "#34D399").opacity(0.22)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canFinish)
                        .opacity(canFinish ? 1 : 0.4)
                        .help(doneHelp)
                        .accessibilityLabel(doneHelp)
                    } else {
                        roundButton("forward.end.fill", help: t("跳到下一阶段", "Skip to next phase")) {
                            timerStore.skipPhase()
                        }
                    }
                    KeepAwakeCupButton(controller: keepAwake, look: .cardRound, accent: palette.accent.color, language: lang)
                    roundButton("chevron.down", help: t("打开完整面板", "Open full dashboard")) { onTapCollapsed() }
                }
                .padding(.top, 6)

                // Length presets while a focus block has not started; today's total otherwise.
                Group {
                    if timerStore.mode == .pomodoro && timerStore.phase == .focus && !timerStore.hasActiveSession {
                        FocusPresetRow(
                            timerStore: timerStore,
                            style: .island,
                            accent: palette.accent.color,
                            isDark: true,
                            language: lang
                        )
                    } else {
                        Text(timerStore.todayFormatted(language: lang))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 22)
                .padding(.top, 8)
            }

            if surfaces.showUsageModule {
                if surfaces.showTimerModule {
                    // One line: every platform's headline number. Up to three platforms have room
                    // for icon + name; from four on only the icon is shown (the full name is on
                    // hover) so no name is ever cut to "Cla…" / "ChatG…".
                    let platforms = themeManager.surfaces.enabledOrderedPlatforms
                    let iconOnly = platforms.count >= 4
                    HStack(spacing: 10) {
                        ForEach(platforms) { platform in
                            let snap = usageCoordinator.snapshot(for: platform)
                            let connected = snap.state.isConnected
                            let percentText = connected ? snap.formattedPercent(mode: usageMode, language: lang) : "–"
                            HStack(spacing: iconOnly ? 4 : 3) {
                                PlatformIconView(platform: platform, size: iconOnly ? 13 : 11)
                                if !iconOnly {
                                    Text(platform.displayName)
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                Text(percentText)
                                    .foregroundStyle(connected ? alertColor(snap.alertLevel, palette: palette) : .white.opacity(0.4))
                                    .monospacedDigit()
                                    .fixedSize()
                            }
                            .help("\(platform.fullName): \(percentText)")
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 16)
                    .padding(.top, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { onTapCollapsed() }
                } else {
                    // Five or six columns are too narrow for a name: show the platform icon instead
                    // (full name on hover).
                    let platforms = themeManager.surfaces.enabledOrderedPlatforms
                    let iconOnly = platforms.count >= 5
                    HStack(spacing: 8) {
                        ForEach(platforms) { platform in
                            let snap = usageCoordinator.snapshot(for: platform)
                            let connected = snap.state.isConnected
                            let color = alertColor(snap.alertLevel, palette: palette)
                            VStack(alignment: .leading, spacing: 4) {
                                if iconOnly {
                                    PlatformIconView(platform: platform, size: 13)
                                        .help(platform.fullName)
                                } else {
                                    Text(platform.displayName)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                                Text(connected ? snap.formattedPercent(mode: usageMode, language: lang) : "–")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(connected ? color : .white.opacity(0.4))
                                GeometryReader { proxy in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.14))
                                        Capsule().fill(color)
                                            .frame(width: connected ? max(3, proxy.size.width * snap.displayedFraction(mode: usageMode)) : 0)
                                    }
                                }
                                .frame(height: 3)
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, 6)
                    .contentShape(Rectangle())
                    .onTapGesture { onTapCollapsed() }

                    HStack(spacing: 7) {
                        Button {
                            Task { await usageCoordinator.refreshAll() }
                        } label: {
                            Label(t("刷新", "Refresh"), systemImage: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Button {
                            onTapCollapsed()
                        } label: {
                            Label(t("详情", "Details"), systemImage: "chevron.down")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        if let onOpenFullScreenFocus {
                            Button(action: onOpenFullScreenFocus) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(Color.white.opacity(0.14)))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                            .accessibilityLabel(t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                        }
                        KeepAwakeCupButton(controller: keepAwake, look: .cardRound, accent: palette.accent.color, language: lang)
                            .scaleEffect(30.0 / 32.0)
                            .frame(width: 30, height: 30)
                        Button(action: onCollapse) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.94))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Color.white.opacity(0.22)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(t("收起", "Collapse"))
                        .accessibilityLabel(t("收起卡片", "Collapse card"))
                    }
                    .padding(.top, 10)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onEnded { value in
                    if value.translation.height < -24,
                       abs(value.translation.height) > abs(value.translation.width) * 1.3 {
                        onCollapse()
                    }
                }
        )
    }

    // MARK: - Completion Card

    @ViewBuilder
    private func completionCard(info: PhaseCompletionInfo, palette: PaletteConfig) -> some View {
        let finishedFocus = (info.completedPhase == .focus)
        let isNotch = (vm.presentationStyle == .legacyNotch)
        let wrapsCutout = DynamicIslandGeometry.cardHeaderWrapsCutout(slotMode: vm.slotMode, presentationStyle: vm.presentationStyle)

        VStack(spacing: 0) {
            if isNotch {
                Color.clear
                    .frame(height: DynamicIslandGeometry.legacyNotchTopClearance(safeAreaTop: vm.safeAreaTop))
            }

            // Header sits on the pill's own row (or below the hardware notch on classic notch screens).
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: "#34D399"))
                        .shadow(color: Color(hex: "#34D399").opacity(0.7), radius: 3)
                    Text(finishedFocus ? t("专注完成", "Focus Complete") : t("休息结束", "Break Over"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if wrapsCutout {
                    Spacer().frame(width: vm.cutoutWidth + 10)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(hex: info.tagColorHex))
                        .frame(width: 6, height: 6)
                    Text("\(info.tagName) · \(info.completedMinutes)m")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: isNotch ? 32 : DynamicIslandGeometry.primaryPillHeight)

            // The card's own summary string was baked in one language; read today's total live.
            Text("\(timerStore.todayFormatted(language: lang)) · " + t("接下来：", "Next: ") + "\(info.nextPhase.displayName(language: lang)) \(info.nextPhaseMinutes)m")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    timerStore.startNextPhaseFromCompletion()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(t("开始", "Start ") + info.nextPhase.displayName(language: lang))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [palette.accent.color, palette.glow.color],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onDismissCompletion()
                } label: {
                    Text(t("稍后", "Later"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 64, height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onTapCollapsed()
                } label: {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(t("展开完整面板", "Open full dashboard"))
                .accessibilityLabel(t("展开完整面板", "Open full dashboard"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }
}
