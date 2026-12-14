import SwiftUI
import AppKit
import TokenisleCore

// MARK: - Shapes

/// A vertical tab attached to a screen edge: square against the edge, rounded on the inner side,
/// with a concave fillet above and below that melts it into the edge. `detachProgress` (0...1)
/// smoothly morphs those edge fillets into convex pill corners when peeled off the edge; `.right`
/// is the exact mirror of `.left`.
struct SideDockTabShape: Shape {
    var side: EdgeDockSide = .left
    var cornerRadius: CGFloat = 18
    var filletRadius: CGFloat = EdgeSnapGeometry.sideDockFilletRadius
    var detachProgress: CGFloat = 0

    var animatableData: CGFloat {
        get { detachProgress }
        set { detachProgress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let t = min(max(detachProgress, 0), 1)
        let f = max(0, min(filletRadius, h / 4, w / 2))
        let r = max(0, min(cornerRadius, (h - 2 * f) / 2, w / 2))
        // Cubic approximation of a quarter circle.
        let k: CGFloat = 0.5523
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }

        // Drawn for the left edge (edge at x = 0), then mirrored for the right one.
        var p = Path()
        p.move(to: CGPoint(x: 0, y: lerp(0, f + r)))
        // Top-left: concave edge fillet (t = 0) -> convex pill corner (t = 1).
        p.addCurve(
            to: CGPoint(x: lerp(f, r), y: f),
            control1: CGPoint(x: 0, y: lerp(k * f, f + r - k * r)),
            control2: CGPoint(x: lerp(f - k * f, r - k * r), y: f)
        )
        p.addLine(to: CGPoint(x: w - r, y: f))
        p.addCurve(
            to: CGPoint(x: w, y: f + r),
            control1: CGPoint(x: w - r + k * r, y: f),
            control2: CGPoint(x: w, y: f + r - k * r)
        )
        p.addLine(to: CGPoint(x: w, y: h - f - r))
        p.addCurve(
            to: CGPoint(x: w - r, y: h - f),
            control1: CGPoint(x: w, y: h - f - r + k * r),
            control2: CGPoint(x: w - r + k * r, y: h - f)
        )
        p.addLine(to: CGPoint(x: lerp(f, r), y: h - f))
        // Bottom-left: concave edge fillet (t = 0) -> convex pill corner (t = 1).
        p.addCurve(
            to: CGPoint(x: 0, y: lerp(h, h - f - r)),
            control1: CGPoint(x: lerp(f - k * f, r - k * r), y: h - f),
            control2: CGPoint(x: 0, y: lerp(h - k * f, h - f - r + k * r))
        )
        p.closeSubpath()

        let transform: CGAffineTransform = side == .left
            ? CGAffineTransform(translationX: rect.minX, y: rect.minY)
            : CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + w, ty: rect.minY)
        return p.applying(transform)
    }
}

/// The detail card's outline: a rounded rectangle with a small pointer on the side facing the
/// dock (`side == .left`: the dock is on the left screen edge, so the pointer is on the left).
/// `pointerY` is measured from the rect's top.
struct SideDetailCardShape: Shape {
    var side: EdgeDockSide = .left
    var pointerY: CGFloat
    var pointerLength: CGFloat = 7
    var pointerHalfHeight: CGFloat = 7
    var cornerRadius: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let a = max(0, min(pointerLength, w / 2))
        let r = max(0, min(cornerRadius, h / 2, (w - a) / 2))
        let half = max(0, min(pointerHalfHeight, (h - 2 * r) / 2))
        let py = min(max(pointerY, r + half), max(r + half, h - r - half))

        var p = Path()
        p.move(to: CGPoint(x: a + r, y: 0))
        p.addLine(to: CGPoint(x: w - r, y: 0))
        p.addArc(tangent1End: CGPoint(x: w, y: 0), tangent2End: CGPoint(x: w, y: r), radius: r)
        p.addLine(to: CGPoint(x: w, y: h - r))
        p.addArc(tangent1End: CGPoint(x: w, y: h), tangent2End: CGPoint(x: w - r, y: h), radius: r)
        p.addLine(to: CGPoint(x: a + r, y: h))
        p.addArc(tangent1End: CGPoint(x: a, y: h), tangent2End: CGPoint(x: a, y: h - r), radius: r)
        p.addLine(to: CGPoint(x: a, y: py + half))
        p.addLine(to: CGPoint(x: 0, y: py))
        p.addLine(to: CGPoint(x: a, y: py - half))
        p.addLine(to: CGPoint(x: a, y: r))
        p.addArc(tangent1End: CGPoint(x: a, y: 0), tangent2End: CGPoint(x: a + r, y: 0), radius: r)
        p.closeSubpath()

        let transform: CGAffineTransform = side == .left
            ? CGAffineTransform(translationX: rect.minX, y: rect.minY)
            : CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + w, ty: rect.minY)
        return p.applying(transform)
    }
}

/// Frosted glass in any shape, matching `LiquidGlassBackground`: behind-window blur, a clean
/// surface tint, a subtle specular sheen and a whisper-thin white hairline rim.
private struct SideGlassSurface<S: Shape>: View {
    let shape: S
    let palette: PaletteConfig
    let isDark: Bool

    var body: some View {
        ZStack {
            VisualEffectBlurView(
                material: isDark ? .hudWindow : .underWindowBackground,
                blendingMode: .behindWindow
            )
            .clipShape(shape)

            shape.fill(palette.surfaceTint.color.opacity(palette.glassOpacity * 0.68))

            shape.fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.10 : 0.38),
                        Color.white.opacity(isDark ? 0.03 : 0.10),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            shape.stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.28 : 0.88),
                        Color.white.opacity(isDark ? 0.12 : 0.50),
                        Color.white.opacity(isDark ? 0.06 : 0.30)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        }
    }
}

/// Pure OLED-black dark glass surface matching the top Tokenisle Dynamic Island.
private struct ObsidianMinimalSurface<S: Shape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(Color.black.opacity(0.94))

            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.08), Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            )

            shape.stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.24),
                        Color.white.opacity(0.10),
                        Color.white.opacity(0.05)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        }
    }
}

private func sideDockAlertColor(_ level: AlertLevel, palette: PaletteConfig) -> Color {
    switch level {
    case .critical: return .red
    case .warning: return .orange
    case .normal: return palette.accent.color
    }
}

// MARK: - Dock

/// The docked edge HUD in the "side glass dock" style: a frosted tab on the screen edge with a
/// timer / summary badge on top and one usage ring per enabled AI platform below it.
///
/// Its layout is fixed (`EdgeSnapGeometry.sideDock…`), so `FloatingHUDController` can size the
/// window and work out which ring the pointer is over without measuring the view.
struct SideGlassDockView: View {
    /// Not observed here: only the badge follows the timer's four ticks a second.
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    let edge: DockEdge
    /// The ring whose detail card is showing (decided by the controller).
    var hoveredPlatform: AIPlatform? = nil
    var isDragging: Bool = false
    var isDetached: Bool = false
    var dockStyle: EdgeHUDStyle = .sideGlassDock
    var onOpenDashboard: () -> Void
    /// A ring was hovered or clicked: the platform and its centre, measured from the dock's top.
    var onHoverPlatform: (AIPlatform, CGFloat) -> Void

    var body: some View {
        let side: EdgeDockSide = edge.isLeftSide ? .left : .right
        let surfaces = themeManager.surfaces
        let palette = themeManager.activePalette
        let isDark = themeManager.effectiveIsDark
        let effectiveDark = (dockStyle == .obsidianMinimalDock) ? true : isDark
        let lang = themeManager.resolvedLanguage
        let platforms = surfaces.sideDockPlatforms

        let shapeW = EdgeSnapGeometry.sideDockShapeWidth(for: dockStyle)
        let panelW = EdgeSnapGeometry.sideDockPanelWidth(for: dockStyle)
        let dockH = EdgeSnapGeometry.sideDockHeight(platformCount: platforms.count, style: dockStyle)
        let vPad = EdgeSnapGeometry.sideDockVerticalInset(for: dockStyle)
        let spacing = EdgeSnapGeometry.sideDockItemSpacing(for: dockStyle)
        let edgeInset = EdgeSnapGeometry.sideDockEdgeInset(for: dockStyle)
        let dividerBlock = EdgeSnapGeometry.sideDockDividerBlockHeight(for: dockStyle)
        let isCompactRail = (dockStyle == .compactRailDock)

        let tabOffsetX: CGFloat = isDetached
            ? (panelW - shapeW) * 0.5
            : (side == .left ? edgeInset : panelW - shapeW - edgeInset)

        VStack(spacing: 0) {
            SideDockBadge(
                timerStore: timerStore,
                showTimer: surfaces.showTimerModule,
                showUsage: surfaces.showUsageModule,
                isDark: effectiveDark,
                language: lang,
                alert: AlertLevel.effectiveMenuBarAlert(
                    showUsageModule: surfaces.showUsageModule,
                    platformAlerts: platforms.map { usageCoordinator.snapshot(for: $0).alertLevel(using: surfaces.thresholds(for: $0)) }
                ),
                palette: palette,
                diameter: EdgeSnapGeometry.sideDockBadgeDiameter(for: dockStyle),
                action: onOpenDashboard
            )

            if !platforms.isEmpty {
                if dividerBlock > 0 {
                    Capsule()
                        .fill((effectiveDark ? Color.white : Color.black).opacity(effectiveDark ? 0.16 : 0.10))
                        .frame(width: isCompactRail ? 16 : 22, height: 1)
                        .frame(height: dividerBlock)
                }

                VStack(spacing: spacing) {
                    ForEach(Array(platforms.enumerated()), id: \.element) { index, platform in
                        SideDockPlatformRing(
                            snapshot: usageCoordinator.snapshot(for: platform),
                            thresholds: surfaces.thresholds(for: platform),
                            mode: surfaces.usageDisplayMode,
                            palette: palette,
                            isDark: effectiveDark,
                            language: lang,
                            isHovered: hoveredPlatform == platform,
                            isCompactRail: isCompactRail,
                            action: { onHoverPlatform(platform, EdgeSnapGeometry.sideDockItemMidY(index: index, style: dockStyle)) }
                        )
                    }
                }
                .padding(.top, spacing)
                .overlay(alignment: .top) {
                    if dividerBlock == 0 {
                        Capsule()
                            .fill((effectiveDark ? Color.white : Color.black).opacity(effectiveDark ? 0.16 : 0.10))
                            .frame(width: 20, height: 1)
                            .offset(y: spacing * 0.5 - 0.5)
                    }
                }
            }
        }
        .padding(.vertical, vPad)
        .frame(width: shapeW, height: dockH)
        .background(dockBackground(side: side, palette: palette, isDark: isDark))
        .scaleEffect(isDetached ? 1.04 : (isDragging ? 1.02 : 1.0))
        .offset(x: tabOffsetX)
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isDragging)
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isDetached)
        .frame(width: panelW, alignment: .leading)
        .preferredColorScheme(dockStyle == .obsidianMinimalDock ? .dark : themeManager.preferredColorScheme)
    }

    @ViewBuilder
    private func dockBackground(side: EdgeDockSide, palette: PaletteConfig, isDark: Bool) -> some View {
        switch dockStyle {
        case .sideGlassDock, .minimalStrip:
            SideGlassSurface(
                shape: SideDockTabShape(side: side, detachProgress: isDetached ? 1 : 0),
                palette: palette,
                isDark: isDark
            )
            .shadow(
                color: Color.black.opacity(isDark ? (isDetached ? 0.48 : 0.36) : (isDetached ? 0.22 : 0.14)),
                radius: isDetached ? 10 : 6,
                x: isDetached ? 0 : (side == .left ? 1.5 : -1.5),
                y: isDetached ? 4 : 1
            )
        case .floatingPillDock:
            SideGlassSurface(
                shape: RoundedRectangle(cornerRadius: 22, style: .continuous),
                palette: palette,
                isDark: isDark
            )
            .shadow(
                color: Color.black.opacity(isDark ? 0.44 : 0.18),
                radius: isDragging ? 14 : 10,
                x: 0,
                y: isDragging ? 6 : 4
            )
        case .obsidianMinimalDock:
            ObsidianMinimalSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(
                    color: Color.black.opacity(0.42),
                    radius: isDragging ? 14 : 10,
                    x: 0,
                    y: isDragging ? 6 : 4
                )
        case .compactRailDock:
            SideGlassSurface(
                shape: Capsule(style: .continuous),
                palette: palette,
                isDark: isDark
            )
            .shadow(
                color: Color.black.opacity(isDark ? 0.42 : 0.16),
                radius: isDragging ? 12 : 8,
                x: 0,
                y: isDragging ? 5 : 3
            )
        }
    }
}

/// The app's mark, as drawn for the menu bar (`MenuBarController.makeMenuBarIcon`): a Dynamic
/// Island capsule track, a bold progress arc on its right half, a solid inner pill, and a red /
/// orange corner dot while a platform is past a threshold. Drawn on the menu bar's 20 × 18 grid
/// and scaled to the frame.
struct TokenisleMark: View {
    let ink: Color
    var alert: AlertLevel = .normal
    /// When set, the capsule's whole outline is a full progress ring in these colors (the theme's
    /// accent → glow) instead of the menu bar's dim track with a half arc in `ink`.
    var ringColors: [Color]? = nil

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 20, size.height / 18)
            context.translateBy(x: (size.width - 20 * scale) / 2, y: (size.height - 18 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            let trackRect = CGRect(x: 1.5, y: 4.0, width: 15.0, height: 10.0)
            let track = Path(roundedRect: trackRect, cornerRadius: 5.0)
            if let ringColors, !ringColors.isEmpty {
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: ringColors),
                    startPoint: CGPoint(x: trackRect.minX, y: trackRect.midY),
                    endPoint: CGPoint(x: trackRect.maxX, y: trackRect.midY)
                )
                // A soft glow under the full ring, then the ring itself.
                var glow = context
                glow.addFilter(.blur(radius: 1.2))
                glow.opacity = 0.7
                glow.stroke(track, with: shading, lineWidth: 2.2)
                context.stroke(track, with: shading, lineWidth: 1.85)
            } else {
                context.stroke(track, with: .color(ink.opacity(0.32)), lineWidth: 1.15)

                var arc = Path()
                arc.move(to: CGPoint(x: 9.0, y: 4.0))
                arc.addArc(center: CGPoint(x: 11.5, y: 9.0), radius: 5.0, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
                arc.addLine(to: CGPoint(x: 9.0, y: 14.0))
                context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 1.85, lineCap: .round))
            }

            context.fill(Path(roundedRect: CGRect(x: 4.6, y: 6.7, width: 8.8, height: 4.6), cornerRadius: 2.3), with: .color(ink))

            if alert != .normal {
                let dot: Color = alert == .critical ? .red : .orange
                context.fill(Path(ellipseIn: CGRect(x: 14.8, y: 0.8, width: 4.6, height: 4.6)), with: .color(dot))
            }
        }
        .accessibilityHidden(true)
    }
}

/// What is left of the side glass dock while it is tucked into the screen edge. Its look is the
/// user's (Settings › General: style, color, thickness, length, opacity); a warning or critical
/// usage alert always shows in orange / red.
struct SideDockTuckedStrip: View {
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    let edge: DockEdge

    var body: some View {
        let surfaces = themeManager.surfaces
        let platforms = surfaces.sideDockPlatforms
        let alerts = surfaces.showUsageModule
            ? platforms.map { usageCoordinator.snapshot(for: $0).alertLevel(using: surfaces.thresholds(for: $0)) }
            : []
        TuckedStripGraphic(
            look: TuckedStripLook(surfaces),
            alerts: alerts,
            accent: themeManager.activePalette.accent.color,
            isLeftSide: edge.isLeftSide,
            dockHeight: EdgeSnapGeometry.sideDockHeight(platformCount: platforms.count, style: surfaces.floatingHUDStyle)
        )
        .accessibilityLabel(L10n.t("AI 配额侧边栏（已收起）", "AI usage dock (hidden)", language: themeManager.resolvedLanguage))
    }
}

/// The user's choices for the tucked strip, read once from `SurfaceSettings`.
struct TuckedStripLook: Equatable {
    var style: TuckedStripStyle
    var colorSource: TuckedStripColor
    var customColor: RGBAColor
    var alertMode: TuckedStripAlerts
    var size: TuckedStripSize
    var length: TuckedStripLength
    var opacity: Double

    init(_ surfaces: SurfaceSettings) {
        style = surfaces.tuckedStripStyle
        colorSource = surfaces.tuckedStripColor
        customColor = surfaces.tuckedStripCustomColor
        alertMode = surfaces.tuckedStripAlerts
        size = surfaces.tuckedStripSize
        length = surfaces.tuckedStripLength
        opacity = surfaces.effectiveTuckedStripOpacity
    }
}

/// Draws the tucked strip from plain values, so Settings can show the same thing as a preview.
/// It is as tall as the strip itself (centred by whoever places it) and as wide as the tucked
/// window, aligned to the screen edge.
struct TuckedStripGraphic: View {
    let look: TuckedStripLook
    /// One alert per dock platform, top to bottom (empty while the usage module is off).
    let alerts: [AlertLevel]
    let accent: Color
    let isLeftSide: Bool
    let dockHeight: CGFloat

    /// The alerts the strip shows under the user's alert choice.
    private var shownAlerts: [AlertLevel] { alerts.map { look.alertMode.shown($0) } }
    private var worst: AlertLevel {
        AlertLevel.effectiveMenuBarAlert(showUsageModule: !alerts.isEmpty, platformAlerts: shownAlerts)
    }
    private var thickness: CGFloat { CGFloat(look.size.thickness(for: look.style)) }
    private var length: CGFloat {
        EdgeSnapGeometry.sideDockTuckedStripLength(dockHeight: dockHeight, fraction: look.length.fraction)
    }
    private var windowWidth: CGFloat { EdgeSnapGeometry.sideDockTuckedWidth(style: look.style, size: look.size) }

    static func alertColor(_ level: AlertLevel) -> Color? {
        switch level {
        case .critical: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .warning: return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .normal: return nil
        }
    }

    /// The color when nothing alerts; nil means the neutral light gray.
    private var restingTint: Color? {
        switch look.colorSource {
        case .neutral: return nil
        case .theme: return accent
        case .custom: return look.customColor.color
        }
    }

    var body: some View {
        Group {
            switch look.style {
            case .hairline: hairline
            case .glassHandle: glassHandle
            case .segments: segments
            case .edgeGlow: edgeGlow
            case .classic: classic
            }
        }
        .opacity(look.opacity)
        .frame(width: windowWidth, height: length + 8, alignment: isLeftSide ? .leading : .trailing)
        .animation(.easeInOut(duration: 0.35), value: shownAlerts)
    }

    // MARK: Hairline

    /// A thin rounded line, light gray with a soft dark edge so it reads on any wallpaper.
    private var hairline: some View {
        let color = Self.alertColor(worst) ?? restingTint
        return Capsule(style: .continuous)
            .fill(color ?? Color(white: 0.94))
            .frame(width: thickness, height: length)
            .shadow(color: .black.opacity(color == nil ? 0.38 : 0.22), radius: 1, x: 0, y: 0)
            .shadow(color: (Self.alertColor(worst) ?? .clear).opacity(0.7), radius: 3)
            .padding(isLeftSide ? .leading : .trailing, EdgeSnapGeometry.tuckedStripInset)
    }

    // MARK: Glass handle

    /// A slim frosted capsule: translucent white with a fine light rim and a soft shadow. An
    /// alert (when shown) tints the whole capsule rather than adding a dot.
    private func glassCapsule(tint: Color?, height: CGFloat) -> some View {
        Capsule(style: .continuous)
            .fill(tint.map { $0.opacity(0.9) } ?? Color(white: 1).opacity(0.62))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.75), lineWidth: 0.5))
            .overlay(Capsule(style: .continuous).stroke(Color.black.opacity(0.16), lineWidth: 0.5))
            .frame(width: thickness, height: height)
            .shadow(color: .black.opacity(0.22), radius: 1.5, y: 0.5)
    }

    private var glassHandle: some View {
        glassCapsule(tint: Self.alertColor(worst) ?? restingTint, height: length)
            .padding(isLeftSide ? .leading : .trailing, EdgeSnapGeometry.tuckedStripInset)
    }

    // MARK: Segments

    @ViewBuilder
    private var segments: some View {
        if alerts.isEmpty {
            glassHandle
        } else {
            let gap: CGFloat = 2.5
            let segment = max(6, (length - gap * CGFloat(alerts.count - 1)) / CGFloat(alerts.count))
            VStack(spacing: gap) {
                ForEach(Array(shownAlerts.enumerated()), id: \.offset) { _, level in
                    glassCapsule(tint: Self.alertColor(level) ?? restingTint, height: segment)
                }
            }
            .padding(isLeftSide ? .leading : .trailing, EdgeSnapGeometry.tuckedStripInset)
        }
    }

    // MARK: Edge glow

    private var edgeGlow: some View {
        let color = Self.alertColor(worst) ?? restingTint ?? accent
        let fade = LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                          .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
                                  startPoint: .top, endPoint: .bottom)
        return ZStack(alignment: isLeftSide ? .leading : .trailing) {
            Rectangle()
                .fill(LinearGradient(colors: [color.opacity(0.75), color.opacity(0.22), color.opacity(0)],
                                     startPoint: isLeftSide ? .leading : .trailing,
                                     endPoint: isLeftSide ? .trailing : .leading))
                .frame(width: windowWidth, height: length)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: max(1.5, thickness * 0.45), height: length * 0.82)
                .blur(radius: 0.6)
        }
        .mask(fade.frame(height: length))
    }

    // MARK: Classic

    private var classic: some View {
        let color = Self.alertColor(worst) ?? restingTint ?? accent
        return UnevenRoundedRectangle(
            cornerRadii: isLeftSide
                ? .init(topLeading: 0, bottomLeading: 0, bottomTrailing: thickness / 2, topTrailing: thickness / 2)
                : .init(topLeading: thickness / 2, bottomLeading: thickness / 2, bottomTrailing: 0, topTrailing: 0),
            style: .continuous
        )
        .fill(color.opacity(worst == .normal ? 0.8 : 0.95))
        .shadow(color: color.opacity(0.6), radius: 3)
        .frame(width: thickness, height: length)
    }
}

/// Settings preview of the tucked strip on a light and a dark backdrop; with alerts on, the dark
/// one shows a critical alert.
struct TuckedStripPreview: View {
    let look: TuckedStripLook
    let platformCount: Int
    let accent: Color
    let isLeftSide: Bool
    let language: ResolvedLanguage

    private func tile(title: String, alerts: [AlertLevel], dark: Bool) -> some View {
        let height: CGFloat = 110
        return VStack(spacing: 5) {
            ZStack(alignment: isLeftSide ? .leading : .trailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(
                        colors: dark
                            ? [Color(red: 0.13, green: 0.15, blue: 0.24), Color(red: 0.05, green: 0.06, blue: 0.1)]
                            : [Color(red: 0.86, green: 0.9, blue: 0.97), Color(red: 0.97, green: 0.95, blue: 0.92)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                TuckedStripGraphic(look: look, alerts: alerts, accent: accent, isLeftSide: isLeftSide, dockHeight: height)
            }
            .frame(width: 120, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        let count = max(platformCount, 1)
        let calm = Array(repeating: AlertLevel.normal, count: count)
        var alerted = calm
        alerted[min(1, count - 1)] = .critical
        let alertsShown = look.alertMode != .off
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                tile(title: L10n.t("浅色背景", "Light Background", language: language),
                     alerts: platformCount == 0 ? [] : calm, dark: false)
                tile(title: alertsShown
                        ? L10n.t("有警示时", "With an Alert", language: language)
                        : L10n.t("深色背景", "Dark Background", language: language),
                     alerts: platformCount == 0 ? [] : (alertsShown ? alerted : calm), dark: true)
            }
            .frame(maxWidth: .infinity)
            Text(alertsShown
                    ? L10n.t("警示显示为橙色、快用完显示为红色；鼠标碰到细条即滑出停靠栏。",
                             "Warnings show in orange and critical alerts in red; touch the strip to slide the dock out.",
                             language: language)
                    : L10n.t("细条不显示警示，停靠栏里仍会显示；鼠标碰到细条即滑出停靠栏。",
                             "The strip shows no alerts (the dock still does); touch the strip to slide the dock out.",
                             language: language))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// The dock's top badge: a tag-colored progress ring with the time left while a session is
/// active, otherwise the app's capsule mark (or a timer icon when AI usage is off). Opens the full dashboard.
private struct SideDockBadge: View {
    @ObservedObject var timerStore: TimerStore
    let showTimer: Bool
    let showUsage: Bool
    let isDark: Bool
    let language: ResolvedLanguage
    /// Worst usage alert across the dock's platforms: the mark's corner dot.
    var alert: AlertLevel = .normal
    /// The theme colors the mark's ring is drawn in.
    let palette: PaletteConfig
    var diameter: CGFloat = EdgeSnapGeometry.sideDockBadgeDiameter
    let action: () -> Void

    var body: some View {
        let ink = isDark ? Color.white.opacity(0.92) : Color.black.opacity(0.78)
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)

        Button(action: action) {
            ZStack {
                Circle().fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.12 : 0.07))

                if showTimer && timerStore.hasActiveSession {
                    let fraction = timerStore.completedFraction
                    Circle()
                        .stroke(tagColor.opacity(0.24), lineWidth: 2.5)
                        .padding(1.25)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.02, fraction)))
                        .stroke(tagColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.25)
                        .shadow(color: tagColor.opacity(0.55), radius: 2)
                        .animation(timerStore.isRunning ? .linear(duration: 1.0) : .easeOut(duration: 0.25), value: fraction)
                    Text(timerStore.compactSideBubbleText)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(ink)
                        .padding(.horizontal, 5)
                } else if showUsage {
                    // The menu bar's own mark, with the same alert dot.
                    TokenisleMark(ink: ink, alert: alert, ringColors: [palette.accent.color, palette.glow.color])
                        .frame(width: 22, height: 20)
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ink)
                }
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("打开 Tokenisle 面板", "Open Tokenisle", language: language))
        .accessibilityLabel(L10n.t("打开 Tokenisle 面板", "Open Tokenisle", language: language))
    }
}

/// One platform in the dock: its icon inside a usage ring, the bold percentage underneath.
/// The ring's color follows the used-based alert level; its arc and the number follow the
/// used / remaining display mode.
private struct SideDockPlatformRing: View {
    let snapshot: AIUsageSnapshot
    let thresholds: UsageAlertThresholds
    let mode: UsageDisplayMode
    let palette: PaletteConfig
    let isDark: Bool
    let language: ResolvedLanguage
    let isHovered: Bool
    var isCompactRail: Bool = false
    let action: () -> Void

    private var isConnected: Bool { snapshot.state.isConnected }

    private var tint: Color {
        guard isConnected else { return isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.38) }
        return sideDockAlertColor(snapshot.alertLevel(using: thresholds), palette: palette)
    }

    private var alertLevel: AlertLevel {
        isConnected ? snapshot.alertLevel(using: thresholds) : .normal
    }

    private var percentText: String {
        switch snapshot.state {
        case .connected:
            return snapshot.formattedPercent(
                mode: mode,
                language: language,
                verbose: false,
                warningThreshold: thresholds.warningPercent
            )
        case .loading:
            return "…"
        case .needsAuth, .error:
            return "—"
        }
    }

    var body: some View {
        let diameter: CGFloat = isCompactRail ? 32 : EdgeSnapGeometry.sideDockBadgeDiameter
        let ringStroke: CGFloat = isCompactRail ? 2.0 : 2.2
        let iconSize: CGFloat = isCompactRail ? 16 : 18
        let itemWidth = EdgeSnapGeometry.sideDockShapeWidth(for: isCompactRail ? .compactRailDock : .sideGlassDock)
        let itemHeight = EdgeSnapGeometry.sideDockItemHeight(for: isCompactRail ? .compactRailDock : .sideGlassDock)
        let fraction = isConnected
            ? snapshot.displayedFraction(mode: mode, warningThreshold: thresholds.warningPercent)
            : 0

        Button(action: action) {
            VStack(spacing: 2) {
                ZStack {
                    Circle().fill((isDark ? Color.white : Color.black).opacity(isHovered ? (isDark ? 0.16 : 0.10) : 0.0))
                    Circle()
                        .stroke((isDark ? Color.white : Color.black).opacity(isDark ? 0.14 : 0.08), lineWidth: ringStroke)
                        .padding(ringStroke * 0.5)
                    if isConnected {
                        Circle()
                            .trim(from: 0, to: CGFloat(fraction > 0 ? max(0.02, fraction) : 0))
                            .stroke(tint, style: StrokeStyle(lineWidth: ringStroke, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(ringStroke * 0.5)
                            .animation(.easeOut(duration: 0.3), value: fraction)
                    }
                    PlatformIconView(platform: snapshot.platform, size: iconSize, fallbackTint: tint)
                        .opacity(isConnected ? 1 : 0.55)
                }
                .frame(width: diameter, height: diameter)
                .scaleEffect(isHovered ? 1.07 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isHovered)

                if !isCompactRail {
                    Text(percentText)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(alertLevel == .normal ? (isDark ? Color.white.opacity(0.80) : Color.black.opacity(0.72)) : tint)
                        .frame(height: 12)
                }
            }
            .frame(width: itemWidth, height: itemHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Only fires while the app is active; the controller's own pointer tracking covers the
        // rest, and is what dismisses the card.
        .onHover { inside in
            if inside { action() }
        }
        .accessibilityLabel("\(snapshot.platform.fullName) \(percentText)")
    }
}

// MARK: - Detail card

/// The card that appears beside a hovered platform ring: icon, name, source badge, "updated … ago",
/// one bar per quota window with its reset countdown, and a Refresh / Connect button.
///
/// The view carries its own shadow margin and pointer, so its size is the size of the window that
/// shows it: `cardWidth` + `pointerLength` + the insets.
struct SidePlatformDetailCard: View {
    let platform: AIPlatform
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    /// The screen edge the dock is on; the card's pointer faces it.
    var side: EdgeDockSide = .left
    /// Where the pointer sits, measured from the top of this view (shadow margin included).
    var pointerOffsetY: CGFloat = 40
    var onConnectPlatform: (AIPlatform) -> Void

    static let cardWidth: CGFloat = 248
    static let pointerLength: CGFloat = 7
    /// Room for the shadow on the three sides away from the dock.
    static let shadowPadding: CGFloat = 10
    /// On the dock's side only the pointer needs room.
    static let dockSidePadding: CGFloat = 2

    private var isDark: Bool { themeManager.effectiveIsDark }
    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private var en: Bool { themeManager.isEnglish }
    private var palette: PaletteConfig { themeManager.activePalette }
    private var mode: UsageDisplayMode { themeManager.surfaces.usageDisplayMode }
    private var primaryText: Color { isDark ? Color.white.opacity(0.94) : .primary }
    private var dimText: Color { isDark ? Color.white.opacity(0.58) : .secondary }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    var body: some View {
        let snapshot = usageCoordinator.snapshot(for: platform)
        let shape = SideDetailCardShape(
            side: side,
            pointerY: pointerOffsetY - Self.shadowPadding,
            pointerLength: Self.pointerLength
        )

        VStack(alignment: .leading, spacing: 10) {
            header(snapshot)
            content(snapshot)
            actionButton(snapshot)
        }
        .padding(12)
        .frame(width: Self.cardWidth, alignment: .leading)
        .padding(side == .left ? .leading : .trailing, Self.pointerLength)
        .background(
            SideGlassSurface(shape: shape, palette: palette, isDark: isDark)
                .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.18), radius: 7, y: 2)
        )
        .padding(EdgeInsets(
            top: Self.shadowPadding,
            leading: side == .left ? Self.dockSidePadding : Self.shadowPadding,
            bottom: Self.shadowPadding,
            trailing: side == .left ? Self.shadowPadding : Self.dockSidePadding
        ))
        .fixedSize()
        .preferredColorScheme(themeManager.preferredColorScheme)
    }

    private func header(_ snapshot: AIUsageSnapshot) -> some View {
        HStack(alignment: .center, spacing: 8) {
            PlatformIconView(platform: platform, size: 24, fallbackTint: palette.accent.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(platform.fullName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                if snapshot.state.isConnected {
                    // Ticks by itself, like the usage grid's header.
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        // Kept through a passing failure: say these are the last known numbers.
                        Text(UsageCoordinator.updatedAgoText(since: snapshot.updatedAt, now: context.date, language: lang)
                             + (snapshot.refreshIssue.map { " · " + $0.text(language: lang) } ?? ""))
                            .font(.system(size: 10))
                            .foregroundStyle(snapshot.refreshIssue == nil ? dimText : Color.orange.opacity(0.85))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if !snapshot.sourceName.isEmpty {
                Text(snapshot.sourceName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isDark ? palette.glow.color : palette.accent.color)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(palette.accent.color.opacity(isDark ? 0.24 : 0.14)))
                    .layoutPriority(-1)
            }
        }
    }

    @ViewBuilder
    private func content(_ snapshot: AIUsageSnapshot) -> some View {
        switch snapshot.state {
        case .connected:
            let windows = [snapshot.primaryWindow, snapshot.secondaryWindow].compactMap { $0 }
            if windows.isEmpty {
                statusLine(t("已连接，暂无配额数据", "Connected — no usage data yet"))
            }
            ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                windowBlock(window)
            }
            if let note = snapshot.note {
                Text(note.longText(language: lang))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(dimText)
                    .lineLimit(2)
            }
        case .loading:
            statusLine(t("读取中…", "Loading…"))
        case .needsAuth(let reason):
            statusLine(reason.text(language: lang))
        case .error(let reason):
            statusLine(reason.text(language: lang))
        }
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(dimText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One quota window: label and `% left` / `% used`, the bar, and its reset countdown.
    private func windowBlock(_ window: UsageWindow) -> some View {
        // The color always follows the used percentage; only the number and the bar follow the mode.
        let level = platform.alertLevel(
            forUsedPercent: window.usedPercent,
            thresholds: themeManager.surfaces.thresholds(for: platform)
        )
        let tint = sideDockAlertColor(level, palette: palette)
        let fraction = window.displayedFraction(mode: mode)
        let reset = UsageCoordinator.formatReset(window.resetsAt)?.resetsInText(language: lang)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(window.displayLabel(language: lang))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(dimText)
                Spacer(minLength: 4)
                Text(window.formattedPercent(mode: mode, language: lang, verbose: true))
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            .lineLimit(1)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill((isDark ? Color.white : Color.black).opacity(0.12))
                    Capsule().fill(tint)
                        .frame(width: max(4, proxy.size.width * fraction))
                        .animation(.easeOut(duration: 0.3), value: fraction)
                }
            }
            .frame(height: 5)

            if let reset {
                Text(reset)
                    .font(.system(size: 9.5))
                    .foregroundStyle(dimText)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func actionButton(_ snapshot: AIUsageSnapshot) -> some View {
        let action = UsagePlatformAction.forState(snapshot.state)
        let isError = snapshot.state.isError
        let tint: Color = isError ? .orange : (isDark ? palette.glow.color : palette.accent.color)
        let title: String = {
            switch action {
            case .connect: return t("连接", "Connect")
            case .refresh: return isError ? t("重试", "Retry") : t("刷新", "Refresh")
            }
        }()

        Button {
            switch action {
            case .connect:
                onConnectPlatform(platform)
            case .refresh:
                // A plain fetch; it must not open a sign-in window.
                let target = platform
                Task { await usageCoordinator.refresh(target) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: action == .connect ? "link" : "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(isDark ? 0.18 : 0.13)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
