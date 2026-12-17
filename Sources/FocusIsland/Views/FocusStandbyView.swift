import SwiftUI
import TokenisleCore

private enum StandbyDurationEditTarget: Equatable {
    case currentPhase
    case preset(index: Int, originalSeconds: Int)
    case newPreset
}

@MainActor
final class FocusStandbyViewModel: ObservableObject {
    @Published var chromeVisible: Bool = true
    @Published var showTagPicker: Bool = false
    @Published var showDurationPicker: Bool = false
    @Published var hasMultipleScreens: Bool = false
}

struct FocusStandbyView: View {
    @ObservedObject var vm: FocusStandbyViewModel
    @ObservedObject var timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    @ObservedObject var usageCoordinator: UsageCoordinator
    let keepAwake: KeepAwakeController
    let topSafeInset: CGFloat
    let onExit: () -> Void
    let onToggleDimOtherScreens: () -> Void

    @Namespace private var stylePillNS
    @Namespace private var usageModePillNS
    @StateObject private var usageBoardReorder = PlatformReorderState()
    @State private var dialLiveTurns: Double? = nil
    @State private var dialTurn: Int = 0
    @State private var dialLastAngle: Double? = nil
    @State private var flipMinuteDragAccum: CGFloat = 0
    @State private var flipHourDragAccum: CGFloat = 0
    @State private var hoveringFlipClock: Bool = false
    @State private var hoveringDigits: Bool = false
    @State private var durationEditTarget: StandbyDurationEditTarget = .currentPhase
    @State private var isEditingPresets: Bool = false

    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    private var tagColor: Color {
        Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
    }

    private var standbyStyle: FocusStandbyStyle {
        themeManager.surfaces.standbyStyle
    }

    private var isUsageOnlyStandby: Bool {
        !themeManager.surfaces.showTimerModule
    }

    private var showUsageStrip: Bool {
        themeManager.surfaces.showUsageModule && themeManager.surfaces.standbyShowUsage
    }

    private var canEditDuration: Bool {
        timerStore.mode == .pomodoro && !timerStore.hasActiveSession
    }

    private var currentEditableSeconds: Int {
        Int(timerStore.configuredPhaseDuration.rounded())
    }

    private var effectiveChromeVisible: Bool {
        vm.chromeVisible || vm.showTagPicker || vm.showDurationPicker || dialLiveTurns != nil || isEditingPresets
    }

    private func openDurationPicker(target: StandbyDurationEditTarget = .currentPhase) {
        guard canEditDuration else { return }
        durationEditTarget = target
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            vm.showTagPicker = false
            vm.showDurationPicker = true
        }
    }

    private func performHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func rubberBanded(_ turns: Double, minTurns: Double, maxTurns: Double) -> Double {
        func band(_ distance: Double) -> Double {
            let limit = 0.06
            return (1 - 1 / (distance * 0.55 / limit + 1)) * limit
        }
        if turns < minTurns { return minTurns - band(minTurns - turns) }
        if turns > maxTurns { return maxTurns + band(turns - maxTurns) }
        return turns
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if isUsageOnlyStandby {
                    VStack(spacing: 0) {
                        usageStandbyTopHUD
                            .padding(.top, topSafeInset + 16)
                            .padding(.horizontal, 36)
                            .opacity(effectiveChromeVisible ? 1.0 : 0.0)
                            .animation(.easeOut(duration: 0.28), value: effectiveChromeVisible)

                        Spacer(minLength: 14)

                        usageBoardStage(size: geo.size)

                        Spacer(minLength: 10)

                        if themeManager.surfaces.enabledOrderedPlatforms.count > 1 {
                            Text(t("按住拖动卡片可互换排序 · 同步所有界面", "Drag cards to reorder · syncs across Tokenisle"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.38))
                                .opacity(effectiveChromeVisible && usageBoardReorder.dragging == nil ? 1.0 : 0.0)
                                .animation(.easeOut(duration: 0.25), value: effectiveChromeVisible)
                                .animation(.easeOut(duration: 0.18), value: usageBoardReorder.dragging == nil)
                                .padding(.bottom, 22)
                        } else {
                            Spacer(minLength: 26)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        topHUD
                            .padding(.top, topSafeInset + 16)
                            .padding(.horizontal, 36)
                            .opacity(effectiveChromeVisible ? 1.0 : 0.0)
                            .animation(.easeOut(duration: 0.28), value: effectiveChromeVisible)

                        Spacer(minLength: 20)

                        // Centerpiece clock or in-fullscreen completion card
                        if let completion = timerStore.activeCompletionInfo {
                            completionOverlay(completion)
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        } else {
                            clockStage(width: geo.size.width)
                        }

                        Spacer(minLength: 20)

                        VStack(spacing: 18) {
                            if timerStore.activeCompletionInfo == nil {
                                bottomControls
                                    .opacity(effectiveChromeVisible ? 1.0 : 0.0)
                                    .animation(.easeOut(duration: 0.28), value: effectiveChromeVisible)
                            }

                            if showUsageStrip {
                                usageStrip
                                    .saturation(effectiveChromeVisible ? 0.94 : 0.28)
                                    .opacity(effectiveChromeVisible ? 0.96 : 0.48)
                                    .animation(.easeOut(duration: 0.45), value: effectiveChromeVisible)
                            }
                        }
                        .padding(.bottom, 34)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Custom frosted-glass tag & mode picker popover
                if vm.showTagPicker {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                vm.showTagPicker = false
                            }
                        }

                    tagPickerPopover
                        .padding(.top, topSafeInset + 16 + 46 + 10)
                        .padding(.leading, 36)
                        .transition(
                            .opacity.combined(with: .scale(scale: 0.94, anchor: .topLeading))
                        )
                        .zIndex(20)
                }

                // VisionOS Custom Duration Popover
                if vm.showDurationPicker {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                vm.showDurationPicker = false
                            }
                        }
                        .zIndex(24)

                    StandbyDurationPopover(
                        title: durationPopoverTitle,
                        initialSeconds: durationPopoverInitialSeconds,
                        isFocusPhase: timerStore.phase == .focus || durationEditTarget != .currentPhase,
                        maxMinutes: (timerStore.phase == .focus || durationEditTarget != .currentPhase) ? 300 : (timerStore.phase == .shortBreak ? 60 : 90),
                        accent: tagColor,
                        language: lang,
                        onCancel: {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                vm.showDurationPicker = false
                            }
                        },
                        onCommit: { newSeconds in
                            withAnimation(.snappy(duration: 0.26)) {
                                switch durationEditTarget {
                                case .currentPhase:
                                    timerStore.setCurrentPhaseDuration(seconds: newSeconds)
                                case .preset(let index, _):
                                    timerStore.setFocusPreset(at: index, seconds: newSeconds)
                                    timerStore.setCustomFocusDuration(seconds: newSeconds)
                                case .newPreset:
                                    timerStore.addFocusPreset(seconds: newSeconds)
                                    timerStore.setCustomFocusDuration(seconds: newSeconds)
                                }
                                vm.showDurationPicker = false
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(25)
                }
            }
            .background(Color.clear)
        }
    }

    private var durationPopoverTitle: String {
        switch durationEditTarget {
        case .currentPhase:
            return timerStore.phase == .focus
                ? t("自定义专注时长", "Custom Focus Duration")
                : (timerStore.phase == .shortBreak
                    ? t("自定义短休息时长", "Custom Short Break")
                    : t("自定义长休息时长", "Custom Long Break"))
        case .preset(let index, _):
            return t("修改快捷时长 \(index + 1)", "Edit Quick Length \(index + 1)")
        case .newPreset:
            return t("新增快捷时长", "Add Quick Length")
        }
    }

    private var durationPopoverInitialSeconds: Int {
        switch durationEditTarget {
        case .currentPhase, .newPreset:
            return currentEditableSeconds
        case .preset(_, let originalSeconds):
            return originalSeconds
        }
    }

    // MARK: - Top HUD

    private var topHUD: some View {
        ZStack {
            // Mathematically centered 3-way standby style switcher
            styleSwitcherPill

            HStack(spacing: 14) {
                // Left: Custom Tag + Mode large pill (no native Menu, zero double chevron)
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        vm.showTagPicker.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(tagColor)
                            .frame(width: 10, height: 10)
                            .shadow(color: tagColor.opacity(0.85), radius: 5)

                        Text(timerStore.currentTag?.name ?? t("学习", "Study"))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 1, height: 16)

                        Text(phaseLabel)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))

                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.58))
                            .rotationEffect(.degrees(vm.showTagPicker ? 180 : 0))
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .background(standbyGlassPill(highlighted: vm.showTagPicker, accent: tagColor))
                }
                .buttonStyle(StandbyPillButtonStyle())
                .help(t("切换标签与计时模式", "Switch Tag & Timer Mode"))

                Spacer(minLength: 16)

                // Right: Labeled spacious glass pills
                HStack(spacing: 10) {
                    if themeManager.surfaces.showUsageModule {
                        hudActionPill(
                            icon: showUsageStrip ? "gauge.with.dots.needle.67percent" : "eye.slash",
                            title: t("AI 用量", "AI Usage"),
                            active: showUsageStrip,
                            helpText: t("切换底部 AI 用量条 (U)", "Toggle AI Usage Strip (U)")
                        ) {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                themeManager.surfaces.standbyShowUsage.toggle()
                            }
                        }
                    }

                    if vm.hasMultipleScreens {
                        hudActionPill(
                            icon: themeManager.surfaces.standbyDimOtherScreens ? "display.2" : "rectangle.on.rectangle",
                            title: t("遮黑副屏", "Dim Displays"),
                            active: themeManager.surfaces.standbyDimOtherScreens,
                            helpText: t("遮黑其他屏幕 (B)", "Dim Other Screens (B)")
                        ) {
                            onToggleDimOtherScreens()
                        }
                    }

                    // Keep-awake status pill
                    HStack(spacing: 7) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(tagColor.opacity(0.95))
                        Text(t("常亮", "Awake"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(standbyGlassPill(highlighted: false, accent: tagColor))
                    .help(t("全屏专注期间自动保持屏幕常亮", "Display stays awake during Full-Screen Focus"))

                    // Prominent Exit pill
                    Button(action: onExit) {
                        HStack(spacing: 7) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12.5, weight: .bold))
                            Text(t("退出", "Exit"))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 20)
                        .frame(height: 46)
                        .background(standbyGlassPill(highlighted: true, accent: .white))
                    }
                    .buttonStyle(StandbyPillButtonStyle())
                    .help(exitHelpText)
                }
            }
        }
    }

    private var styleSwitcherPill: some View {
        HStack(spacing: 4) {
            ForEach(FocusStandbyStyle.allCases, id: \.self) { item in
                let selected = standbyStyle == item
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        themeManager.surfaces.standbyStyle = item
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(item.displayName(language: lang))
                            .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.58))
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background {
                        if selected {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.12)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                                )
                                .matchedGeometryEffect(id: "standbyStyleThumb", in: stylePillNS)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .frame(height: 46)
        .background(standbyGlassPill(highlighted: false, accent: .white))
    }

    // MARK: - AI-Only Panoramic Ring Board HUD & Stage

    private var usageStandbyAccent: Color {
        themeManager.activePalette.glow.color
    }

    private var usageStandbyTopHUD: some View {
        ZStack {
            usageDisplayModeSwitcherPill

            HStack(spacing: 12) {
                // Left: AI Quota Board title + live relative update time
                HStack(spacing: 10) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(usageStandbyAccent)
                    Text(t("AI 用量看板", "AI Quota Board"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))

                    if effectiveChromeVisible, let updated = usageCoordinator.lastUpdatedAt {
                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 1, height: 15)

                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(UsageCoordinator.updatedAgoText(since: updated, now: context.date, language: lang))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background(standbyGlassPill(highlighted: false, accent: usageStandbyAccent))

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        Task { await usageCoordinator.refreshAll() }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .rotationEffect(.degrees(usageCoordinator.isRefreshing ? 360 : 0))
                                .animation(
                                    usageCoordinator.isRefreshing
                                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                        : .default,
                                    value: usageCoordinator.isRefreshing
                                )
                            Text(t("刷新", "Refresh"))
                                .font(.system(size: 13.5, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(standbyGlassPill(highlighted: usageCoordinator.isRefreshing, accent: usageStandbyAccent))
                    }
                    .buttonStyle(StandbyPillButtonStyle())
                    .help(t("刷新全部 AI 配额 (R)", "Refresh AI Usage (R)"))

                    if vm.hasMultipleScreens {
                        hudActionPill(
                            icon: themeManager.surfaces.standbyDimOtherScreens ? "display.2" : "rectangle.on.rectangle",
                            title: t("遮黑副屏", "Dim Displays"),
                            active: themeManager.surfaces.standbyDimOtherScreens,
                            helpText: t("遮黑其他屏幕 (B)", "Dim Other Screens (B)")
                        ) {
                            onToggleDimOtherScreens()
                        }
                    }

                    HStack(spacing: 7) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(usageStandbyAccent.opacity(0.95))
                        Text(t("常亮", "Awake"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(standbyGlassPill(highlighted: false, accent: usageStandbyAccent))
                    .help(t("全屏期间自动保持屏幕常亮", "Display stays awake during Full-Screen mode"))

                    Button(action: onExit) {
                        HStack(spacing: 7) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12.5, weight: .bold))
                            Text(t("退出", "Exit"))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 20)
                        .frame(height: 46)
                        .background(standbyGlassPill(highlighted: true, accent: .white))
                    }
                    .buttonStyle(StandbyPillButtonStyle())
                    .help(exitHelpText)
                }
            }
        }
    }

    private var usageDisplayModeSwitcherPill: some View {
        let mode = themeManager.surfaces.usageDisplayMode
        let options: [(UsageDisplayMode, String, String)] = [
            (.used, "chart.pie.fill", t("已用", "Used")),
            (.remaining, "battery.75percent", t("剩余", "Left"))
        ]
        return HStack(spacing: 4) {
            ForEach(options, id: \.0) { item, icon, title in
                let selected = mode == item
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        themeManager.surfaces.usageDisplayMode = item
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                        Text(title)
                            .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.58))
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background {
                        if selected {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.12)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                                )
                                .matchedGeometryEffect(id: "standbyUsageModeThumb", in: usageModePillNS)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .frame(height: 46)
        .background(standbyGlassPill(highlighted: false, accent: .white))
        .help(t("切换已用 / 剩余比例 (M)", "Toggle Used / Remaining % (M)"))
    }

    @ViewBuilder
    private func usageBoardStage(size: CGSize) -> some View {
        let enabled = themeManager.surfaces.enabledOrderedPlatforms
        if enabled.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                Text(t("未启用任何 AI 平台", "No AI platforms enabled"))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
            )
        } else {
            let rowCounts = StandbyBoardLayout.rowCounts(for: enabled.count)
            let maxCols = rowCounts.max() ?? 1
            let rowCount = max(rowCounts.count, 1)

            let horizontalPad: CGFloat = 64
            let verticalChromeBudget: CGFloat = topSafeInset + 132
            let availW = max(360, size.width - horizontalPad)
            let availH = max(280, size.height - verticalChromeBudget)
            let colSpacing: CGFloat = rowCount == 1 ? 26 : 20
            let rowSpacing: CGFloat = 20

            let maxCardW = min(rowCount == 1 ? 292 : 264, (availW - colSpacing * CGFloat(max(0, maxCols - 1))) / CGFloat(maxCols))
            let cardW = max(190, maxCardW)
            let maxCardH = min(rowCount == 1 ? 328 : 262, (availH - rowSpacing * CGFloat(max(0, rowCount - 1))) / CGFloat(rowCount))
            let cardH = max(206, maxCardH)
            let ringDiameter = min(max(86, cardH * 0.45), cardW * 0.56)

            let cardSize = CGSize(width: cardW, height: cardH)

            StandbyBoardGridLayout(
                cardSize: cardSize,
                colSpacing: colSpacing,
                rowSpacing: rowSpacing
            ) {
                ForEach(enabled, id: \.self) { platform in
                    standbyUsageRingCard(
                        for: platform,
                        width: cardW,
                        height: cardH,
                        ringDiameter: ringDiameter
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .modifier(
                        PlatformReorderModifier(
                            platform: platform,
                            state: usageBoardReorder,
                            themeManager: themeManager,
                            space: "standbyUsageBoard"
                        )
                    )
                }
            }
            .coordinateSpace(name: "standbyUsageBoard")
            .onPreferenceChange(PlatformFramesKey.self) {
                if usageBoardReorder.frames != $0 { usageBoardReorder.frames = $0 }
            }
            .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private func standbyUsageRingCard(
        for platform: AIPlatform,
        width: CGFloat,
        height: CGFloat,
        ringDiameter: CGFloat
    ) -> some View {
        let snap = usageCoordinator.snapshot(for: platform)
        let thresholds = themeManager.surfaces.thresholds(for: platform)
        let mode = themeManager.surfaces.usageDisplayMode
        let alert = snap.alertLevel(using: thresholds)
        let brand = brandColor(for: platform)
        let ringColor: Color = {
            switch alert {
            case .normal: return brand
            case .warning: return Color(hex: "#FBBF24")
            case .critical: return Color(hex: "#F87171")
            }
        }()
        let headlinePercent = snap.headlinePercent(warningThreshold: thresholds.warningPercent)
        let fraction = snap.state.isConnected ? mode.displayedFraction(forUsedPercent: headlinePercent) : 0
        let strokeWidth: CGFloat = ringDiameter >= 120 ? 10 : 8.5
        let percentFontSize: CGFloat = min(40, max(26, ringDiameter * 0.27))

        VStack(spacing: height >= 260 ? 16 : 11) {
            ZStack {
                // Concentric low-opacity halo ring (pure vector, zero expensive blur shadow)
                if snap.state.isConnected {
                    Circle()
                        .stroke(ringColor.opacity(alert == .normal ? 0.10 : 0.22), lineWidth: strokeWidth + 8)
                }

                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: strokeWidth)

                if snap.state.isConnected, fraction > 0.002 {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(
                            AngularGradient(
                                colors: [ringColor.opacity(0.85), ringColor, ringColor.opacity(0.95)],
                                center: .center,
                                startAngle: .degrees(-90),
                                endAngle: .degrees(270)
                            ),
                            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: fraction)
                }

                switch snap.state {
                case .connected:
                    VStack(spacing: 2) {
                        Text(mode.formattedPercent(forUsedPercent: headlinePercent, language: lang))
                            .font(.system(size: percentFontSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(alert == .normal ? Color.white.opacity(0.96) : ringColor)
                        Text(mode == .used ? t("已用", "USED") : t("剩余", "LEFT"))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.46))
                    }
                    .padding(.horizontal, 12)
                case .loading:
                    VStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white.opacity(0.75))
                        Text(t("读取中", "Loading"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                case .needsAuth:
                    VStack(spacing: 5) {
                        Image(systemName: "link")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.52))
                        Text(t("未连接", "Not linked"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.52))
                    }
                case .error:
                    Button {
                        Task { await usageCoordinator.refresh(platform) }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(t("点击重试", "Retry"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: ringDiameter, height: ringDiameter)

            HStack(spacing: 7) {
                PlatformIconView(platform: platform, size: 18, fallbackTint: brand)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                Text(platform.displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                if snap.state.isConnected, alert != .normal {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ringColor)
                }
            }

            standbyUsageCardFooter(snapshot: snap, mode: mode)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, height >= 260 ? 20 : 14)
        .frame(width: width, height: height)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    alert == .normal ? Color.white.opacity(0.18) : ringColor.opacity(0.55),
                                    Color.white.opacity(0.05)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
        )
    }

    @ViewBuilder
    private func standbyUsageCardFooter(snapshot: AIUsageSnapshot, mode: UsageDisplayMode) -> some View {
        switch snapshot.state {
        case .connected:
            let chips = standbyCardChips(for: snapshot, mode: mode)
            VStack(spacing: 4) {
                if !chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                            HStack(spacing: 3) {
                                Text(chip.label)
                                    .foregroundStyle(.white.opacity(0.52))
                                Text(chip.value)
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.90))
                            }
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                            )
                        }
                    }
                }
                if snapshot.refreshIssue != nil {
                    Text(t("上次数据 ", "Last known ") + snapshot.updatedAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.orange.opacity(0.86))
                }
            }
            .frame(minHeight: 24)
        case .needsAuth(let reason):
            Text(reason.text(language: lang))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
                .frame(minHeight: 24)
        case .error(let reason):
            Text(reason.text(language: lang))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
                .frame(minHeight: 24)
        case .loading:
            Color.clear.frame(height: 24)
        }
    }

    private func standbyCardChips(for snapshot: AIUsageSnapshot, mode: UsageDisplayMode) -> [(label: String, value: String)] {
        var list: [(label: String, value: String)] = []
        if let p = snapshot.primaryWindow {
            list.append((p.displayLabel(language: lang), p.formattedPercent(mode: mode, language: lang)))
        }
        if let s = snapshot.secondaryWindow {
            list.append((s.displayLabel(language: lang), s.formattedPercent(mode: mode, language: lang)))
        } else if let reset = UsageCoordinator.formatReset(snapshot.primaryWindow?.resetsAt) {
            list.append((ResetCountdown.tagLabel(language: lang), reset.compactText(language: lang)))
        }
        if let note = snapshot.note {
            let tag = note.tag(language: lang)
            list.append((tag.label, tag.value))
        }
        return Array(list.prefix(3))
    }

    private func hudActionPill(
        icon: String,
        title: String,
        active: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 13.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.white.opacity(0.95) : Color.white.opacity(0.58))
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(standbyGlassPill(highlighted: active, accent: tagColor))
        }
        .buttonStyle(StandbyPillButtonStyle())
        .help(helpText)
    }

    private var tagPickerPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Mode segmented switcher
            HStack(spacing: 4) {
                ForEach([TimerMode.pomodoro, TimerMode.stopwatch], id: \.self) { m in
                    let isSelected = timerStore.mode == m
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            timerStore.setMode(m)
                        }
                    } label: {
                        Text(m.displayName(language: lang))
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.60))
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                Capsule().fill(isSelected ? Color.white.opacity(0.16) : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.06)))

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 1)

            // Tag list with glowing color dots
            VStack(spacing: 4) {
                ForEach(timerStore.tags) { tag in
                    let isCurrent = tag.id == timerStore.currentTag?.id
                    let dotColor = Color(hex: tag.colorHex)
                    Button {
                        timerStore.selectTag(id: tag.id)
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            vm.showTagPicker = false
                        }
                    } label: {
                        HStack(spacing: 11) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 10, height: 10)
                                .shadow(color: dotColor.opacity(0.8), radius: 4)

                            Text(tag.name)
                                .font(.system(size: 14, weight: isCurrent ? .semibold : .medium))
                                .foregroundStyle(isCurrent ? Color.white : Color.white.opacity(0.82))

                            Spacer()

                            if isCurrent {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(dotColor)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isCurrent ? Color.white.opacity(0.12) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 250)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.09, green: 0.095, blue: 0.12).opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
        )
        .shadow(color: .black.opacity(0.65), radius: 28, y: 14)
    }

    private func standbyGlassPill(highlighted: Bool, accent: Color) -> some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: highlighted
                        ? [Color.white.opacity(0.16), Color.white.opacity(0.09)]
                        : [Color.white.opacity(0.105), Color.white.opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                highlighted ? accent.opacity(0.45) : Color.white.opacity(0.24),
                                Color.white.opacity(0.07)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
    }

    private var exitHelpText: String {
        if themeManager.surfaces.enableGlobalHotkeys {
            let key = themeManager.surfaces.hotkeyToggleStandby.displayString
            return t("退出全屏专注 (Esc / \(key))", "Exit Full-Screen Focus (Esc / \(key))")
        }
        return t("退出全屏专注 (Esc)", "Exit Full-Screen Focus (Esc)")
    }

    private var phaseLabel: String {
        if timerStore.mode == .stopwatch {
            return TimerMode.stopwatch.displayName(language: lang)
        }
        return timerStore.phase.displayName(language: lang)
    }

    // MARK: - 3 Clock Views

    @ViewBuilder
    private func clockStage(width: CGFloat) -> some View {
        switch standbyStyle {
        case .minimalDigits:
            minimalDigitsView(screenWidth: width)
        case .ambientRing:
            ambientRingView
        case .flipClock:
            flipClockView
        }
    }

    private func minimalDigitsView(screenWidth: CGFloat) -> some View {
        let fontSize = min(max(screenWidth * 0.145, 96), 196)
        let stepSec = timerStore.phase == .focus ? 300 : 60
        let stepLabel = timerStore.phase == .focus ? "5m" : "1m"

        return VStack(spacing: 24) {
            HStack(spacing: 28) {
                if canEditDuration {
                    digitsStepperButton(symbol: "minus", label: stepLabel) {
                        withAnimation(.snappy(duration: 0.22)) {
                            timerStore.nudgeCurrentPhaseDuration(deltaSeconds: -stepSec)
                        }
                        performHaptic(.alignment)
                    }
                    .opacity((effectiveChromeVisible || hoveringDigits) ? 1 : 0)
                }

                Text(timerStore.formattedTime)
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(timerStore.isRunning ? 0.96 : 0.88))
                    .contentTransition(.numericText())
                    .contentShape(Rectangle())
                    .onTapGesture {
                        openDurationPicker()
                    }
                    .help(canEditDuration ? t("点击自定义时长", "Click to customize duration") : "")

                if canEditDuration {
                    digitsStepperButton(symbol: "plus", label: stepLabel) {
                        withAnimation(.snappy(duration: 0.22)) {
                            timerStore.nudgeCurrentPhaseDuration(deltaSeconds: stepSec)
                        }
                        performHaptic(.alignment)
                    }
                    .opacity((effectiveChromeVisible || hoveringDigits) ? 1 : 0)
                }
            }
            .onHover { hoveringDigits = $0 }

            if canEditDuration {
                precisionDurationScrubber
            } else {
                // Adaptive sub-pixel progress beam while running (0% CPU when paused)
                let refreshInterval = StandbyWaveMath.progressRefreshInterval(
                    totalDurationSeconds: timerStore.totalPhaseDuration,
                    isRing: false
                )
                TimelineView(.animation(minimumInterval: refreshInterval, paused: !timerStore.isRunning)) { _ in
                    let fraction = timerStore.liveCompletedFraction
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.10))
                            .frame(width: 400, height: 5)
                        Capsule(style: .continuous)
                            .fill(tagColor.opacity(0.20))
                            .frame(width: max(11, 400 * CGFloat(fraction) + 6), height: 11)
                            .offset(x: -3)
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tagColor.opacity(0.78), tagColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(5, 400 * CGFloat(fraction)), height: 5)
                            .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                    }
                }
            }

            estimatedEndCaption
        }
    }

    private func digitsStepperButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .bold))
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white.opacity(0.90))
            .frame(width: 48, height: 48)
            .background(
                Circle()
                    .fill(Color.white.opacity(0.09))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            )
        }
        .buttonStyle(StandbyPillButtonStyle())
    }

    private var precisionDurationScrubber: some View {
        let trackWidth: CGFloat = 460
        let isFocus = timerStore.phase == .focus
        let minSec = isFocus ? TimerDialMath.minSeconds : 60
        let maxSec = isFocus ? TimerDialMath.maxSeconds : (timerStore.phase == .shortBreak ? 3600 : 5400)
        let stepSec = isFocus ? 300 : 60
        let currentSec = min(max(currentEditableSeconds, minSec), maxSec)
        let fraction = Double(currentSec - minSec) / Double(max(1, maxSec - minSec))
        let tickFractions: [Double] = isFocus
            ? [0.0, 25.0/175.0, 55.0/175.0, 85.0/175.0, 115.0/175.0, 145.0/175.0, 1.0]
            : [0.0, 0.25, 0.50, 0.75, 1.0]

        return VStack(spacing: 8) {
            ZStack(alignment: .leading) {
                // Ruler ticks
                ForEach(Array(tickFractions.enumerated()), id: \.offset) { _, tf in
                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 1.5, height: 14)
                        .offset(x: max(0, min(trackWidth - 1.5, trackWidth * CGFloat(tf) - 0.75)))
                }

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.11))
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                    .frame(width: trackWidth, height: 8)

                Capsule(style: .continuous)
                    .fill(tagColor.opacity(0.22))
                    .frame(width: max(14, trackWidth * CGFloat(fraction) + 6), height: 14)
                    .offset(x: -3)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tagColor.opacity(0.75), tagColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(8, trackWidth * CGFloat(fraction)), height: 8)

                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(tagColor, lineWidth: 3))
                    .shadow(color: tagColor.opacity(0.5), radius: 8)
                    .offset(x: max(0, min(trackWidth - 22, trackWidth * CGFloat(fraction) - 11)))
            }
            .frame(width: trackWidth, height: 34)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let clampedX = min(max(value.location.x, 0), trackWidth)
                        let t = Double(clampedX / trackWidth)
                        let raw = Double(minSec) + t * Double(maxSec - minSec)
                        let snapped = Int((raw / Double(stepSec)).rounded()) * stepSec
                        let clamped = min(max(snapped, minSec), maxSec)
                        guard clamped != currentEditableSeconds else { return }
                        performHaptic(clamped % 3600 == 0 ? .levelChange : .alignment)
                        withAnimation(.snappy(duration: 0.18)) {
                            timerStore.setCurrentPhaseDuration(seconds: clamped)
                        }
                    }
            )
        }
    }

    private var ambientRingView: some View {
        let ringSize: CGFloat = 364
        let lineWidth: CGFloat = 11
        let isFocus = timerStore.phase == .focus
        let minSec = isFocus ? TimerDialMath.minSeconds : 60
        let maxSec = isFocus ? TimerDialMath.maxSeconds : (timerStore.phase == .shortBreak ? 3600 : 5400)
        let stepSec = isFocus ? 300 : 60
        let minTurns = Double(minSec) / 3600.0
        let maxTurns = Double(maxSec) / 3600.0

        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.09), lineWidth: lineWidth)
                .frame(width: ringSize, height: ringSize)

            ForEach(0..<12, id: \.self) { idx in
                Capsule()
                    .fill(Color.white.opacity(idx % 3 == 0 ? 0.30 : 0.14))
                    .frame(width: idx % 3 == 0 ? 2.5 : 1.5, height: idx % 3 == 0 ? 9 : 5)
                    .offset(y: -(ringSize / 2 + 18))
                    .rotationEffect(.degrees(Double(idx) * 30))
            }

            if canEditDuration {
                let displayTurns = dialLiveTurns ?? (Double(min(max(currentEditableSeconds, minSec), maxSec)) / 3600.0)
                let arcFraction = max(TimerDialMath.normalizedAngle(forTurns: min(displayTurns, maxTurns)), 0.015)

                Circle()
                    .trim(from: 0, to: arcFraction)
                    .stroke(
                        tagColor.opacity(0.18),
                        style: StrokeStyle(lineWidth: lineWidth + 10, lineCap: .round)
                    )
                    .frame(width: ringSize, height: ringSize)
                    .rotationEffect(.degrees(-90))

                Circle()
                    .trim(from: 0, to: arcFraction)
                    .stroke(
                        LinearGradient(
                            colors: [tagColor.opacity(0.78), tagColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .frame(width: ringSize, height: ringSize)
                    .rotationEffect(.degrees(-90))

                // Draggable luminous VisionOS rotary dial thumb
                ZStack {
                    Circle()
                        .fill(tagColor.opacity(0.32))
                        .frame(width: dialLiveTurns != nil ? 34 : 28, height: dialLiveTurns != nil ? 34 : 28)
                    Circle()
                        .fill(Color.white)
                        .frame(width: dialLiveTurns != nil ? 22 : 18, height: dialLiveTurns != nil ? 22 : 18)
                        .overlay(Circle().strokeBorder(tagColor, lineWidth: 3))
                }
                .offset(y: -(ringSize / 2))
                .rotationEffect(.degrees(360 * arcFraction))
                .animation(dialLiveTurns == nil ? .spring(response: 0.35, dampingFraction: 0.80) : nil, value: arcFraction)
            } else {
                // Adaptive sub-pixel continuous sweep while running; zero CPU when paused
                let refreshInterval = StandbyWaveMath.progressRefreshInterval(
                    totalDurationSeconds: timerStore.totalPhaseDuration,
                    isRing: true
                )
                TimelineView(.animation(minimumInterval: refreshInterval, paused: !timerStore.isRunning)) { _ in
                    let fraction = timerStore.liveCompletedFraction
                    ZStack {
                        if fraction > 0.0015 {
                            Circle()
                                .trim(from: 0, to: fraction)
                                .stroke(
                                    tagColor.opacity(0.18),
                                    style: StrokeStyle(lineWidth: lineWidth + 10, lineCap: .round)
                                )
                                .frame(width: ringSize, height: ringSize)
                                .rotationEffect(.degrees(-90))
                                .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)

                            Circle()
                                .trim(from: 0, to: fraction)
                                .stroke(
                                    LinearGradient(
                                        colors: [tagColor.opacity(0.78), tagColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                                )
                                .frame(width: ringSize, height: ringSize)
                                .rotationEffect(.degrees(-90))
                                .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)

                            Circle()
                                .fill(tagColor.opacity(0.35))
                                .frame(width: 17, height: 17)
                                .offset(y: -(ringSize / 2))
                                .rotationEffect(.degrees(360 * fraction))
                                .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)

                            Circle()
                                .fill(Color.white)
                                .frame(width: 9, height: 9)
                                .offset(y: -(ringSize / 2))
                                .rotationEffect(.degrees(360 * fraction))
                                .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text(phaseLabel.uppercased())
                        .font(.system(size: 12.5, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(tagColor.opacity(0.92))

                    if canEditDuration && currentEditableSeconds > 3600 {
                        let extraHours = (currentEditableSeconds - 1) / 3600
                        Text("+\(extraHours)h")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tagColor.opacity(0.38)))
                    }
                }

                Text(timerStore.formattedTime)
                    .font(.system(size: 82, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.96))
                    .contentTransition(.numericText())
                    .contentShape(Rectangle())
                    .onTapGesture {
                        openDurationPicker()
                    }
                    .help(canEditDuration ? t("点击自定义时长", "Click to customize duration") : "")

                estimatedEndCaption
            }
        }
        .frame(width: ringSize + 44, height: ringSize + 44)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    guard canEditDuration else { return }
                    let center = (ringSize + 44) * 0.5
                    let dx = Double(value.location.x - center)
                    let dy = Double(value.location.y - center)
                    guard dx * dx + dy * dy > 1800 else { return }
                    var angle = atan2(dx, -dy) / (2 * Double.pi)
                    if angle < 0 { angle += 1 }

                    if let last = dialLastAngle {
                        if last > 0.75 && angle < 0.25 {
                            dialTurn = min(dialTurn + 1, Int(maxTurns.rounded(.up)))
                        } else if last < 0.25 && angle > 0.75 {
                            dialTurn = max(dialTurn - 1, -1)
                        }
                    } else {
                        let current = Double(currentEditableSeconds) / 3600.0
                        let maxTurnIdx = max(0, Int(maxTurns) - 1)
                        dialTurn = min(max(Int((current - angle).rounded()), 0), maxTurnIdx)
                    }
                    dialLastAngle = angle

                    let rawTurns = Double(dialTurn) + angle
                    dialLiveTurns = rubberBanded(rawTurns, minTurns: minTurns, maxTurns: maxTurns)

                    let rawSec = rawTurns * 3600.0
                    let snapped = Int((rawSec / Double(stepSec)).rounded()) * stepSec
                    let clamped = min(max(snapped, minSec), maxSec)
                    guard clamped != currentEditableSeconds else { return }
                    performHaptic(clamped % 3600 == 0 || clamped == minSec ? .levelChange : .alignment)
                    withAnimation(.snappy(duration: 0.24)) {
                        timerStore.setCurrentPhaseDuration(seconds: clamped)
                    }
                }
                .onEnded { _ in
                    dialLastAngle = nil
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.80)) {
                        dialLiveTurns = nil
                    }
                }
        )
    }

    private var flipClockView: some View {
        let total = max(0, Int(timerStore.mode == .pomodoro ? ceil(timerStore.remainingSeconds) : floor(timerStore.elapsedSeconds)))
        let parts = FocusStandbyFormatter.flipDigits(forSeconds: total)
        let flapW: CGFloat = parts.hours == nil ? 112 : 88
        let flapH: CGFloat = parts.hours == nil ? 188 : 150
        let fontSize: CGFloat = parts.hours == nil ? 122 : 94
        let stepSec = timerStore.phase == .focus ? 300 : 60

        return VStack(spacing: 28) {
            HStack(spacing: 26) {
                if let hours = parts.hours {
                    interactiveFlipGroup(
                        digits: hours,
                        width: flapW,
                        height: flapH,
                        fontSize: fontSize,
                        stepSeconds: 3600,
                        dragAccum: $flipHourDragAccum
                    )
                    flipColon(height: flapH)
                }
                interactiveFlipGroup(
                    digits: parts.minutes,
                    width: flapW,
                    height: flapH,
                    fontSize: fontSize,
                    stepSeconds: stepSec,
                    dragAccum: $flipMinuteDragAccum
                )
                flipColon(height: flapH)
                flipDigitPair(parts.seconds, width: flapW, height: flapH, fontSize: fontSize)
                    .contentShape(Rectangle())
                    .onTapGesture { openDurationPicker() }
            }
            .onHover { hoveringFlipClock = $0 }

            estimatedEndCaption
        }
    }

    private func interactiveFlipGroup(
        digits: String,
        width: CGFloat,
        height: CGFloat,
        fontSize: CGFloat,
        stepSeconds: Int,
        dragAccum: Binding<CGFloat>
    ) -> some View {
        VStack(spacing: 12) {
            if canEditDuration {
                flipStepperPill(systemImage: "chevron.up") {
                    timerStore.nudgeCurrentPhaseDuration(deltaSeconds: stepSeconds)
                    performHaptic(.alignment)
                }
                .opacity((effectiveChromeVisible || hoveringFlipClock) ? 1 : 0)
            }

            flipDigitPair(digits, width: width, height: height, fontSize: fontSize)
                .contentShape(Rectangle())
                .onTapGesture {
                    openDurationPicker()
                }
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard canEditDuration else { return }
                            let threshold: CGFloat = 24
                            let deltaY = -value.translation.height // dragging UP increases time
                            let stepsTotal = Int((deltaY / threshold).rounded(.towardZero))
                            let lastSteps = Int((dragAccum.wrappedValue / threshold).rounded(.towardZero))
                            let diff = stepsTotal - lastSteps
                            if diff != 0 {
                                dragAccum.wrappedValue = CGFloat(stepsTotal) * threshold
                                timerStore.nudgeCurrentPhaseDuration(deltaSeconds: diff * stepSeconds)
                                performHaptic(.alignment)
                            }
                        }
                        .onEnded { _ in
                            dragAccum.wrappedValue = 0
                        }
                )

            if canEditDuration {
                flipStepperPill(systemImage: "chevron.down") {
                    timerStore.nudgeCurrentPhaseDuration(deltaSeconds: -stepSeconds)
                    performHaptic(.alignment)
                }
                .opacity((effectiveChromeVisible || hoveringFlipClock) ? 1 : 0)
            }
        }
    }

    private func flipStepperPill(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 68, height: 28)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.09))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                )
        }
        .buttonStyle(StandbyPillButtonStyle())
    }

    private func flipDigitPair(_ digits: String, width: CGFloat, height: CGFloat, fontSize: CGFloat) -> some View {
        let chars = Array(digits)
        let first = chars.indices.contains(0) ? String(chars[0]) : "0"
        let second = chars.indices.contains(1) ? String(chars[1]) : "0"
        return HStack(spacing: 10) {
            SingleFlipFlap(character: first, width: width, height: height, fontSize: fontSize, accent: tagColor)
            SingleFlipFlap(character: second, width: width, height: height, fontSize: fontSize, accent: tagColor)
        }
    }

    private func flipColon(height: CGFloat) -> some View {
        VStack(spacing: height * 0.16) {
            Circle().fill(Color.white.opacity(0.38)).frame(width: 10, height: 10)
            Circle().fill(Color.white.opacity(0.38)).frame(width: 10, height: 10)
        }
    }

    @ViewBuilder
    private var estimatedEndCaption: some View {
        if timerStore.mode == .pomodoro, timerStore.isRunning {
            Text(FocusStandbyFormatter.estimatedEndTimeText(remainingSeconds: timerStore.remainingSeconds, language: lang))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
        } else if !timerStore.isRunning && timerStore.hasActiveSession {
            Text(t("已暂停 · 按空格继续", "Paused · Press Space to resume"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
        } else if !timerStore.hasActiveSession {
            if canEditDuration {
                let endText = FocusStandbyFormatter.estimatedEndTimeText(
                    remainingSeconds: TimeInterval(currentEditableSeconds),
                    language: lang
                )
                let gestureHint: String = {
                    switch standbyStyle {
                    case .ambientRing:
                        return t("拖动圆环调时 · 点击数字自定义", "Drag ring to adjust · Click time to customize")
                    case .flipClock:
                        return t("上下拖动翻页调时 · 点击数字自定义", "Drag flaps up/down · Click time to customize")
                    case .minimalDigits:
                        return t("拖动标尺调时 · 点击数字自定义", "Drag scrubber · Click time to customize")
                    }
                }()
                Text("\(gestureHint) · \(endText)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.44))
            } else if themeManager.surfaces.enableGlobalHotkeys {
                let key = themeManager.surfaces.hotkeyToggleStandby.displayString
                Text(t("按空格开始计时 · Esc 或 \(key) 退出", "Press Space to start · Esc or \(key) to exit"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
            } else {
                Text(t("按空格开始计时 · Esc 退出", "Press Space to start · Esc to exit"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
            }
        }
    }

    // MARK: - Bottom Controls & AI Usage Strip

    private var bottomControls: some View {
        VStack(spacing: 14) {
            if canEditDuration {
                let isFocus = timerStore.phase == .focus
                let presets: [Int] = isFocus
                    ? timerStore.settings.focusPresetSeconds
                    : [300, 600, 900, 1200, 1800]
                let activeSeconds = currentEditableSeconds
                let isCustomSelected = !presets.contains(activeSeconds)

                HStack(spacing: 10) {
                    ForEach(Array(presets.enumerated()), id: \.element) { index, seconds in
                        let selected = activeSeconds == seconds
                        Button {
                            if isFocus && isEditingPresets {
                                openDurationPicker(target: .preset(index: index, originalSeconds: seconds))
                            } else {
                                withAnimation(.snappy(duration: 0.24)) {
                                    timerStore.setCurrentPhaseDuration(seconds: seconds)
                                }
                                performHaptic(.alignment)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(TimerSettings.focusPresetLabel(seconds: seconds))
                                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                if isFocus && isEditingPresets {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.68))
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(
                                Capsule()
                                    .fill(selected ? tagColor.opacity(0.32) : Color.white.opacity(0.08))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                (isFocus && isEditingPresets)
                                                    ? tagColor.opacity(0.82)
                                                    : (selected ? tagColor.opacity(0.75) : Color.white.opacity(0.12)),
                                                lineWidth: 1
                                            )
                                    )
                            )
                        }
                        .buttonStyle(StandbyPillButtonStyle())
                        .overlay(alignment: .topTrailing) {
                            if isFocus && isEditingPresets && presets.count > 1 {
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        timerStore.removeFocusPreset(at: index)
                                    }
                                    performHaptic(.alignment)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.system(size: 14))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, Color(hex: "#EF4444"))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -5)
                            }
                        }
                        .contextMenu {
                            if isFocus {
                                Button(t("编辑此快捷时长…", "Edit Quick Length…")) {
                                    openDurationPicker(target: .preset(index: index, originalSeconds: seconds))
                                }
                                let currentLabel = TimerSettings.focusPresetLabel(seconds: activeSeconds)
                                Button(t("改成当前时长（\(currentLabel)）", "Use Current Length (\(currentLabel))")) {
                                    timerStore.setFocusPreset(at: index, seconds: activeSeconds)
                                }
                                .disabled(presets.contains(activeSeconds))
                                Divider()
                                let label = TimerSettings.focusPresetLabel(seconds: seconds)
                                Button(t("移除（\(label)）", "Remove (\(label))")) {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        timerStore.removeFocusPreset(at: index)
                                    }
                                }
                                .disabled(presets.count <= 1)
                                Button(t("恢复默认快捷时长", "Restore Default Quick Lengths")) {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        timerStore.resetFocusPresets()
                                    }
                                }
                                .disabled(presets == TimerSettings.defaultFocusPresetSeconds)
                            }
                        }
                        .help(
                            isFocus
                                ? (isEditingPresets
                                    ? t("点击修改此快捷时长", "Click to edit this preset")
                                    : t("点击使用 · 右键或点右侧编辑按钮可修改此快捷时长", "Click to use · Right-click or tap Edit to customize"))
                                : ""
                        )
                    }

                    if isFocus && timerStore.canAddFocusPreset {
                        Button {
                            openDurationPicker(target: .newPreset)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(width: 38, height: 38)
                                .background(
                                    Circle()
                                        .fill(Color.white.opacity(0.08))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                                )
                        }
                        .buttonStyle(StandbyPillButtonStyle())
                        .help(t("新增快捷时长（最多 5 个）", "Add Quick Length (up to 5)"))
                    }

                    Button {
                        openDurationPicker(target: .currentPhase)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .semibold))
                            Text(
                                isCustomSelected
                                    ? TimerSettings.focusPresetLabel(seconds: activeSeconds)
                                    : t("自定义", "Custom")
                            )
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(isCustomSelected ? Color.white : Color.white.opacity(0.72))
                        .padding(.horizontal, 15)
                        .frame(height: 38)
                        .background(
                            Capsule()
                                .fill(isCustomSelected ? tagColor.opacity(0.32) : Color.white.opacity(0.08))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            isCustomSelected ? tagColor.opacity(0.75) : Color.white.opacity(0.14),
                                            lineWidth: 1
                                        )
                                )
                        )
                    }
                    .buttonStyle(StandbyPillButtonStyle())
                    .help(t("自定义精确时长", "Custom exact duration"))

                    if isFocus {
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                isEditingPresets.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isEditingPresets ? "checkmark" : "pencil")
                                    .font(.system(size: 12, weight: .semibold))
                                if isEditingPresets {
                                    Text(t("完成", "Done"))
                                        .font(.system(size: 13, weight: .semibold))
                                }
                            }
                            .foregroundStyle(isEditingPresets ? Color.white : Color.white.opacity(0.68))
                            .padding(.horizontal, isEditingPresets ? 14 : 11)
                            .frame(height: 38)
                            .background(
                                Capsule()
                                    .fill(isEditingPresets ? tagColor.opacity(0.36) : Color.white.opacity(0.08))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                isEditingPresets ? tagColor.opacity(0.80) : Color.white.opacity(0.14),
                                                lineWidth: 1
                                            )
                                    )
                            )
                        }
                        .buttonStyle(StandbyPillButtonStyle())
                        .help(t("编辑底部的快捷时长标签", "Edit quick length presets"))

                        if isEditingPresets && presets != TimerSettings.defaultFocusPresetSeconds {
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                    timerStore.resetFocusPresets()
                                }
                                performHaptic(.alignment)
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(width: 38, height: 38)
                                    .background(
                                        Circle()
                                            .fill(Color.white.opacity(0.08))
                                            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                                    )
                            }
                            .buttonStyle(StandbyPillButtonStyle())
                            .help(t("恢复默认快捷时长", "Restore default presets"))
                        }
                    }
                }
                .onChange(of: timerStore.phase) { _, _ in
                    isEditingPresets = false
                }
                .onChange(of: timerStore.hasActiveSession) { _, active in
                    if active { isEditingPresets = false }
                }
            }

            HStack(spacing: 16) {
                Button {
                    timerStore.reset()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .semibold))
                        Text(t("重置", "Reset"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(timerStore.hasActiveSession ? 0.90 : 0.36))
                    .padding(.horizontal, 20)
                    .frame(height: 52)
                    .background(standbyGlassPill(highlighted: false, accent: .white))
                }
                .buttonStyle(StandbyPillButtonStyle())
                .disabled(!timerStore.hasActiveSession)
                .help(t("重置 (R)", "Reset (R)"))

                let action = timerStore.primaryAction
                Button {
                    timerStore.togglePlayPause()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 15.5, weight: .bold))
                        Text(action.title(language: lang))
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 34)
                    .frame(height: 54)
                    .background(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [tagColor.opacity(0.98), tagColor.opacity(0.76)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.30), lineWidth: 1)
                            )
                    )
                    .shadow(color: tagColor.opacity(0.42), radius: 16, y: 4)
                }
                .buttonStyle(StandbyPillButtonStyle())
                .help(t("开始 / 暂停 (Space)", "Start / Pause (Space)"))

                Button {
                    timerStore.skipPhase()
                } label: {
                    HStack(spacing: 8) {
                        Text(t("跳过", "Skip"))
                            .font(.system(size: 14, weight: .semibold))
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.90))
                    .padding(.horizontal, 20)
                    .frame(height: 52)
                    .background(standbyGlassPill(highlighted: false, accent: .white))
                }
                .buttonStyle(StandbyPillButtonStyle())
                .help(t("跳到下一阶段 (S)", "Skip Phase (S)"))
            }
        }
    }

    private func brandColor(for platform: AIPlatform) -> Color {
        switch platform {
        case .claude: return Color(hex: "#E59268")
        case .gemini: return Color(hex: "#7AA7FF")
        case .chatgpt: return Color(hex: "#4ADEB0")
        case .muse: return Color(hex: "#B794F6")
        case .antigravity: return Color(hex: "#58C4F6")
        case .grokBot: return Color(hex: "#A5B4FC")
        }
    }

    private var usageStrip: some View {
        let enabled = themeManager.surfaces.enabledOrderedPlatforms
        let mode = themeManager.surfaces.usageDisplayMode
        return HStack(spacing: 18) {
            ForEach(Array(enabled.enumerated()), id: \.element) { idx, platform in
                let snap = usageCoordinator.snapshot(for: platform)
                let alert = snap.alertLevel(using: themeManager.surfaces.thresholds(for: platform))
                let headline = UsageHeadline.top(from: [snap], order: [platform])
                let pctText = headline?.formattedPercent(mode: mode, language: lang) ?? "–"
                let fraction = headline?.displayedFraction(mode: mode) ?? 0
                let brand = brandColor(for: platform)
                let accentColor: Color = {
                    switch alert {
                    case .normal: return brand
                    case .warning: return Color(hex: "#FBBF24")
                    case .critical: return Color(hex: "#F87171")
                    }
                }()

                if idx > 0 {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1, height: 16)
                }

                HStack(spacing: 8) {
                    PlatformIconView(platform: platform, size: 16, fallbackTint: brand)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                    Text(platform.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))

                    Text(pctText)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(alert == .normal ? Color.white.opacity(0.95) : accentColor)

                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.11))
                            .frame(width: 28, height: 3)
                        Capsule(style: .continuous)
                            .fill(accentColor.opacity(alert == .normal ? 0.80 : 0.95))
                            .frame(width: max(3, 28 * CGFloat(fraction)), height: 3)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 44)
        .background(standbyGlassPill(highlighted: false, accent: .white))
    }

    // MARK: - In-Fullscreen Completion Card

    private func completionOverlay(_ info: PhaseCompletionInfo) -> some View {
        let nextColor = info.nextPhase == .focus ? tagColor : Color.green
        return VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(nextColor)
                .shadow(color: nextColor.opacity(0.55), radius: 12)

            VStack(spacing: 6) {
                Text(
                    info.completedPhase == .focus
                        ? t("\(info.tagName) · 专注完成", "\(info.tagName) · Focus Complete")
                        : t("休息结束", "Break Complete")
                )
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)

                Text(t("已完成 \(info.completedMinutes) 分钟 · \(info.todaySummary)", "\(info.completedMinutes) min complete · \(info.todaySummary)"))
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.68))
            }

            HStack(spacing: 14) {
                Button {
                    timerStore.dismissCompletionInfo()
                } label: {
                    Text(t("继续停留", "Dismiss"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 22)
                        .frame(height: 44)
                        .background(standbyGlassPill(highlighted: false, accent: .white))
                }
                .buttonStyle(StandbyPillButtonStyle())

                Button {
                    timerStore.startNextPhaseFromCompletion()
                } label: {
                    Text(
                        info.nextPhase == .focus
                            ? t("开始专注 (\(info.nextPhaseMinutes)m)", "Start Focus (\(info.nextPhaseMinutes)m)")
                            : t("开始休息 (\(info.nextPhaseMinutes)m)", "Start Break (\(info.nextPhaseMinutes)m)")
                    )
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .frame(height: 44)
                    .background(
                        Capsule()
                            .fill(nextColor)
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.26), lineWidth: 1))
                    )
                }
                .buttonStyle(StandbyPillButtonStyle())
            }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
    }
}

// MARK: - Tactile Pill Button Style

private struct StandbyPillButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.04 : (isHovering ? 0.06 : 0))
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.16), value: isHovering)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

// MARK: - Authentic 2-Stage Mechanical Split-Flap Digit

private struct SingleFlipFlap: View {
    let character: String
    let width: CGFloat
    let height: CGFloat
    let fontSize: CGFloat
    let accent: Color

    @State private var displayedChar: String
    @State private var previousChar: String
    @State private var topAngle: Double = 0
    @State private var bottomAngle: Double = 0
    @State private var isFlipping: Bool = false
    @State private var flipToken: Int = 0

    init(character: String, width: CGFloat, height: CGFloat, fontSize: CGFloat, accent: Color) {
        self.character = character
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.accent = accent
        _displayedChar = State(initialValue: character)
        _previousChar = State(initialValue: character)
    }

    private var cornerRadius: CGFloat {
        width >= 100 ? 22 : 18
    }

    var body: some View {
        ZStack {
            // 1. Static Top Half (New character)
            VStack(spacing: 0) {
                FlapHalfCard(
                    character: displayedChar,
                    isTop: true,
                    width: width,
                    height: height,
                    fontSize: fontSize,
                    cornerRadius: cornerRadius
                )
                Spacer(minLength: 0)
            }

            // 2. Static Bottom Half (Old character while flipping, else New)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                FlapHalfCard(
                    character: isFlipping ? previousChar : displayedChar,
                    isTop: false,
                    width: width,
                    height: height,
                    fontSize: fontSize,
                    cornerRadius: cornerRadius
                )
            }

            // 3. Falling Top Flap (Old character folding down 0 -> -90 deg)
            if isFlipping {
                VStack(spacing: 0) {
                    FlapHalfCard(
                        character: previousChar,
                        isTop: true,
                        width: width,
                        height: height,
                        fontSize: fontSize,
                        cornerRadius: cornerRadius
                    )
                    .overlay(
                        Color.black.opacity(min(0.6, (-topAngle / 90.0) * 0.6))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: cornerRadius,
                                    bottomLeadingRadius: 0,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: cornerRadius,
                                    style: .continuous
                                )
                            )
                    )
                    .rotation3DEffect(
                        .degrees(topAngle),
                        axis: (x: 1, y: 0, z: 0),
                        anchor: .bottom,
                        perspective: 0.44
                    )
                    Spacer(minLength: 0)
                }
            }

            // 4. Landing Bottom Flap (New character unfolding +90 -> 0 deg)
            if isFlipping && bottomAngle < 89.5 {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    FlapHalfCard(
                        character: displayedChar,
                        isTop: false,
                        width: width,
                        height: height,
                        fontSize: fontSize,
                        cornerRadius: cornerRadius
                    )
                    .overlay(
                        Color.black.opacity(min(0.45, (bottomAngle / 90.0) * 0.45))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 0,
                                    bottomLeadingRadius: cornerRadius,
                                    bottomTrailingRadius: cornerRadius,
                                    topTrailingRadius: 0,
                                    style: .continuous
                                )
                            )
                    )
                    .rotation3DEffect(
                        .degrees(bottomAngle),
                        axis: (x: 1, y: 0, z: 0),
                        anchor: .top,
                        perspective: 0.44
                    )
                }
            }

            // Outer specular border
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )

            // Center mechanical gap + side hinge pins
            ZStack {
                Rectangle()
                    .fill(Color.black.opacity(0.88))
                    .frame(height: 2.5)
                    .overlay(
                        Rectangle()
                            .fill(accent.opacity(0.16))
                            .frame(height: 0.5)
                            .offset(y: 1.5)
                    )

                HStack {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color(white: 0.24))
                        .frame(width: 4, height: 12)
                    Spacer()
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color(white: 0.24))
                        .frame(width: 4, height: 12)
                }
                .padding(.horizontal, 5)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
        .onChange(of: character) { oldValue, newValue in
            guard oldValue != newValue else { return }
            flipToken += 1
            let token = flipToken
            previousChar = oldValue
            displayedChar = newValue
            isFlipping = true
            topAngle = 0
            bottomAngle = 90

            withAnimation(.easeIn(duration: 0.16)) {
                topAngle = -90
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                guard flipToken == token else { return }
                withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                    bottomAngle = 0
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.44) {
                guard flipToken == token else { return }
                previousChar = displayedChar
                isFlipping = false
            }
        }
    }
}

private struct FlapHalfCard: View {
    let character: String
    let isTop: Bool
    let width: CGFloat
    let height: CGFloat
    let fontSize: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isTop
                            ? [Color(white: 0.135), Color(white: 0.095)]
                            : [Color(white: 0.082), Color(white: 0.058)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Text(character)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(isTop ? 0.96 : 0.92))
        }
        .frame(width: width, height: height)
        .frame(width: width, height: height / 2, alignment: isTop ? .top : .bottom)
        .clipped()
    }
}

// MARK: - VisionOS Smoked-Glass Custom Duration Popover

private struct StandbyDurationPopover: View {
    let title: String
    let isFocusPhase: Bool
    let maxMinutes: Int
    let accent: Color
    let language: ResolvedLanguage
    let onCancel: () -> Void
    let onCommit: (Int) -> Void

    @State private var hours: Int
    @State private var minutes: Int
    @State private var seconds: Int
    @State private var input: String
    @State private var invalid: Bool = false

    init(
        title: String,
        initialSeconds: Int,
        isFocusPhase: Bool,
        maxMinutes: Int,
        accent: Color,
        language: ResolvedLanguage,
        onCancel: @escaping () -> Void,
        onCommit: @escaping (Int) -> Void
    ) {
        self.title = title
        self.isFocusPhase = isFocusPhase
        self.maxMinutes = maxMinutes
        self.accent = accent
        self.language = language
        self.onCancel = onCancel
        self.onCommit = onCommit

        let parts = TimerStore.durationWheelComponents(forSeconds: initialSeconds)
        _hours = State(initialValue: parts.hours)
        _minutes = State(initialValue: parts.minutes)
        _seconds = State(initialValue: isFocusPhase ? parts.seconds : 0)
        _input = State(initialValue: TimerStore.durationInputText(forSeconds: initialSeconds))
    }

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    private func syncFieldFromWheels() {
        let raw = TimerStore.durationWheelTotalSeconds(hours: hours, minutes: minutes, seconds: seconds)
        let minSec = isFocusPhase ? 1 : 60
        let clamped = min(max(raw, minSec), maxMinutes * 60)
        let parts = TimerStore.durationWheelComponents(forSeconds: clamped)
        if parts.hours != hours { hours = parts.hours }
        if parts.minutes != minutes { minutes = parts.minutes }
        if parts.seconds != seconds { seconds = isFocusPhase ? parts.seconds : 0 }
        let text = TimerStore.durationInputText(forSeconds: clamped)
        if TimerStore.parseDurationInput(input) != clamped || input != text {
            input = text
        }
        invalid = false
    }

    private func syncWheelsFromField() {
        guard let parsed = TimerStore.parseDurationInput(input) else { return }
        let clamped = min(max(parsed, isFocusPhase ? 1 : 60), maxMinutes * 60)
        let parts = TimerStore.durationWheelComponents(forSeconds: clamped)
        if parts.hours != hours { hours = parts.hours }
        if parts.minutes != minutes { minutes = parts.minutes }
        let targetSec = isFocusPhase ? parts.seconds : 0
        if targetSec != seconds { seconds = targetSec }
    }

    private func commit() {
        guard let parsed = TimerStore.parseDurationInput(input) else {
            invalid = true
            return
        }
        let clamped = min(max(parsed, isFocusPhase ? 1 : 60), maxMinutes * 60)
        onCommit(clamped)
    }

    var body: some View {
        let quickOptions: [Int] = isFocusPhase
            ? [90 * 60, 120 * 60, 150 * 60, 180 * 60]
            : [5 * 60, 10 * 60, 15 * 60, 25 * 60]

        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            // Scroll-wheel duration picker (trackpad/mouse scroll, drag, or click)
            DurationWheelPicker(
                hours: $hours,
                minutes: $minutes,
                seconds: $seconds,
                hourRange: 0...(maxMinutes / 60),
                minuteRange: TimerStore.durationWheelMinuteRange,
                secondRange: isFocusPhase ? TimerStore.durationWheelSecondRange : 0...0,
                hourUnit: t("时", "hr"),
                minuteUnit: t("分", "min"),
                secondUnit: t("秒", "sec"),
                accent: accent
            )
            .environment(\.colorScheme, .dark)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                    )
            )
            .onChange(of: hours) { _, _ in
                syncFieldFromWheels()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            .onChange(of: minutes) { _, _ in
                syncFieldFromWheels()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            .onChange(of: seconds) { _, _ in
                syncFieldFromWheels()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }

            // Direct input field
            VStack(alignment: .leading, spacing: 6) {
                TextField("25 / 90 / 1h30m / 1:30", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(invalid ? Color(hex: "#F87171") : Color.white.opacity(0.16), lineWidth: 1)
                            )
                    )
                    .onSubmit { commit() }
                    .onChange(of: input) { _, _ in
                        invalid = false
                        syncWheelsFromField()
                    }

                if invalid {
                    Text(t("请输入有效时长，如 45、1h30m 或 1:30", "Enter a valid duration, e.g. 45, 1h30m, or 1:30"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(hex: "#F87171"))
                }
            }

            // Quick deep-work / mock-exam pills
            HStack(spacing: 8) {
                ForEach(quickOptions, id: \.self) { sec in
                    Button {
                        onCommit(sec)
                    } label: {
                        Text(TimerSettings.focusPresetLabel(seconds: sec))
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.08))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                            )
                    }
                    .buttonStyle(StandbyPillButtonStyle())
                }
            }

            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text(t("取消", "Cancel"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        )
                }
                .buttonStyle(StandbyPillButtonStyle())

                Button(action: commit) {
                    Text(t("应用", "Apply"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [accent.opacity(0.95), accent.opacity(0.75)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                        )
                }
                .buttonStyle(StandbyPillButtonStyle())
            }
        }
        .padding(22)
        .frame(width: 332)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color(red: 0.08, green: 0.085, blue: 0.11).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
        )
        .shadow(color: .black.opacity(0.72), radius: 34, y: 16)
    }
}

private struct StandbyBoardGridLayout: Layout {
    let cardSize: CGSize
    let colSpacing: CGFloat
    let rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        StandbyBoardLayout.boardSize(
            itemCount: subviews.count,
            cardSize: cardSize,
            colSpacing: colSpacing,
            rowSpacing: rowSpacing
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = StandbyBoardLayout.slotFrames(
            itemCount: subviews.count,
            cardSize: cardSize,
            colSpacing: colSpacing,
            rowSpacing: rowSpacing
        )
        for (index, subview) in subviews.enumerated() where index < frames.count {
            let rect = frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: rect.width, height: rect.height)
            )
        }
    }
}
