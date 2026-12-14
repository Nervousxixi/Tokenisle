import Foundation
import CryptoKit
import AppKit

/// The "Grok Bot" platform. Signs in with a browser PKCE flow against cursor.com, keeps the
/// resulting tokens in the login keychain (via `KeychainHelper`), and reads usage from the
/// api2.cursor.sh dashboard RPC. These endpoints are not documented public APIs.
public final class GrokBotUsageProvider: @unchecked Sendable {
    private static let keychainService = "io.github.nervousxixi.Tokenisle.grokbot"
    /// The service name before the rename to Tokenisle. Read once to carry an existing sign-in
    /// over (copied, never deleted); see `RenameMigration.loadMigratingKeychainItem`.
    private static let legacyKeychainServices = ["io.github.nervousxixi.FocusIsland.grokbot"]
    private static let keychainMigratedKey = "Tokenisle.grokBotKeychainMigrated"
    private static let keychainAccount = "oauth_tokens"
    private static let apiBase = "https://api2.cursor.sh"
    private static let webBase = "https://cursor.com"

    private struct StoredTokens: Codable {
        var accessToken: String
        var refreshToken: String?
    }

    public init() {}

    public func fetchUsage() async -> AIUsageSnapshot {
        guard let tokens = loadTokens() else {
            return AIUsageSnapshot(
                platform: .grokBot,
                state: .needsAuth(.grokSignIn),
                sourceName: "Cursor/Sand"
            )
        }

        let result = await callGetSandUsageStatus(accessToken: tokens.accessToken)
        switch result {
        case .success(let snapshot):
            return snapshot
        case .unauthorized:
            if let refresh = tokens.refreshToken,
               let refreshed = await refreshAccessToken(refreshToken: refresh) {
                saveTokens(refreshed)
                if case .success(let retrySnap) = await callGetSandUsageStatus(accessToken: refreshed.accessToken) {
                    return retrySnap
                }
            }
            return AIUsageSnapshot(
                platform: .grokBot,
                state: .needsAuth(.grokExpired),
                sourceName: "Cursor/Sand"
            )
        case .failure(let reason):
            return AIUsageSnapshot(
                platform: .grokBot,
                state: .error(reason),
                sourceName: "Cursor/Sand"
            )
        }
    }

    /// Launches official PKCE OAuth (`loginDeepControl?redirectTarget=sand`) in user's browser
    /// and polls `POST /auth/poll` until tokens are issued.
    public func startPKCELogin() async -> Bool {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return false
        }
        let verifier = Self.base64URLEncode(Data(bytes))
        let challengeHash = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Self.base64URLEncode(Data(challengeHash))
        let uuid = UUID().uuidString.lowercased()

        var comps = URLComponents(string: "\(Self.webBase)/loginDeepControl")!
        comps.queryItems = [
            URLQueryItem(name: "challenge", value: challenge),
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "mode", value: "login"),
            URLQueryItem(name: "redirectTarget", value: "sand"),
            URLQueryItem(name: "supportsSelectedTeamLogin", value: "true")
        ]

        guard let loginURL = comps.url else { return false }
        await MainActor.run {
            _ = NSWorkspace.shared.open(loginURL)
        }

        // Poll up to 90 attempts (3 minutes)
        let pollURL = URL(string: "\(Self.apiBase)/auth/poll")!
        for _ in 0..<90 {
            if Task.isCancelled { return false }
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                return false
            }
            if Task.isCancelled { return false }
            var req = URLRequest(url: pollURL)
            req.httpMethod = "POST"
            req.timeoutInterval = 10
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "uuid": uuid,
                "verifier": verifier
            ])
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let accessToken = json["accessToken"] as? String, !accessToken.isEmpty {
                let refreshToken = json["refreshToken"] as? String
                saveTokens(StoredTokens(accessToken: accessToken, refreshToken: refreshToken))
                return true
            }
        }
        return false
    }

    public func disconnect() {
        KeychainHelper.delete(service: Self.keychainService, account: Self.keychainAccount)
    }

    // MARK: - RPC & Token Refresh

    private enum RPCCallResult {
        case success(AIUsageSnapshot)
        case unauthorized
        case failure(UsageErrorReason)
    }

    private func callGetSandUsageStatus(accessToken: String) async -> RPCCallResult {
        let url = URL(string: "\(Self.apiBase)/aiserver.v1.DashboardService/GetSandUsageStatus")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = Data("{}".utf8)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return .failure(.invalidResponse) }
            if http.statusCode == 401 || http.statusCode == 403 {
                return .unauthorized
            }
            guard (200..<300).contains(http.statusCode) else {
                return .failure(.http(status: http.statusCode))
            }
            guard let snap = try? Self.parseSandUsageJSON(data) else {
                return .failure(.invalidResponse)
            }
            return .success(snap)
        } catch {
            return .failure(.from(error))
        }
    }

    private func refreshAccessToken(refreshToken: String) async -> StoredTokens? {
        let url = URL(string: "\(Self.apiBase)/oauth/token")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = (json["access_token"] as? String) ?? (json["accessToken"] as? String),
              !access.isEmpty else {
            return nil
        }
        let nextRefresh = (json["refresh_token"] as? String) ?? (json["refreshToken"] as? String) ?? refreshToken
        return StoredTokens(accessToken: access, refreshToken: nextRefresh)
    }

    // MARK: - Pure Parser (Unit-Tested)

    public static func parseSandUsageJSON(_ data: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "GrokBotUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 解析失败"])
        }

        let percentRaw = (json["usagePercent"] as? Double)
            ?? (json["usage_percent"] as? Double)
            ?? (json["usagePercent"] as? Int).map(Double.init)
            ?? (json["usage_percent"] as? Int).map(Double.init)

        guard let percent = percentRaw else {
            throw NSError(domain: "GrokBotUsage", code: 2, userInfo: [NSLocalizedDescriptionKey: "缺少 usagePercent"])
        }

        let resetVal = json["nextResetTimestampUtc"] ?? json["next_reset_timestamp_utc"]
        let resetDate = parseTimestamp(resetVal)

        var note: UsageNote?
        if let banked = (json["availableBankedResetCount"] as? Int) ?? (json["available_banked_reset_count"] as? Int),
           banked > 0 {
            note = .bankedResets(count: banked)
        }

        return AIUsageSnapshot(
            platform: .grokBot,
            primaryWindow: UsageWindow(label: UsageWindow.cycleLabel, usedPercent: max(0, percent), resetsAt: resetDate),
            note: note,
            state: .connected,
            updatedAt: now,
            sourceName: "Grok Bot RPC"
        )
    }

    private static func parseTimestamp(_ value: Any?) -> Date? {
        if let str = value as? String {
            if let iso = DateParsing.parseISO8601(str) { return iso }
            if let num = Double(str) { return dateFromEpoch(num) }
        }
        if let num = value as? Double { return dateFromEpoch(num) }
        if let num = value as? Int { return dateFromEpoch(Double(num)) }
        return nil
    }

    private static func dateFromEpoch(_ raw: Double) -> Date? {
        guard raw > 0 else { return nil }
        return raw > 10_000_000_000 ? Date(timeIntervalSince1970: raw / 1000.0) : Date(timeIntervalSince1970: raw)
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func loadTokens() -> StoredTokens? {
        let defaults = UserDefaults.standard
        let data = RenameMigration.loadMigratingKeychainItem(
            service: Self.keychainService,
            legacyServices: Self.legacyKeychainServices,
            account: Self.keychainAccount,
            legacyAlreadyTried: defaults.bool(forKey: Self.keychainMigratedKey),
            markTried: { defaults.set(true, forKey: Self.keychainMigratedKey) },
            load: { KeychainHelper.load(service: $0, account: $1) },
            save: { KeychainHelper.save(service: $0, account: $1, data: $2) }
        )
        if let data,
           let decoded = try? JSONDecoder().decode(StoredTokens.self, from: data) {
            return decoded
        }
        return nil
    }

    private func saveTokens(_ tokens: StoredTokens) {
        if let data = try? JSONEncoder().encode(tokens) {
            _ = KeychainHelper.save(service: Self.keychainService, account: Self.keychainAccount, data: data)
        }
    }
}
