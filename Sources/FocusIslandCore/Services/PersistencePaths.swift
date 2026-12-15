import Foundation

/// Where the app keeps its data: `~/Library/Application Support/Tokenisle/` by default, or the
/// directory named by `TOKENISLE_DATA_DIR` (the pre-rename `FOCUSISLAND_DATA_DIR` is still read as
/// a fallback). Paths are resolved at run time for the current user; nothing user-specific is
/// hard-coded. Data from before the rename is copied over at launch by `RenameMigration`.
public struct PersistencePaths: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else if let override = AppIdentity.firstEnvironmentValue(AppIdentity.dataDirectoryEnvironmentNames, in: environment) {
            // Lets a test launch use throwaway settings without touching the real ones.
            self.baseDirectory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            self.baseDirectory = Self.applicationSupportDirectory()
                .appendingPathComponent(AppIdentity.dataDirectoryName, isDirectory: true)
        }
    }

    public static func applicationSupportDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    }

    /// The pre-rename data directory (`~/Library/Application Support/FocusIsland/`). Only read.
    public static func legacyBaseDirectory() -> URL {
        applicationSupportDirectory().appendingPathComponent(AppIdentity.legacyDataDirectoryName, isDirectory: true)
    }

    public var timerStateURL: URL { baseDirectory.appendingPathComponent("timer_state.json") }
    public var themeConfigURL: URL { baseDirectory.appendingPathComponent("theme_config.json") }
    public var surfaceSettingsURL: URL { baseDirectory.appendingPathComponent("surface_settings.json") }
    public var hudStateURL: URL { baseDirectory.appendingPathComponent("hud_state.json") }
    /// Token Ledger: the user's own model rates and subscription fees.
    public var tokenLedgerSettingsURL: URL { baseDirectory.appendingPathComponent("token_ledger.json") }
    /// Token Ledger: per-log-file token counts, so a relaunch re-reads only changed logs.
    public var tokenLedgerCacheURL: URL { baseDirectory.appendingPathComponent("token_ledger_cache.json") }
    /// Imported user notification audio files.
    public var customSoundsDirectory: URL { baseDirectory.appendingPathComponent("Sounds", isDirectory: true) }
}
