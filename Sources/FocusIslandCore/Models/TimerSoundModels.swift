import Foundation

/// Built-in synthesized focus tones (generated in pure Swift PCM WAV, zero external assets).
public enum BuiltInFocusTone: String, CaseIterable, Codable, Hashable, Sendable {
    case zenBowl
    case windChime
    case warmMarimba
    case crystalBell
    case softDroplet
    case gentlePulse

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .zenBowl:
            return L10n.t("禅意颂钵", "Zen Bowl", language: language)
        case .windChime:
            return L10n.t("风铃双音", "Wind Chime", language: language)
        case .warmMarimba:
            return L10n.t("温暖木琴", "Warm Marimba", language: language)
        case .crystalBell:
            return L10n.t("清脆铜铃", "Crystal Bell", language: language)
        case .softDroplet:
            return L10n.t("柔和水滴", "Soft Droplet", language: language)
        case .gentlePulse:
            return L10n.t("轻盈电音", "Gentle Pulse", language: language)
        }
    }
}

/// Standard macOS alert sounds in `/System/Library/Sounds/`.
public enum SystemSoundPreset: String, CaseIterable, Codable, Hashable, Sendable {
    case glass = "Glass"
    case hero = "Hero"
    case submarine = "Submarine"
    case ping = "Ping"
    case purr = "Purr"
    case pop = "Pop"
    case tink = "Tink"
    case blow = "Blow"
    case bottle = "Bottle"
    case funk = "Funk"
    case sosumi = "Sosumi"
    case basso = "Basso"
    case frog = "Frog"
    case morse = "Morse"

    public var displayName: String { rawValue }
}

/// User-selectable notification sound for timer phase completion.
public enum TimerSoundChoice: Equatable, Hashable, Codable, Sendable {
    case focusTone(BuiltInFocusTone)
    case system(String)
    case custom(String)

    public static let defaultFocusEnd: TimerSoundChoice = .focusTone(.zenBowl)
    public static let defaultBreakEnd: TimerSoundChoice = .focusTone(.windChime)

    public var storageID: String {
        switch self {
        case .focusTone(let tone): return "tone:\(tone.rawValue)"
        case .system(let name): return "system:\(name)"
        case .custom(let fileName): return "custom:\(fileName)"
        }
    }

    public init?(storageID: String) {
        if storageID.hasPrefix("tone:") {
            let raw = String(storageID.dropFirst(5))
            guard let tone = BuiltInFocusTone(rawValue: raw) else { return nil }
            self = .focusTone(tone)
        } else if storageID.hasPrefix("system:") {
            let name = String(storageID.dropFirst(7))
            guard !name.isEmpty else { return nil }
            self = .system(name)
        } else if storageID.hasPrefix("custom:") {
            let fileName = String(storageID.dropFirst(7))
            guard !fileName.isEmpty else { return nil }
            self = .custom(fileName)
        } else {
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = Self.init(storageID: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown TimerSoundChoice storageID: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageID)
    }

    public var customFileName: String? {
        if case .custom(let fileName) = self { return fileName }
        return nil
    }

    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .focusTone(let tone):
            return tone.displayName(language: language)
        case .system(let name):
            return name
        case .custom(let fileName):
            return URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        }
    }
}

/// Metadata for an imported custom audio file stored in `PersistencePaths.customSoundsDirectory`.
public struct CustomSoundItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { fileName }
    public let fileName: String
    public let displayName: String
    public let fileURL: URL

    public init(fileName: String, displayName: String, fileURL: URL) {
        self.fileName = fileName
        self.displayName = displayName
        self.fileURL = fileURL
    }
}
