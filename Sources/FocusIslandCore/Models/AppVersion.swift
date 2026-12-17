import Foundation

/// The app's version. The single source of truth is the `VERSION` file at the project root:
/// `scripts/build_app.sh` writes it into Info.plist, and the app reads it back from the bundle.
///
/// `fallback` is only used when there is no bundle Info.plist (`swift run`). It must equal
/// `VERSION`; both the test runner and `build_app.sh` refuse to pass when they differ.
public enum AppVersion {
    public static let fallback = "1.3.1"

    /// `CFBundleShortVersionString` of the running bundle, or `fallback`.
    public static var current: String {
        resolve(infoDictionary: Bundle.main.infoDictionary)
    }

    public static func resolve(infoDictionary: [String: Any]?) -> String {
        if let value = infoDictionary?["CFBundleShortVersionString"] as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return fallback
    }

    /// The first non-empty line of a `VERSION` file.
    public static func parseVersionFile(_ contents: String) -> String? {
        contents
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// `X.Y.Z` with numeric parts, as Info.plist expects for `CFBundleShortVersionString`.
    public static func isWellFormed(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }
}
