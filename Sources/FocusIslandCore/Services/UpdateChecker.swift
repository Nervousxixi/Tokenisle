import Foundation

/// A release version like `1.1.2` (an optional leading "v" is ignored). Only plain numeric versions are
/// understood: a tag with a pre-release suffix such as `1.2.0-beta` is rejected, so it can never be
/// offered as "the newer version".
public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        self.init(major: numbers[0], minor: numbers.count > 1 ? numbers[1] : 0, patch: numbers.count > 2 ? numbers[2] : 0)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }
}

/// A newer release found on GitHub.
public struct UpdateInfo: Equatable, Sendable {
    /// Plain `X.Y.Z` (no "v").
    public let version: String
    /// The release page, always an https://github.com/ URL.
    public let url: URL
    /// Trusted GitHub Release zip download URL when present.
    public let downloadURL: URL?
    /// Lowercase 64-char SHA-256 hex digest of the zip asset when present.
    public let expectedSHA256: String?
    /// Size in bytes of the zip asset when present.
    public let assetSize: Int64?
    /// Release notes body when present.
    public let releaseNotes: String?

    public init(
        version: String,
        url: URL,
        downloadURL: URL? = nil,
        expectedSHA256: String? = nil,
        assetSize: Int64? = nil,
        releaseNotes: String? = nil
    ) {
        self.version = version
        self.url = url
        self.downloadURL = downloadURL
        self.expectedSHA256 = expectedSHA256
        self.assetSize = assetSize
        self.releaseNotes = releaseNotes
    }
}

/// The pure rules of the update check, kept apart from the network and the UI so they can be tested.
public enum UpdateCheckPolicy {
    /// The only place the app talks to: the latest published (non-draft, non-pre-release) release.
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/Nervousxixi/Tokenisle/releases/latest")!
    /// A successful check is repeated at most once per day.
    public static let successInterval: TimeInterval = 24 * 60 * 60
    /// After a failed attempt (offline, rate limit) wait this long before trying again.
    public static let retryInterval: TimeInterval = 60 * 60

    public static let disableEnvironmentName = "TOKENISLE_UPDATE_CHECK"
    public static let fakeVersionEnvironmentName = "TOKENISLE_UPDATE_FAKE_VERSION"

    /// `TOKENISLE_UPDATE_CHECK=0` (or false / no / off) switches the automatic check off, e.g. for tests.
    public static func isDisabled(environment: [String: String]) -> Bool {
        let raw = (environment[disableEnvironmentName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["0", "false", "no", "off"].contains(raw)
    }

    /// `TOKENISLE_UPDATE_FAKE_VERSION=1.0.0` makes the app compare against that version instead of its
    /// own, to see the "update available" state without releasing anything.
    public static func currentVersion(bundleVersion: String, environment: [String: String]) -> String {
        if let fake = environment[fakeVersionEnvironmentName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           SemanticVersion(fake) != nil {
            return fake
        }
        return bundleVersion
    }

    /// True when a check is due: the last success is a day old (or there is none) and the last
    /// attempt, successful or not, is at least `retryInterval` old. A clock set back counts as due.
    public static func shouldCheck(lastSuccess: Date?, lastAttempt: Date?, now: Date) -> Bool {
        if let lastAttempt, lastAttempt <= now, now.timeIntervalSince(lastAttempt) < retryInterval { return false }
        guard let lastSuccess, lastSuccess <= now else { return true }
        return now.timeIntervalSince(lastSuccess) >= successInterval
    }

    /// The newer release, or nil when `latestTag` is not newer than `current` or either is not a version.
    public static func newerRelease(
        current: String,
        latestTag: String,
        url: URL,
        downloadURL: URL? = nil,
        expectedSHA256: String? = nil,
        assetSize: Int64? = nil,
        releaseNotes: String? = nil
    ) -> UpdateInfo? {
        guard let cur = SemanticVersion(current), let latest = SemanticVersion(latestTag), latest > cur,
              isTrustedReleaseURL(url)
        else { return nil }
        let trustedDownload = downloadURL.flatMap { isTrustedDownloadURL($0) ? $0 : nil }
        return UpdateInfo(
            version: latest.description,
            url: url,
            downloadURL: trustedDownload,
            expectedSHA256: parseSHA256Digest(expectedSHA256),
            assetSize: assetSize,
            releaseNotes: releaseNotes
        )
    }

    /// Only a GitHub page is ever opened from the update item.
    public static func isTrustedReleaseURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == "github.com"
    }

    /// Only a Tokenisle zip hosted on GitHub Releases is ever downloaded in-app.
    public static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host?.lowercased() == "github.com" else { return false }
        let lowerPath = url.path.lowercased()
        return lowerPath.hasPrefix("/nervousxixi/tokenisle/releases/download/") && lowerPath.hasSuffix(".zip")
    }

    public static func parseSHA256Digest(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("sha256:") {
            text.removeFirst("sha256:".count)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.count == 64, text.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            return nil
        }
        return text
    }

    public static func extractSHA256(fromBody body: String?) -> String? {
        guard let body else { return nil }
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let digest = parseSHA256Digest(trimmed) {
                return digest
            }
            for token in trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "`" }) {
                if let digest = parseSHA256Digest(String(token)) {
                    return digest
                }
            }
        }
        return nil
    }

    public struct Release: Equatable, Sendable {
        public let tag: String
        public let url: URL
        public let downloadURL: URL?
        public let expectedSHA256: String?
        public let assetSize: Int64?
        public let releaseNotes: String?

        public init(
            tag: String,
            url: URL,
            downloadURL: URL? = nil,
            expectedSHA256: String? = nil,
            assetSize: Int64? = nil,
            releaseNotes: String? = nil
        ) {
            self.tag = tag
            self.url = url
            self.downloadURL = downloadURL
            self.expectedSHA256 = expectedSHA256
            self.assetSize = assetSize
            self.releaseNotes = releaseNotes
        }
    }

    /// `tag_name`, `html_url`, preferred zip asset, digest, size, and `body` of GitHub's
    /// "latest release" answer; drafts and pre-releases are ignored.
    public static func parseRelease(_ data: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let page = object["html_url"] as? String, let url = URL(string: page)
        else { return nil }
        if (object["draft"] as? Bool) == true || (object["prerelease"] as? Bool) == true { return nil }

        let rawBody = (object["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let releaseNotes = (rawBody?.isEmpty == false) ? rawBody : nil
        let bodySHA = extractSHA256(fromBody: releaseNotes)

        var chosenDownloadURL: URL?
        var chosenSHA: String?
        var chosenSize: Int64?

        if let assets = object["assets"] as? [[String: Any]] {
            let versionTag = SemanticVersion(tag)?.description
            let preferredNames: [String] = versionTag.map { ["Tokenisle-\($0)-macOS.zip", "Tokenisle-macOS.zip"] } ?? ["Tokenisle-macOS.zip"]

            func assetScore(_ name: String) -> Int {
                if let idx = preferredNames.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                    return idx
                }
                if name.lowercased().hasPrefix("tokenisle") && name.lowercased().hasSuffix(".zip") {
                    return 10
                }
                return 999
            }

            let candidates = assets.compactMap { asset -> (score: Int, url: URL, digest: String?, size: Int64?)? in
                guard let name = asset["name"] as? String,
                      let dlStr = asset["browser_download_url"] as? String,
                      let dlURL = URL(string: dlStr),
                      isTrustedDownloadURL(dlURL) else { return nil }
                let score = assetScore(name)
                guard score < 999 else { return nil }
                let digest = parseSHA256Digest(asset["digest"] as? String)
                let size = (asset["size"] as? NSNumber)?.int64Value
                return (score, dlURL, digest, size)
            }
            if let best = candidates.min(by: { $0.score < $1.score }) {
                chosenDownloadURL = best.url
                chosenSHA = best.digest ?? bodySHA
                chosenSize = best.size
            }
        }

        return Release(
            tag: tag,
            url: url,
            downloadURL: chosenDownloadURL,
            expectedSHA256: chosenSHA,
            assetSize: chosenSize,
            releaseNotes: releaseNotes
        )
    }
}

/// What a manual "Check for Updates…" found.
public enum UpdateCheckResult: Equatable, Sendable {
    case updateAvailable(UpdateInfo)
    case upToDate
    case failed
}

/// Lightweight update check (no framework): asks GitHub for the latest release at launch and then
/// at most once a day, and remembers the newest version it has seen. It sends nothing but the
/// request itself (a User-Agent with the app's version, no account, no identifiers) and fails silently.
@MainActor
public final class UpdateChecker: ObservableObject {
    /// Set while a newer release than the running version is known.
    @Published public private(set) var available: UpdateInfo?

    private let defaults: UserDefaults
    private let environment: [String: String]
    private let bundleVersion: String
    private let now: () -> Date
    private let fetch: @Sendable (URL, String) async throws -> Data
    private var isChecking = false

    static let lastSuccessKey = "Tokenisle.update.lastSuccess"
    static let lastAttemptKey = "Tokenisle.update.lastAttempt"
    static let latestTagKey = "Tokenisle.update.latestTag"
    static let latestURLKey = "Tokenisle.update.latestURL"
    static let latestDownloadURLKey = "Tokenisle.update.latestDownloadURL"
    static let latestSHA256Key = "Tokenisle.update.latestSHA256"
    static let latestAssetSizeKey = "Tokenisle.update.latestAssetSize"
    static let latestReleaseNotesKey = "Tokenisle.update.latestReleaseNotes"

    public init(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleVersion: String = AppVersion.current,
        now: @escaping () -> Date = Date.init,
        fetch: @escaping @Sendable (URL, String) async throws -> Data = { url, userAgent in
            try await UpdateChecker.fetchFromNetwork(url: url, userAgent: userAgent)
        }
    ) {
        self.defaults = defaults
        self.environment = environment
        self.bundleVersion = bundleVersion
        self.now = now
        self.fetch = fetch
        refreshAvailableFromCache()
    }

    public var currentVersion: String {
        UpdateCheckPolicy.currentVersion(bundleVersion: bundleVersion, environment: environment)
    }

    /// Automatic check: does nothing when switched off (setting or environment) or not due yet.
    public func checkIfDue(enabled: Bool) async {
        guard enabled, !UpdateCheckPolicy.isDisabled(environment: environment) else { return }
        let due = UpdateCheckPolicy.shouldCheck(
            lastSuccess: defaults.object(forKey: Self.lastSuccessKey) as? Date,
            lastAttempt: defaults.object(forKey: Self.lastAttemptKey) as? Date,
            now: now()
        )
        guard due else { return }
        _ = await performCheck()
    }

    /// Manual check from the menu: ignores the throttle and the setting, but not the environment switch.
    public func checkNow() async -> UpdateCheckResult {
        guard !UpdateCheckPolicy.isDisabled(environment: environment) else { return .failed }
        return await performCheck()
    }

    private func performCheck() async -> UpdateCheckResult {
        guard !isChecking else { return .failed }
        isChecking = true
        defer { isChecking = false }
        defaults.set(now(), forKey: Self.lastAttemptKey)
        do {
            let data = try await fetch(UpdateCheckPolicy.latestReleaseURL, "Tokenisle/\(bundleVersion)")
            guard let release = UpdateCheckPolicy.parseRelease(data), SemanticVersion(release.tag) != nil,
                  UpdateCheckPolicy.isTrustedReleaseURL(release.url)
            else { return .failed }
            defaults.set(now(), forKey: Self.lastSuccessKey)
            defaults.set(release.tag, forKey: Self.latestTagKey)
            defaults.set(release.url.absoluteString, forKey: Self.latestURLKey)
            if let dl = release.downloadURL {
                defaults.set(dl.absoluteString, forKey: Self.latestDownloadURLKey)
            } else {
                defaults.removeObject(forKey: Self.latestDownloadURLKey)
            }
            if let sha = release.expectedSHA256 {
                defaults.set(sha, forKey: Self.latestSHA256Key)
            } else {
                defaults.removeObject(forKey: Self.latestSHA256Key)
            }
            if let size = release.assetSize {
                defaults.set(NSNumber(value: size), forKey: Self.latestAssetSizeKey)
            } else {
                defaults.removeObject(forKey: Self.latestAssetSizeKey)
            }
            if let notes = release.releaseNotes {
                defaults.set(notes, forKey: Self.latestReleaseNotesKey)
            } else {
                defaults.removeObject(forKey: Self.latestReleaseNotesKey)
            }
            refreshAvailableFromCache()
            if let info = available { return .updateAvailable(info) }
            return .upToDate
        } catch {
            return .failed
        }
    }

    /// The newest release seen so far (kept across launches) compared with the running version.
    private func refreshAvailableFromCache() {
        guard let tag = defaults.string(forKey: Self.latestTagKey),
              let page = defaults.string(forKey: Self.latestURLKey), let url = URL(string: page)
        else {
            available = nil
            return
        }
        let dlURL = defaults.string(forKey: Self.latestDownloadURLKey).flatMap { URL(string: $0) }
        let sha = defaults.string(forKey: Self.latestSHA256Key)
        let size = (defaults.object(forKey: Self.latestAssetSizeKey) as? NSNumber)?.int64Value
        let notes = defaults.string(forKey: Self.latestReleaseNotesKey)
        available = UpdateCheckPolicy.newerRelease(
            current: currentVersion,
            latestTag: tag,
            url: url,
            downloadURL: dlURL,
            expectedSHA256: sha,
            assetSize: size,
            releaseNotes: notes
        )
    }

    public nonisolated static func fetchFromNetwork(url: URL, userAgent: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let (data, response) = try await URLSession(configuration: config).data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 1_000_000 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
