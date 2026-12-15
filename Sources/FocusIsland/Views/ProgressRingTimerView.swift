import SwiftUI
import AppKit
import TokenisleCore

struct ProgressRingTimerView: View {
    @ObservedObject var timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    var forceDark: Bool = false

    @State private var showTagPopover = false
    @State private var showDurationPopover = false
    @State private var newTagName = ""
    @State private var newTagColorHex = StudyTag.presetColorHexes[0]
    @State private var editingTag: StudyTag?
    /// Quick slot whose wheels popover is open (from its right-click menu).
    /// Dial drag in progress: the angle of the last sample and how many full turns have been
    /// wound up (-1 = dragged back past the start, above `maxTurnOffset` = past the end).
    @State private var dialLastAngle: Double?
    @State private var dialTurn = 0
    /// Where the knob is drawn while dragging, in turns: it follows the pointer smoothly (with a
    /// rubber band past either end) while the length itself snaps to 5-minute detents.
    @State private var dialLiveTurns: Double?

    private var isDark: Bool { forceDark || themeManager.effectiveIsDark }
    private var en: Bool { themeManager.isEnglish }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: themeManager.resolvedLanguage)
    }

    /// The focus length can be dialed / typed only while a focus block has not started.
    private var canDial: Bool {
        timerStore.mode == .pomodoro && timerStore.phase == .focus && !timerStore.hasActiveSession
    }

    /// How far the dial's grab band reaches beyond the 158pt ring on each side.
    private static let dialHitOutset: CGFloat = 14

    private func openDurationPopover() {
        showDurationPopover = true
    }

    /// Circular drag around the ring, read like a clock face: the knob follows the pointer, the
    /// length snaps to 5-minute detents with a trackpad tick on each, and crossing 12 o'clock
    /// winds an hour on or off (`TimerDialMath`). Releasing springs the knob onto its detent.
    private func dialGesture(diameter: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let center = diameter * 0.5
                let dx = Double(value.location.x - center)
                let dy = Double(value.location.y - center)
                // Too close to the center to have a direction.
                guard dx * dx + dy * dy > 16 else { return }
                var angle = atan2(dx, -dy) / (2 * Double.pi)
                if angle < 0 { angle += 1 }

                if let last = dialLastAngle {
                    if last > 0.75 && angle < 0.25 {
                        dialTurn = min(dialTurn + 1, TimerDialMath.maxTurnOffset + 1)
                    } else if last < 0.25 && angle > 0.75 {
                        dialTurn = max(dialTurn - 1, -1)
                    }
                } else {
                    // Pick up in the turn nearest the current length, so grabbing the knob at
                    // 60:00 (just short of 12 o'clock) does not drop it to the first hour's start.
                    let current = TimerDialMath.turns(forSeconds: timerStore.settings.effectiveFocusDurationSeconds)
                    dialTurn = min(max(Int((current - angle).rounded()), 0), TimerDialMath.maxTurnOffset)
                }
                dialLastAngle = angle

                let raw = Double(dialTurn) + angle
                dialLiveTurns = Self.rubberBanded(raw)

                let seconds = TimerDialMath.seconds(forTurns: raw)
                let previous = timerStore.settings.effectiveFocusDurationSeconds
                guard seconds != previous else { return }
                let performer = NSHapticFeedbackManager.defaultPerformer
                if seconds % TimerDialMath.secondsPerTurn == 0 || seconds == TimerDialMath.minSeconds {
                    performer.perform(.levelChange, performanceTime: .now)
                } else {
                    performer.perform(.alignment, performanceTime: .now)
                }
                // The digits roll up or down to the next detent instead of flickering.
                withAnimation(.snappy(duration: 0.28)) {
                    timerStore.setCustomFocusDuration(seconds: seconds)
                }
            }
            .onEnded { _ in
                dialLastAngle = nil
                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                    dialLiveTurns = nil
                }
            }
    }

    /// Past either end of the dial the knob still moves, but less and less (like a scroll view
    /// pulled past its edge), and springs back on release.
    private static func rubberBanded(_ turns: Double) -> Double {
        let low = TimerDialMath.turns(forSeconds: TimerDialMath.minSeconds)
        let high = TimerDialMath.turns(forSeconds: TimerDialMath.maxSeconds)
        func band(_ distance: Double) -> Double {
            let limit = 0.06
            return (1 - 1 / (distance * 0.55 / limit + 1)) * limit
        }
        if turns < low { return low - band(low - turns) }
        if turns > high { return high + band(turns - high) }
        return turns
    }

    private var durationPopover: some View {
        FocusDurationEditor(
            title: t("自定义专注时长", "Custom Focus Duration"),
            seconds: timerStore.settings.effectiveFocusDurationSeconds,
            accent: themeManager.activePalette.accent.color,
            language: themeManager.resolvedLanguage
        ) { seconds in
            withAnimation(FocusPresetRow.lengthChange) {
                timerStore.setCustomFocusDuration(seconds: seconds)
            }
            showDurationPopover = false
        }
    }

    var body: some View {
        let palette = themeManager.activePalette
        let fraction = timerStore.completedFraction
        let ringSize: CGFloat = 158
        let lineWidth: CGFloat = 9
        // Progress, bloom and glow follow the selected study tag's color.
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
        let focusSeconds = timerStore.settings.effectiveFocusDurationSeconds
        // The knob's position in turns: the pointer while dragging, otherwise the dialed length.
        let dialTurns = dialLiveTurns ?? TimerDialMath.turns(forSeconds: focusSeconds)
        let isDialing = dialLastAngle != nil
        let dialDiameter = ringSize + Self.dialHitOutset * 2

        VStack(spacing: 10) {
            ZStack {
                // 1. Subtle ambient bloom in the tag color behind the active ring
                if timerStore.isRunning {
                    Circle()
                        .stroke(tagColor.opacity(0.22 * palette.glowIntensity), lineWidth: lineWidth + 8)
                        .frame(width: ringSize, height: ringSize)
                        .blur(radius: 8)
                }

                // 2. Uncompleted base track (muted gray)
                Circle()
                    .stroke(
                        (isDark ? Color.white : Color.black).opacity(isDark ? 0.13 : 0.09),
                        lineWidth: lineWidth
                    )
                    .frame(width: ringSize, height: ringSize)

                // 3. Subtle quarter ticks (0%, 25%, 50%, 75%) to make stage progress effortless to read
                ForEach(0..<4, id: \.self) { idx in
                    Rectangle()
                        .fill((isDark ? Color.white : Color.black).opacity(0.22))
                        .frame(width: 1.5, height: 5)
                        .offset(y: -(ringSize / 2 + 8))
                        .rotationEffect(.degrees(Double(idx) * 90))
                }

                // 4. Exact completed % arc in a luminous gradient of the tag color
                if fraction > 0.002 {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    tagColor,
                                    tagColor.opacity(0.75),
                                    tagColor
                                ]),
                                center: .center,
                                startAngle: .degrees(-90),
                                endAngle: .degrees(-90 + 360 * fraction)
                            ),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .frame(width: ringSize, height: ringSize)
                        .rotationEffect(.degrees(-90))
                        .shadow(color: tagColor.opacity(0.55 * palette.glowIntensity), radius: 6)
                        .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)

                    // 5. Glowing leading-edge dot at exact progress tip
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .shadow(color: tagColor, radius: 5)
                        .offset(y: -(ringSize / 2))
                        .rotationEffect(.degrees(360 * fraction))
                        .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                }

                // 5b. Idle focus block: the ring is a dial. A faint arc shows the dialed length, the
                // knob on the perimeter is the handle, and the whole band around the ring drags.
                if canDial {
                    // Past the first hour, the hours already wound show as a faint full ring.
                    if dialTurns > 1.0001 {
                        Circle()
                            .stroke(tagColor.opacity(0.16), lineWidth: lineWidth)
                            .frame(width: ringSize, height: ringSize)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }

                    DialArcShape(turns: dialTurns)
                        .stroke(tagColor.opacity(isDialing ? 0.5 : 0.36), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .frame(width: ringSize, height: ringSize)
                        .animation(.easeOut(duration: 0.2), value: isDialing)
                        // A new length from a chip, the popover or the menu glides around the
                        // ring; while dragging, the arc follows the pointer as it is.
                        .animation(isDialing ? nil : FocusPresetRow.lengthChange, value: focusSeconds)
                        .allowsHitTesting(false)

                    // Five-minute detents, like a watch face, shown while dragging.
                    ForEach(0..<12, id: \.self) { idx in
                        Capsule()
                            .fill((isDark ? Color.white : Color.black).opacity(idx % 3 == 0 ? 0.55 : 0.32))
                            .frame(width: idx % 3 == 0 ? 2 : 1.5, height: idx % 3 == 0 ? 6 : 4)
                            .offset(y: -(ringSize / 2 - lineWidth / 2 - 8))
                            .rotationEffect(.degrees(Double(idx) * 30))
                            .opacity(isDialing ? 1 : 0)
                            .scaleEffect(isDialing ? 1 : 0.96)
                            .animation(.easeOut(duration: isDialing ? 0.18 : 0.35), value: isDialing)
                            .allowsHitTesting(false)
                    }

                    Circle()
                        .fill(Color.white)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(tagColor, lineWidth: 3.5))
                        .shadow(color: tagColor.opacity((isDialing ? 0.85 : 0.6) * palette.glowIntensity), radius: isDialing ? 8 : 5)
                        .shadow(color: Color.black.opacity(0.25), radius: 1.5, y: 1)
                        .scaleEffect(isDialing ? 1.12 : 1.0)
                        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: isDialing)
                        .offset(y: -(ringSize / 2))
                        // Turns, not an angle within the turn: going from 59 to 60 to 65 minutes
                        // moves the knob a few degrees instead of spinning it back around.
                        .rotationEffect(.degrees(360 * dialTurns))
                        .animation(isDialing ? nil : FocusPresetRow.lengthChange, value: focusSeconds)
                        .allowsHitTesting(false)

                    // Grab band: a ring-shaped hit area, so the time and the tag pill in the
                    // middle keep their own clicks. The negative padding keeps the layout at 158pt.
                    Color.clear
                        .frame(width: dialDiameter, height: dialDiameter)
                        .contentShape(DialRingHitShape(bandWidth: Self.dialHitOutset * 2), eoFill: true)
                        .gesture(dialGesture(diameter: dialDiameter))
                        .padding(-Self.dialHitOutset)
                        .help(t("拖动圆环调整专注时长：一圈 60 分钟、每 5 分钟一格，多转一圈 +1 小时。点时间可精确输入。", "Drag around the ring to set the focus length: one turn is 60 min in 5-minute steps, each extra turn adds an hour. Click the time for an exact length."))
                        .accessibilityElement()
                        .accessibilityLabel(t("专注时长旋钮", "Focus length dial"))
                        .accessibilityValue(timerStore.formattedTime)
                        .accessibilityAdjustableAction { direction in
                            let step = focusSeconds < 300 ? 30 : 60
                            switch direction {
                            case .increment: timerStore.setCustomFocusDuration(seconds: focusSeconds + step)
                            case .decrement: timerStore.setCustomFocusDuration(seconds: focusSeconds - step)
                            @unknown default: break
                            }
                        }
                }

                // 6. Centerpiece: Phase pill + Giant 38pt Time + Customizable Tag Pill
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(timerStore.isRunning ? tagColor : (isDark ? Color.white.opacity(0.45) : Color.secondary.opacity(0.6)))
                            .frame(width: 5, height: 5)
                        Text(timerStore.mode == .pomodoro
                             ? timerStore.phase.displayName(language: themeManager.resolvedLanguage)
                             : TimerMode.stopwatch.displayName(language: themeManager.resolvedLanguage))
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(isDark ? Color.white.opacity(0.70) : .secondary)
                    }

                    Text(timerStore.formattedTime)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isDark ? .white : Color(hex: "#0F172A"))
                        .contentTransition(.numericText(value: Double(focusSeconds)))
                        .animation(isDialing ? .snappy(duration: 0.28) : FocusPresetRow.lengthChange, value: focusSeconds)
                        // Idle: click the time to type a length (1.5, 1:30, 90s).
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if canDial { openDurationPopover() }
                        }
                        .allowsHitTesting(canDial)
                        .help(canDial ? t("点击输入自定义时长", "Click to type a custom duration") : "")
                        .accessibilityAddTraits(canDial ? .isButton : [])
                        .popover(isPresented: $showDurationPopover, arrowEdge: .bottom) {
                            durationPopover
                        }

                    // Inline customizable Tag Pill
                    Button {
                        showTagPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tagColor)
                                .frame(width: 6, height: 6)
                            Text(timerStore.currentTag?.name ?? t("学习", "Study"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(isDark ? Color.white.opacity(0.88) : .primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(isDark ? Color.white.opacity(0.60) : .secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill((isDark ? Color.white : Color.black).opacity(isDark ? 0.14 : 0.08))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(t("切换或管理学习标签", "Switch or manage study tags"))
                    .accessibilityLabel(t("学习标签：\(timerStore.currentTag?.name ?? "学习")", "Study tag: \(timerStore.currentTag?.name ?? "Study")"))
                    .popover(isPresented: $showTagPopover, arrowEdge: .bottom) {
                        TagManagerPopover(
                            timerStore: timerStore,
                            isEnglish: en,
                            language: themeManager.resolvedLanguage,
                            newTagName: $newTagName,
                            newTagColorHex: $newTagColorHex,
                            editingTag: $editingTag
                        )
                    }
                }
            }
            .padding(.top, 4)
            // The grab band goes away when a block starts (e.g. ⌃⌥P mid-drag) and its drag never
            // ends: drop the drag state, or the knob stayed enlarged at the old pointer angle and the
            // next drag continued from that stale turn.
            .onChange(of: canDial) { _, dialable in
                guard !dialable, dialLastAngle != nil || dialLiveTurns != nil else { return }
                dialLastAngle = nil
                dialLiveTurns = nil
            }

            // Quick duration selector when Pomodoro is idle/reset
            if canDial {
                HStack(spacing: 6) {
                    FocusPresetRow(
                        timerStore: timerStore,
                        style: .dashboard,
                        accent: palette.accent.color,
                        isDark: isDark,
                        language: themeManager.resolvedLanguage
                    )

                    // Opens the same duration popover as clicking the time (anchored to the time).
                    Button {
                        if showDurationPopover {
                            showDurationPopover = false
                        } else {
                            openDurationPopover()
                        }
                    } label: {
                        Text(t("自定义", "Custom"))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill((isDark ? Color.white : Color.black).opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help(t("输入自定义时长，如 1.5 或 1:30", "Type a custom duration, e.g. 1.5 or 1:30"))
                }
            }
        }
    }
}

/// Ring-shaped hit area of the focus-length dial: the outer ellipse minus the inner one
/// (filled with the even-odd rule), so the middle of the ring stays clickable.
private struct DialRingHitShape: Shape {
    var bandWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        path.addEllipse(in: rect.insetBy(dx: bandWidth, dy: bandWidth))
        return path
    }
}

private struct TagManagerPopover: View {
    @ObservedObject var timerStore: TimerStore
    var isEnglish: Bool
    /// All seven UI languages (was zh/en only: Traditional Chinese showed Simplified text here).
    var language: ResolvedLanguage
    @Binding var newTagName: String
    @Binding var newTagColorHex: String
    @Binding var editingTag: StudyTag?
    @State private var editName = ""
    @Environment(\.dismiss) private var dismiss

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("学习标签", "Study Tags"))
                .font(.system(size: 12, weight: .semibold))

            VStack(spacing: 4) {
                ForEach(timerStore.tags) { tag in
                    if editingTag?.id == tag.id {
                        HStack(spacing: 6) {
                            TextField(t("标签名", "Tag name"), text: $editName)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                                .onSubmit {
                                    timerStore.renameTag(id: tag.id, name: editName)
                                    editingTag = nil
                                }
                            Button(t("保存", "Save")) {
                                timerStore.renameTag(id: tag.id, name: editName)
                                editingTag = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Button {
                                timerStore.selectTag(id: tag.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(hex: tag.colorHex))
                                        .frame(width: 8, height: 8)
                                    Text(tag.name)
                                        .font(.system(size: 12))
                                    Spacer()
                                    if timerStore.currentTag?.id == tag.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.blue)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                editName = tag.name
                                editingTag = tag
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(t("重命名标签", "Rename tag"))
                            .accessibilityLabel(t("重命名标签 \(tag.name)", "Rename tag \(tag.name)"))

                            if timerStore.tags.count > 1 {
                                Button {
                                    timerStore.deleteTag(id: tag.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(t("删除标签", "Delete tag"))
                                .accessibilityLabel(t("删除标签 \(tag.name)", "Delete tag \(tag.name)"))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(t("新建标签", "New Tag"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 5) {
                    ForEach(StudyTag.presetColorHexes, id: \.self) { hex in
                        let colorName = StudyTag.presetColorName(for: hex, language: language)
                        let selected = (newTagColorHex == hex)
                        Button {
                            newTagColorHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(.white, lineWidth: selected ? 1.8 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(colorName)
                        .accessibilityLabel(colorName)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                HStack(spacing: 6) {
                    TextField(t("输入新标签...", "New tag name"), text: $newTagName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 132)
                        .onSubmit {
                            if !newTagName.trimmingCharacters(in: .whitespaces).isEmpty,
                               timerStore.addTag(name: newTagName, colorHex: newTagColorHex) != nil {
                                newTagName = ""
                            }
                        }
                    Button(t("添加", "Add")) {
                        if timerStore.addTag(name: newTagName, colorHex: newTagColorHex) != nil {
                            newTagName = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newTagName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(12)
        .frame(width: 224)
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// The dialed part of the ring for a knob position in turns. Animating `turns` (rather than a
/// trim fraction) keeps the arc's end on the knob through the release spring.
private struct DialArcShape: Shape {
    var turns: Double

    var animatableData: Double {
        get { turns }
        set { turns = newValue }
    }

    func path(in rect: CGRect) -> Path {
        // Pulled past three hours (rubber band), the ring stays full under the knob.
        let capped = min(turns, TimerDialMath.turns(forSeconds: TimerDialMath.maxSeconds))
        let fraction = max(TimerDialMath.normalizedAngle(forTurns: capped), 0.004)
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * fraction),
            clockwise: false
        )
        return path
    }
}
