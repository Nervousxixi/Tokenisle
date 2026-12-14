import SwiftUI
import Combine
import TokenisleCore

// MARK: - 3. Timer

/// Shows `timerStore.settings` only. The store is not observed as a whole, because it publishes
/// `elapsedSeconds` four times a second while a timer runs; a local copy follows `$settings`.
struct TimerSettingsPage: View, SettingsPageSupport {
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager

    @State private var settings: TimerSettings

    init(timerStore: TimerStore, themeManager: ThemeManager) {
        self.timerStore = timerStore
        self.themeManager = themeManager
        _settings = State(initialValue: timerStore.settings)
    }

    /// Writes through `updateSettings` so a change is saved the moment it is made.
    private func timerSetting<Value>(_ keyPath: WritableKeyPath<TimerSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                var copy = timerStore.settings
                copy[keyPath: keyPath] = newValue
                // Shown at once; `$settings` below then brings whatever the store actually kept.
                settings = copy
                timerStore.updateSettings(copy)
            }
        )
    }

    /// Every duration field is this wide, so the fields line up down the section.
    private static let fieldWidth: CGFloat = 38
    /// The unit is written once per row, in a column of its own after the fields.
    private func unitLabel(_ unit: String) -> some View {
        Text(unit)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(width: 30, alignment: .leading)
    }

    private func rowTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(Color.primary)
    }

    private func durationRow(
        title: String,
        value: Int,
        range: ClosedRange<Int>,
        unit: String,
        onCommit: @escaping (Int) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            rowTitle(title)
            Spacer(minLength: 8)
            DurationField(
                value: value,
                fieldWidth: Self.fieldWidth,
                format: { "\($0)" },
                parse: { text in
                    Int(text.filter(\.isNumber)).map { min(max($0, range.lowerBound), range.upperBound) }
                },
                onCommit: onCommit
            )
            unitLabel(unit)
        }
        .padding(.vertical, 6)
    }

    /// The focus length is held in seconds, so it also takes decimal minutes (`1.5`), `M:SS`
    /// (`1:30`), seconds (`90s`) and `1h40m`; it always shows as minutes (`100`, `1:30`).
    private func focusDurationRow(title: String, unit: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            rowTitle(title)
            Spacer(minLength: 8)
            DurationField(
                value: settings.effectiveFocusDurationSeconds,
                fieldWidth: Self.fieldWidth,
                format: { TimerStore.minutesFieldText(forSeconds: $0) },
                parse: { TimerStore.parseDurationInput($0) },
                onCommit: { seconds in
                    withAnimation(FocusPresetRow.lengthChange) { timerStore.setCustomFocusDuration(seconds: seconds) }
                }
            )
            unitLabel(unit)
        }
        .padding(.vertical, 6)
    }

    /// The quick lengths under the timer, each typed like the focus length and shown in minutes.
    /// Also changeable by right-clicking a chip under the timer.
    private func focusPresetsRow(title: String, unit: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            rowTitle(title)
            Spacer(minLength: 8)
            if settings.focusPresetSeconds != TimerSettings.defaultFocusPresetSeconds {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { timerStore.resetFocusPresets() }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help(t("恢复默认（25 / 45 / 60 / 100 分钟）", "Restore defaults (25 / 45 / 60 / 100 min)"))
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            HStack(spacing: 6) {
                ForEach(Array(settings.focusPresetSeconds.enumerated()), id: \.element) { index, seconds in
                    DurationField(
                        value: seconds,
                        fieldWidth: Self.fieldWidth,
                        format: { TimerStore.minutesFieldText(forSeconds: $0) },
                        parse: { TimerStore.parseDurationInput($0) },
                        onCommit: { timerStore.setFocusPreset(at: index, seconds: $0) }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            unitLabel(unit)
        }
        .padding(.vertical, 6)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: settings.focusPresetSeconds)
    }

    var body: some View {
        let timerOn = themeManager.surfaces.showTimerModule
        let unit = t("分钟", "min")
        return Form {
            if !timerOn {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.slash")
                            .foregroundStyle(.secondary)
                        Text(t("学习计时器当前已关闭，以下设置在开启后生效。", "Study Timer is off. Turn it on to use these settings."))
                            .font(.system(size: 12))
                        Spacer()
                        Button(t("开启", "Turn On")) {
                            themeManager.surfaces.showTimerModule = true
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 0) {
                    focusDurationRow(title: t("专注", "Focus"), unit: unit)
                    Divider()
                    focusPresetsRow(title: t("快捷时长", "Quick Lengths"), unit: unit)
                    Divider()
                    durationRow(
                        title: t("短休息", "Short Break"),
                        value: settings.shortBreakMinutes,
                        range: 1...60,
                        unit: unit
                    ) { timerSetting(\.shortBreakMinutes).wrappedValue = $0 }
                    Divider()
                    durationRow(
                        title: t("长休息", "Long Break"),
                        value: settings.longBreakMinutes,
                        range: 1...90,
                        unit: unit
                    ) { timerSetting(\.longBreakMinutes).wrappedValue = $0 }
                    Divider()
                    durationRow(
                        title: t("正计时一圈", "Stopwatch Cycle"),
                        value: settings.stopwatchCycleMinutes,
                        range: 5...240,
                        unit: unit
                    ) { timerSetting(\.stopwatchCycleMinutes).wrappedValue = $0 }
                }
            } header: {
                Text(t("时长", "Durations"))
            } footer: {
                footnote(t(
                    "所有时长都以分钟显示。专注和快捷时长可填分钟 (25、1.5)、分:秒 (1:30) 或 1h30m，1 秒 – 5 小时。快捷时长最多 5 个且不重复；在计时器底下可拖曳排序、往上或往下拖出移除、按 ＋ 新增、右键修改。计时进行中修改时长将在下一段生效，当前这段仍按原时长走完。",
                    "Every length shows in minutes. Focus and quick lengths take minutes (25, 1.5), M:SS (1:30) or 1h30m, 1 sec – 5 hr. Up to 5 quick lengths, no repeats; under the timer, drag them to reorder, drag one up or down to remove it, click ＋ to add, right-click to change. Duration changes take effect on the next session; an active phase finishes at its original length."
                ))
            }
            .disabled(!timerOn)

            Section(t("提醒", "Sounds & Notifications")) {
                Toggle(t("计时结束播放提示音", "Play Sound When a Phase Ends"), isOn: timerSetting(\.soundEnabled))
                Toggle(
                    t("计时结束发送系统通知（专注岛弹卡片时不重复发）", "Send System Notification (Skipped When Card Shows)"),
                    isOn: timerSetting(\.notificationsEnabled)
                )
            }
            .disabled(!timerOn)

            Section {
                Toggle(t("专注计时时自动常亮", "Keep Display Awake During Focus"), isOn: timerSetting(\.keepAwakeDuringFocus))
            } footer: {
                footnote(t(
                    "专注计时进行时屏幕不会自动熄灭；暂停、结束或进入休息后恢复正常。岛卡片上的咖啡杯可以随时手动开关常亮。",
                    "While a focus session runs, the display won't go to sleep on its own; that stops when you pause, finish or take a break. The coffee cup on the island card turns this on or off by hand at any time."
                ))
            }
            .disabled(!timerOn)
        }
        .formStyle(.grouped)
        .onReceive(timerStore.$settings.removeDuplicates()) { latest in
            if settings != latest {
                settings = latest
            }
        }
    }
}

/// A small numeric field with a unit. `format` turns the stored value into the text shown and
/// `parse` reads what was typed back into a (clamped) value, or nil when it is not one — the
/// field then goes back to the stored value.
private struct DurationField: View {
    let value: Int
    let fieldWidth: CGFloat
    let format: (Int) -> String
    let parse: (String) -> Int?
    let onCommit: (Int) -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        value: Int,
        fieldWidth: CGFloat = 38,
        format: @escaping (Int) -> String,
        parse: @escaping (String) -> Int?,
        onCommit: @escaping (Int) -> Void
    ) {
        self.value = value
        self.fieldWidth = fieldWidth
        self.format = format
        self.parse = parse
        self.onCommit = onCommit
        _text = State(initialValue: format(value))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            TextField("", text: $text)
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: fieldWidth)
                .focused($isFocused)
                .onSubmit { commit() }
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit() }
                }
                .onChange(of: value) { _, newValue in
                    if !isFocused { text = format(newValue) }
                }
                .onAppear { text = format(value) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.accentColor : Color.primary.opacity(0.18),
                    lineWidth: isFocused ? 1.5 : 0.75
                )
        )
        // The focus ring eases in, like a system text field.
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    private func commit() {
        guard let parsed = parse(text) else {
            text = format(value)
            return
        }
        text = format(parsed)
        // Leaving the field without a change commits nothing.
        if parsed != value { onCommit(parsed) }
    }
}
