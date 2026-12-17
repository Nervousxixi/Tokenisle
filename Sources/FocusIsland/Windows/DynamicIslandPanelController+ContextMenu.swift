import AppKit
import TokenisleCore

// MARK: - Context Menu

extension DynamicIslandPanelController {
    func showContextMenu(at point: CGPoint? = nil) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String?, enabled: Bool = true, checked: Bool = false, to target: NSMenu? = nil, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(runMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            item.isEnabled = enabled
            item.state = checked ? .on : .off
            if let symbol {
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
            (target ?? menu).addItem(item)
        }

        let lang = themeManager.resolvedLanguage
        func t(_ zh: String, _ english: String) -> String { L10n.t(zh, english, language: lang) }

        if themeManager.surfaces.showTimerModule {
            let action = timerStore.primaryAction
            add(action.title(language: lang), action.systemImage) { [weak self] in
                self?.timerStore.togglePlayPause()
            }
            add(timerStore.mode == .pomodoro ? t("跳到下一阶段", "Skip to Next Phase") : t("完成并记录本段", "Finish & Log Session"), "forward.end.fill") { [weak self] in
                self?.timerStore.skipPhase()
            }
            add(t("重置", "Reset"), "arrow.counterclockwise", enabled: timerStore.hasActiveSession) { [weak self] in
                self?.timerStore.reset()
            }
            if timerStore.mode == .pomodoro {
                let lengths = NSMenu()
                // Without this AppKit re-enables every item that has a target, and the lengths
                // stayed clickable while a session was running.
                lengths.autoenablesItems = false
                let canChange = !timerStore.hasActiveSession
                let current = timerStore.settings.effectiveFocusDurationSeconds
                for seconds in timerStore.settings.focusPresetSeconds {
                    let title = TimerSettings.focusLengthMenuTitle(seconds: seconds, language: themeManager.resolvedLanguage)
                    add(title, nil, enabled: canChange, checked: current == seconds, to: lengths) { [weak self] in
                        self?.timerStore.setCustomFocusDuration(seconds: seconds)
                    }
                }
                let parent = NSMenuItem(title: t("专注时长", "Focus Duration"), action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
                parent.submenu = lengths
                menu.addItem(parent)
            }
            menu.addItem(.separator())
        }
        if themeManager.surfaces.showUsageModule {
            add(t("刷新 AI 用量", "Refresh AI Usage"), "arrow.clockwise") { [weak self] in
                guard let self else { return }
                Task { await self.usageCoordinator.refreshAll() }
            }
        }
        add(t("打开完整面板", "Open Full Dashboard"), "rectangle.expand.vertical") { [weak self] in self?.expand() }
        add(themeManager.surfaces.showTimerModule ? t("全屏沉浸专注模式", "Full-Screen Focus Mode") : t("全屏 AI 用量看板", "Full-Screen AI Quota Board"), "arrow.up.left.and.arrow.down.right") { [weak self] in
            self?.onToggleFullScreenFocus()
        }
        if themeManager.surfaces.showTimerModule {
            add(t("学习历史记录…", "Study History…"), "chart.bar.xaxis") { [weak self] in self?.onOpenHistory() }
        }
        menu.addItem(.separator())
        add(t("设置…", "Settings…"), "gearshape") { [weak self] in self?.onOpenSettings() }
        add(t("退出 Tokenisle", "Quit Tokenisle"), nil) { NSApp.terminate(nil) }

        menu.popUp(positioning: nil, at: point ?? NSEvent.mouseLocation, in: nil)
        lastMenuClosedAt = Date()
    }

    @objc private func runMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }
}
