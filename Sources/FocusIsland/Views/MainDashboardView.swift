import SwiftUI
import TokenisleCore

struct MainDashboardView: View, @MainActor Equatable {
    /// Not observed here: `elapsedSeconds` changes four times a second while the timer runs, and
    /// observing the store re-rendered the whole dashboard (top bar, usage cards, glass
    /// background) on every tick. Only the parts that show timer state observe it, as their own
    /// small views (`DashboardModeSwitcher`, `ProgressRingTimerView`, `DashboardTimerControls`).
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator

    var style: DashboardSurfaceStyle = .liquidGlass
    var includeShadowPadding: Bool = false
    var isLegacyNotch: Bool = false
    var notchSafeTop: CGFloat = 0
    var isPinned: Bool = false
    var showPinButton: Bool = false
    var onTogglePin: (() -> Void)? = nil
    var onOpenSettings: () -> Void
    var onConnectPlatform: (AIPlatform) -> Void
    var onCollapse: (() -> Void)? = nil
    var onDragChanged: ((CGSize) -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil
    /// Opens the study history window; without it today's summary is plain text.
    var onOpenHistory: (() -> Void)? = nil
    /// The coffee cup (keep the display awake); only the island passes one.
    var keepAwake: KeepAwakeController? = nil
    var onOpenFullScreenFocus: (() -> Void)? = nil

    @State private var showQuickColorPopover = false
    @Namespace private var modeSwitcherNamespace

    /// Used with `.equatable()` where the host view itself re-renders on every timer tick (the
    /// island, the edge panel): the dashboard body is then only re-run when one of these inputs
    /// changes or one of the objects it observes publishes. The callbacks are not compared; the
    /// hosts pass the same actions every time, only whether one is there matters to the layout.
    static func == (lhs: MainDashboardView, rhs: MainDashboardView) -> Bool {
        lhs.timerStore === rhs.timerStore
            && lhs.themeManager === rhs.themeManager
            && lhs.usageCoordinator === rhs.usageCoordinator
            && lhs.style == rhs.style
            && lhs.includeShadowPadding == rhs.includeShadowPadding
            && lhs.isLegacyNotch == rhs.isLegacyNotch
            && lhs.notchSafeTop == rhs.notchSafeTop
            && lhs.isPinned == rhs.isPinned
            && lhs.showPinButton == rhs.showPinButton
            && (lhs.onTogglePin == nil) == (rhs.onTogglePin == nil)
            && (lhs.onCollapse == nil) == (rhs.onCollapse == nil)
            && (lhs.onDragChanged == nil) == (rhs.onDragChanged == nil)
            && (lhs.onDragEnded == nil) == (rhs.onDragEnded == nil)
            && (lhs.onOpenHistory == nil) == (rhs.onOpenHistory == nil)
            && lhs.keepAwake === rhs.keepAwake
            && (lhs.onOpenFullScreenFocus == nil) == (rhs.onOpenFullScreenFocus == nil)
    }

    private var isDark: Bool {
        style == .appleIsland || themeManager.effectiveIsDark
    }

    private var showTimer: Bool { themeManager.surfaces.showTimerModule }
    private var showUsage: Bool { themeManager.surfaces.showUsageModule }
    private var en: Bool { themeManager.isEnglish }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: timerStore.preferredLanguage)
    }

    private var hintText: String {
        let s = themeManager.surfaces
        guard s.enableGlobalHotkeys else {
            return t("右键专注岛：菜单　·　Esc 或双指上滑：收起", "Right-click: menu · Esc / swipe up: collapse")
        }
        let island = "\(s.hotkeyToggleIsland.displayString) " + t("打开 / 收起", "show/hide")
        let menu = t("右键专注岛：菜单", "Right-click: menu")
        return showTimer
            ? "\(s.hotkeyToggleTimer.displayString) " + t("开始 / 暂停", "start/pause") + t("　·　", " · ") + island + t("　·　", " · ") + menu
            : island + t("　·　", " · ") + menu + t("　·　", " · ") + t("Esc 收起", "Esc: collapse")
    }

    private var usageOnlyIsland: Bool { style == .appleIsland && !showTimer }

    /// Title and buttons sit on the pill's own row, either side of the camera, so the card has no
    /// empty band at the top.
    private var usageOnlyIslandHeader: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(themeManager.activePalette.glow.color)
                    Text(t("AI 用量", "AI Usage"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                if let keepAwake {
                    KeepAwakeCupButton(
                        controller: keepAwake,
                        look: .headerPill(isDark: true, secondary: secondaryText),
                        accent: themeManager.activePalette.accent.color,
                        language: timerStore.preferredLanguage
                    )
                    .scaleEffect(24.0 / 28.0)
                    .frame(width: 24, height: 24)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isLegacyNotch {
                Spacer(minLength: 8)
            } else {
                Spacer().frame(width: 66)
            }

            HStack(spacing: 4) {
                usageOnlyHeaderCircle(highlighted: false) {
                    usageRefreshButton(size: 11.5)
                }
                if let onOpenFullScreenFocus {
                    Button(action: onOpenFullScreenFocus) {
                        usageOnlyHeaderCircle(highlighted: false) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                    .accessibilityLabel(t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                }
                Button(action: onOpenSettings) {
                    usageOnlyHeaderCircle(highlighted: false) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(secondaryText)
                    }
                }
                .buttonStyle(.plain)
                .help(t("打开设置与账号连接", "Open Settings & Accounts"))
                .accessibilityLabel(t("打开设置", "Open Settings"))
                if let onCollapse {
                    Button(action: onCollapse) {
                        usageOnlyHeaderCircle(highlighted: true) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                        }
                    }
                    .buttonStyle(.plain)
                    .help(t("收起", "Close"))
                    .accessibilityLabel(t("收起面板", "Close panel"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: isLegacyNotch ? 26 : 37.5)
    }

    private func usageOnlyHeaderCircle<Content: View>(
        highlighted: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: 26, height: 26)
            .background(
                Circle().fill(Color.white.opacity(highlighted ? 0.22 : 0.11))
            )
            .contentShape(Circle())
    }

    /// Same text as the usage grid's header (`AIUsageGridView`).
    @ViewBuilder
    private var usageUpdatedText: some View {
        if let updated = usageCoordinator.lastUpdatedAt {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(UsageCoordinator.updatedAgoText(since: updated, now: context.date, language: themeManager.resolvedLanguage))
                    .font(.system(size: 10))
                    .foregroundStyle(isDark ? Color.white.opacity(0.48) : Color.secondary.opacity(0.72))
            }
        }
    }

    /// Same button as the usage grid's header and the usage-only island header.
    private func usageRefreshButton(size: CGFloat = 12.5) -> some View {
        Button {
            Task { await usageCoordinator.refreshAll() }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(secondaryText)
                .rotationEffect(.degrees(usageCoordinator.isRefreshing ? 360 : 0))
                .animation(
                    usageCoordinator.isRefreshing
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .default,
                    value: usageCoordinator.isRefreshing
                )
        }
        .buttonStyle(.plain)
        .help(t("立即刷新", "Refresh AI usage"))
        .accessibilityLabel(t("立即刷新 AI 用量", "Refresh AI usage"))
    }

    private func headerActionPill<Content: View>(
        highlighted: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: 28, height: 28)
            .background(
                Circle().fill(
                    (isDark ? Color.white : Color.black)
                        .opacity(highlighted ? (isDark ? 0.18 : 0.13) : 0.10)
                )
            )
            .contentShape(Circle())
    }

    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.74) : Color.black.opacity(0.58)
    }

    var body: some View {
        let palette = themeManager.activePalette
        let cornerRadius: CGFloat = (style == .appleIsland) ? 32 : 24

        VStack(spacing: 12) {
            if usageOnlyIsland {
                usageOnlyIslandHeader
            }

            // Top bar (also acts as drag handle for Floating HUD)
            if !usageOnlyIsland {
            HStack(spacing: 8) {
                // Mode Pill Switcher
                if !showTimer {
                    Text("Tokenisle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(secondaryText)
                }
                DashboardModeSwitcher(
                    timerStore: timerStore,
                    palette: palette,
                    en: en,
                    secondaryText: secondaryText,
                    namespace: modeSwitcherNamespace
                )
                .padding(2)
                .background(Capsule().fill((isDark ? Color.white : Color.black).opacity(0.10)))
                .opacity(showTimer ? 1 : 0)
                .frame(width: showTimer ? nil : 0)
                .clipped()
                .allowsHitTesting(showTimer)

                Spacer()

                // Usage only, in the menu bar panel or the edge panel: the list has no header of its
                // own, so the "updated … ago" text and refresh button of the usage grid sit here.
                if !showTimer {
                    usageUpdatedText
                }

                HStack(spacing: 6) {
                    if !showTimer {
                        headerActionPill {
                            usageRefreshButton(size: 13.5)
                        }
                    }

                    if let keepAwake {
                        KeepAwakeCupButton(
                            controller: keepAwake,
                            look: .headerPill(isDark: isDark, secondary: secondaryText),
                            accent: palette.accent.color,
                            language: timerStore.preferredLanguage
                        )
                    }

                    if let onOpenFullScreenFocus {
                        Button(action: onOpenFullScreenFocus) {
                            headerActionPill {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(showTimer ? t("全屏沉浸专注模式", "Full-Screen Focus Mode") : t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                        .accessibilityLabel(showTimer ? t("全屏沉浸专注模式", "Full-Screen Focus Mode") : t("全屏 AI 用量看板", "Full-Screen AI Quota Board"))
                    }

                    // Quick Color Customizer
                    Button {
                        showQuickColorPopover.toggle()
                    } label: {
                        headerActionPill {
                            Image(systemName: "paintpalette")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(t("快速调整白蓝 / 黑蓝配色", "Customize light/dark palette"))
                    .accessibilityLabel(t("快速调整配色", "Color palette"))
                    .popover(isPresented: $showQuickColorPopover, arrowEdge: .bottom) {
                        QuickPalettePopover(themeManager: themeManager, isAppleIsland: style == .appleIsland)
                    }

                    if showPinButton {
                        Button {
                            onTogglePin?()
                        } label: {
                            headerActionPill(highlighted: isPinned) {
                                Image(systemName: isPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(isPinned ? palette.accent.color : secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(isPinned
                              ? t("取消固定悬浮窗", "Unpin panel")
                              : t("固定悬浮窗不自动收起", "Pin panel open"))
                        .accessibilityLabel(isPinned
                                            ? t("取消固定悬浮窗", "Unpin panel")
                                            : t("固定悬浮窗", "Pin panel"))
                    }

                    Button {
                        onOpenSettings()
                    } label: {
                        headerActionPill {
                            Image(systemName: "gearshape")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(t("打开设置与账号连接", "Open Settings & Accounts"))
                    .accessibilityLabel(t("打开设置", "Open Settings"))

                    if let onCollapse {
                        Button(action: onCollapse) {
                            headerActionPill(highlighted: true) {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.74))
                            }
                        }
                        .buttonStyle(.plain)
                        .help(t("收起", "Close"))
                        .accessibilityLabel(t("收起面板", "Close panel"))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in onDragChanged?(value.translation) }
                    .onEnded { _ in onDragEnded?() }
            )
            }

            // Centerpiece Dial
            if showTimer {
            ProgressRingTimerView(
                timerStore: timerStore,
                themeManager: themeManager,
                forceDark: style == .appleIsland
            )

            // Tactile Controls + Quiet Daily Summary
            DashboardTimerControls(
                timerStore: timerStore,
                palette: palette,
                isDark: isDark,
                en: en,
                secondaryText: secondaryText,
                onOpenHistory: onOpenHistory
            )
            }

            if showTimer && showUsage {

            Divider()
                .overlay(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))

            }

            // 2x2 AI Usage Cards
            if showUsage && !showTimer {
                AIUsageListView(
                    usageCoordinator: usageCoordinator,
                    themeManager: themeManager,
                    forceDark: style == .appleIsland,
                    onConnectPlatform: onConnectPlatform
                )
                .padding(.top, (usageOnlyIsland && !isLegacyNotch) ? -10 : 0)
            } else if showUsage {
                AIUsageGridView(
                    usageCoordinator: usageCoordinator,
                    themeManager: themeManager,
                    forceDark: style == .appleIsland,
                    onConnectPlatform: onConnectPlatform
                )
            }

            // Standing reminder of the gestures that are not visible anywhere else.
            if style == .appleIsland {
                Text(hintText)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }

            if style == .appleIsland, let onCollapse {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 38, height: 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { onCollapse() }
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onEnded { value in
                                if value.translation.height < -16 {
                                    onCollapse()
                                }
                            }
                    )
                    .help(t("点击或上滑收起", "Tap or swipe up to collapse"))
                    .accessibilityLabel(t("收起面板", "Close panel"))
            }
        }
        .padding(.horizontal, style == .appleIsland ? 18 : 16)
        .padding(.bottom, (style == .appleIsland && onCollapse != nil) ? 6 : (style == .appleIsland ? 18 : 16))
        .padding(
            .top,
            (style == .appleIsland && isLegacyNotch)
                // Stacks on the 18pt above: together they put the first row a fixed small gap
                // below the hardware notch (8pt, or 6pt for the short usage-only header) on both
                // the 32pt MacBook Air and the 38pt MacBook Pro notch.
                ? DynamicIslandGeometry.legacyNotchDashboardTopPadding(
                    safeAreaTop: notchSafeTop,
                    basePadding: 18,
                    usageOnly: usageOnlyIsland
                )
                : (usageOnlyIsland ? 4 : (style == .appleIsland ? 28 : 16))
        ) // Clears the OLED cutout (~43.5pt) or classic wide notch (safeAreaTop)
        .frame(width: style == .appleIsland ? 344 : 332)
        .background(
            LiquidGlassBackground(
                themeManager: themeManager,
                cornerRadius: cornerRadius,
                style: style,
                drawsBorder: DynamicIslandGeometry.expandedInnerDrawsBorder(
                    presentationStyle: (style == .appleIsland && isLegacyNotch) ? .legacyNotch : .floatingPill
                )
            )
        )
        .shadow(
            color: includeShadowPadding ? Color.black.opacity(isDark ? 0.45 : 0.18) : .clear,
            radius: includeShadowPadding ? 12 : 0,
            y: includeShadowPadding ? 4 : 0
        )
        .padding(includeShadowPadding ? 12 : 0)
        .preferredColorScheme(style == .appleIsland ? .dark : themeManager.preferredColorScheme)
    }
}

/// Pomodoro / stopwatch switch of the dashboard's top bar. Its own view so that it, and not the
/// whole dashboard, follows the timer store. Same content as before the split.
private struct DashboardModeSwitcher: View {
    @ObservedObject var timerStore: TimerStore
    let palette: PaletteConfig
    let en: Bool
    let secondaryText: Color
    let namespace: Namespace.ID

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TimerMode.allCases, id: \.self) { m in
                let active = timerStore.mode == m
                Button {
                    withAnimation(.spring(duration: 0.34, bounce: 0.22)) {
                        timerStore.setMode(m)
                    }
                } label: {
                    Text(m.displayName(language: timerStore.preferredLanguage))
                        .lineLimit(1)
                        .fixedSize()
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            // One solid thumb that slides between the two labels.
                            if active {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [palette.accent.color, palette.glow.color.opacity(0.9)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .shadow(color: palette.accent.color.opacity(0.45), radius: 5, y: 1)
                                    .matchedGeometryEffect(id: "modeThumb", in: namespace)
                            }
                        }
                        .foregroundStyle(active ? Color.white : secondaryText.opacity(0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Reset / start-pause / skip buttons and today's summary under the dial. Its own view so that
/// it, and not the whole dashboard, follows the timer store. Same content as before the split.
private struct DashboardTimerControls: View {
    @ObservedObject var timerStore: TimerStore
    let palette: PaletteConfig
    let isDark: Bool
    let en: Bool
    let secondaryText: Color
    let onOpenHistory: (() -> Void)?

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: timerStore.preferredLanguage)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Button {
                    timerStore.reset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDark ? .white.opacity(0.85) : .primary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.14 : 0.08)))
                }
                .buttonStyle(.plain)
                .help(t("重置", "Reset"))
                .accessibilityLabel(t("重置计时器", "Reset timer"))

                Button {
                    timerStore.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: timerStore.primaryAction.systemImage)
                            .font(.system(size: 13, weight: .bold))
                        Text(timerStore.primaryAction.title(language: timerStore.preferredLanguage))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 34)
                    .background(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [palette.accent.color, palette.glow.color.opacity(0.9)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .shadow(color: palette.accent.color.opacity(0.35 * palette.glowIntensity), radius: 8, y: 3)
                }
                .buttonStyle(.plain)

                if timerStore.mode == .stopwatch {
                    // Stopwatch: Done logs what was timed and returns to zero.
                    let canFinish = timerStore.hasActiveSession
                    let doneTint = isDark ? Color(hex: "#34D399") : Color(hex: "#059669")
                    Button {
                        timerStore.finishStopwatchSession()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(doneTint)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(doneTint.opacity(isDark ? 0.22 : 0.16)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canFinish)
                    .opacity(canFinish ? 1 : 0.4)
                    .help(t("完成并记录本段", "Finish and log session"))
                    .accessibilityLabel(t("完成并记录本段", "Finish and log session"))
                } else {
                    Button {
                        timerStore.skipPhase()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isDark ? .white.opacity(0.85) : .primary)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.14 : 0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(t("跳到下一阶段", "Skip to next phase"))
                    .accessibilityLabel(t("跳到下一阶段", "Skip to next phase"))
                }
            }

            if let onOpenHistory {
                Button(action: onOpenHistory) {
                    HStack(spacing: 3) {
                        Text(timerStore.todayFormatted(language: timerStore.preferredLanguage))
                            .font(.system(size: 10.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 7.5, weight: .bold))
                            .opacity(0.7)
                    }
                    .foregroundStyle(secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("查看学习历史与统计", "View study history and stats"))
            } else {
                Text(timerStore.todayFormatted(language: timerStore.preferredLanguage))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryText)
            }
        }
    }
}

// `QuickPalettePopover` (the palette button's popover) lives in QuickPalettePopover.swift.
