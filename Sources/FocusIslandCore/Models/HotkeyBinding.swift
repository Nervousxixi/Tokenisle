import Foundation
import Combine

public enum HotkeyAction: String, CaseIterable, Sendable {
    case toggleTimer
    case toggleIsland
    case toggleStandby
}

/// Which shortcut button in Settings is recording. A recording button swallows every key press in
/// the app, so at most one may record, and none once global shortcuts are turned off (the row is
/// disabled then and its button could no longer be clicked to cancel).
public struct HotkeyRecorderState: Equatable, Sendable {
    public private(set) var active: HotkeyAction?

    public init(active: HotkeyAction? = nil) {
        self.active = active
    }

    public func isRecording(_ action: HotkeyAction) -> Bool {
        active == action
    }

    /// A click on a recorder button: starts it (taking over from the other one) or, if it is
    /// already recording, cancels it.
    public mutating func toggle(_ action: HotkeyAction) {
        active = (active == action) ? nil : action
    }

    /// Ends `action`'s recording; leaves the other button alone.
    public mutating func stop(_ action: HotkeyAction) {
        if active == action { active = nil }
    }

    public mutating func stopAll() {
        active = nil
    }

    /// Called when "Enable Global Shortcuts" changes.
    public mutating func sync(globalShortcutsEnabled: Bool) {
        if !globalShortcutsEnabled { active = nil }
    }
}

/// Why a shortcut shown in Settings is not actually working.
public enum HotkeyProblem: Equatable, Sendable {
    /// The system or another app already owns this key combination.
    case unavailable
    /// Same combination as the other Tokenisle shortcut.
    case duplicate

    public func text(language: ResolvedLanguage) -> String {
        switch self {
        case .unavailable:
            return L10n.t("此组合已被系统或其他 App 占用，未生效", "Taken by macOS or another app — not active", language: language)
        case .duplicate:
            return L10n.t("与另一个快捷键相同，未生效", "Same as the other shortcut — not active", language: language)
        }
    }

    public func text(english: Bool) -> String {
        text(language: english ? .english : .zhHans)
    }
}

/// Result of the last hotkey registration, for Settings to show.
@MainActor
public final class HotkeyRegistrationStatus: ObservableObject {
    @Published public private(set) var problems: [HotkeyAction: HotkeyProblem] = [:]

    public init() {}

    public func update(_ problems: [HotkeyAction: HotkeyProblem]) {
        if self.problems != problems { self.problems = problems }
    }
}

/// Snapshot of the fields that actually affect Carbon hotkey registration, so unrelated
/// `SurfaceSettings` edits (language, platform order, idle hide…) do not unregister and re-register.
public struct HotkeyConfigSignature: Equatable, Sendable {
    public let enabled: Bool
    public let timerModuleEnabled: Bool
    public let islandEnabled: Bool
    public let toggleTimer: HotkeyBinding
    public let toggleIsland: HotkeyBinding
    public let toggleStandby: HotkeyBinding

    public init(
        enabled: Bool,
        timerModuleEnabled: Bool = true,
        islandEnabled: Bool = true,
        toggleTimer: HotkeyBinding,
        toggleIsland: HotkeyBinding,
        toggleStandby: HotkeyBinding = .defaultToggleStandby
    ) {
        self.enabled = enabled
        self.timerModuleEnabled = timerModuleEnabled
        self.islandEnabled = islandEnabled
        self.toggleTimer = toggleTimer
        self.toggleIsland = toggleIsland
        self.toggleStandby = toggleStandby
    }
}

/// A system-wide shortcut: a virtual key code plus Carbon modifier bits.
public struct HotkeyBinding: Codable, Equatable, Sendable {
    public var keyCode: Int
    public var modifiers: Int

    public static let commandBit = 256
    public static let shiftBit = 512
    public static let optionBit = 2048
    public static let controlBit = 4096

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaultToggleTimer = HotkeyBinding(keyCode: 35, modifiers: controlBit | optionBit)
    public static let defaultToggleIsland = HotkeyBinding(keyCode: 37, modifiers: controlBit | optionBit)
    public static let defaultToggleStandby = HotkeyBinding(keyCode: 3, modifiers: controlBit | optionBit)

    /// A bare key or Shift + key would hijack ordinary typing in every app.
    public var isUsable: Bool {
        modifiers & (Self.commandBit | Self.optionBit | Self.controlBit) != 0 && Self.keyNames[keyCode] != nil
    }

    public var displayString: String {
        var text = ""
        if modifiers & Self.controlBit != 0 { text += "⌃" }
        if modifiers & Self.optionBit != 0 { text += "⌥" }
        if modifiers & Self.shiftBit != 0 { text += "⇧" }
        if modifiers & Self.commandBit != 0 { text += "⌘" }
        return text + (Self.keyNames[keyCode] ?? "?")
    }

    public static func recorderPrompt(rejected: Bool, english: Bool) -> String {
        rejected
            ? L10n.t("需要 ⌃ / ⌥ / ⌘", "Needs ⌃ / ⌥ / ⌘", english: english)
            : L10n.t("按下新快捷键…", "Press shortcut…", english: english)
    }

    /// What gets registered for the current settings. Unregisters disabled modules/surfaces, and
    /// when both active shortcuts are the same key, reports the second as a duplicate.
    public static func registrationPlan(
        enabled: Bool,
        timerModuleEnabled: Bool = true,
        islandEnabled: Bool = true,
        toggleTimer: HotkeyBinding,
        toggleIsland: HotkeyBinding,
        toggleStandby: HotkeyBinding? = nil
    ) -> (register: [(HotkeyAction, HotkeyBinding)], duplicates: Set<HotkeyAction>) {
        guard enabled else { return ([], []) }
        var register: [(HotkeyAction, HotkeyBinding)] = []
        var duplicates: Set<HotkeyAction> = []
        if timerModuleEnabled {
            register.append((.toggleTimer, toggleTimer))
        }
        if islandEnabled {
            if register.contains(where: { $0.1 == toggleIsland }) {
                duplicates.insert(.toggleIsland)
            } else {
                register.append((.toggleIsland, toggleIsland))
            }
        }
        if timerModuleEnabled, let standby = toggleStandby {
            if register.contains(where: { $0.1 == standby }) {
                duplicates.insert(.toggleStandby)
            } else {
                register.append((.toggleStandby, standby))
            }
        }
        return (register, duplicates)
    }

    public static let keyNames: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`", 49: "Space", 36: "↩", 48: "⇥",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
}
