import Foundation

/// Owns the six usage providers and the
/// published per-platform snapshots the UI shows.
///
/// Polling runs only while the AI usage module is on (`AppCoordinator.syncUsagePolling`); a stop
/// bumps `generation` so results that arrive afterwards are discarded. Each platform has at most
/// one fetch in flight.
@MainActor
public final class UsageCoordinator: ObservableObject {
    @Published public private(set) var snapshots: [AIPlatform: AIUsageSnapshot] = [:]
    @Published public private(set) var isRefreshing: Bool = false
    @Published public private(set) var isGrokAuthInProgress: Bool = false
    @Published public private(set) var isAgyConnectInProgress: Bool = false
    @Published public private(set) var lastUpdatedAt: Date?
    /// False while the AI usage module is off: nothing is fetched, polled or kept loaded.
    @Published public private(set) var isActive: Bool = true
    /// The claude.ai backup for Claude (`ClaudeWebUsageProvider`) is on.
    @Published public private(set) var isClaudeWebBackupOn: Bool = false
    /// The claude.ai backup is on but its sign-in is gone (it needs the sign-in window again).
    @Published public private(set) var claudeWebSignedOut: Bool = false
    /// When claude.ai last answered with usage.
    @Published public private(set) var claudeWebLastRead: Date?
    /// Platforms the user has switched on (`SurfaceSettings.enabledOrderedPlatforms`); the others
    /// are neither fetched nor polled.
    public private(set) var enabledPlatforms: Set<AIPlatform> = Set(AIPlatform.allCases)
    /// Platforms the user disconnected by hand (`SurfaceSettings.disconnectedPlatforms`): they stay
    /// visible as "Disconnected" and no local credential is read for them until reconnected.
    public private(set) var disconnectedPlatforms: Set<AIPlatform> = []

    private let claudeProvider = ClaudeUsageProvider()
    private let claudeWebProvider = ClaudeWebUsageProvider()
    private let agyProvider = AntigravityUsageProvider()
    private let geminiProvider = GeminiUsageProvider()
    private let chatgptProvider = ChatGPTUsageProvider()
    private let museProvider = MuseUsageProvider()
    private let grokProvider = GrokBotUsageProvider()

    private var refreshTimer: Timer?
    private var intervalSeconds: Int = 180
    private var grokAuthTask: Task<Bool, Never>?
    /// Platforms with a fetch in flight. A second request for the same platform is dropped instead
    /// of racing the first (the Gemini web view in particular cannot load two pages at once).
    private var inFlight: Set<AIPlatform> = []
    /// Bumped on every stop; a fetch that finishes after a stop must not write its result back.
    private var generation: Int = 0
    /// Per platform: bumped when the user changes that platform's sign-in (e.g. disconnects the
    /// optional Grok Bot platform), so a fetch started before the change cannot write the old state back.
    private var platformEpoch: [AIPlatform: Int] = [:]
    /// Bumped when an Antigravity sign-in poll is cancelled; the old poll loop then stops.
    private var agyConnectEpoch: Int = 0
    /// Per platform: the last connected snapshot, kept on screen through passing failures
    /// (`UsageRefreshPolicy`).
    private var lastGood: [AIPlatform: AIUsageSnapshot] = [:]
    /// Per platform: failures in a row that may pass on their own.
    private var failureStreak: [AIPlatform: Int] = [:]
    /// Per platform: rate limits (HTTP 429) in a row, and until when not to ask again.
    private var rateLimitStreak: [AIPlatform: Int] = [:]
    private var backoffUntil: [AIPlatform: Date] = [:]

    /// Polls for `agy` sign-in for at most this many tries, `agyPollSeconds` apart.
    static let agyPollAttempts = 40
    static let agyPollSeconds: UInt64 = 3

    /// Where Claude Code's status line leaves the 5h / 7d usage (`ClaudeStatusLineBridge`).
    private let claudeBridgeURL: URL
    private let claudeBridgeLegacyURL: URL?
    /// Checks that file for new numbers between the minutes-long polls.
    private var bridgeWatchTimer: Timer?
    private var lastBridgeModification: Date?

    /// Where the last good numbers are kept between launches (nil: not kept, as in tests).
    private let lastGoodURL: URL?
    private static let lastGoodQueue = DispatchQueue(label: "Tokenisle.UsageLastGood", qos: .utility)
    /// Bumped when the Mac goes to sleep or wakes: a fetch that spans it is dropped, not counted
    /// as a failure (a page or request frozen by sleep times out, but nothing is wrong).
    private var sleepEpoch = 0
    private var wakeRefreshTask: Task<Void, Never>?

    /// Where the claude.ai backup switch and the OAuth endpoint's Retry-After are kept between
    /// launches (nil: not kept, as in tests).
    private let claudeDefaults: UserDefaults?
    static let claudeWebBackupKey = "Tokenisle.claudeWebBackup"
    static let claudeOAuthRetryAtKey = "Tokenisle.claudeOAuthRetryAt"
    /// Anthropic's OAuth usage endpoint is not asked again before this (its Retry-After, or the
    /// back-off when it gave none). Kept across relaunches and Settings changes: asking early
    /// only restarts its limit.
    private var claudeOAuthRetryAt: Date?
    private var claudeOAuthLimitStreak = 0

    public static func defaultLastGoodURL() -> URL {
        PersistencePaths().baseDirectory.appendingPathComponent("usage_last_good.json")
    }

    public init(
        claudeBridgeURL: URL = ClaudeStatusLineBridge.defaultURL(),
        claudeBridgeLegacyURL: URL? = nil,
        lastGoodURL: URL? = nil,
        claudeDefaults: UserDefaults? = nil,
        now: Date = Date()
    ) {
        self.claudeBridgeURL = claudeBridgeURL
        self.claudeBridgeLegacyURL = claudeBridgeLegacyURL
        self.lastGoodURL = lastGoodURL
        self.claudeDefaults = claudeDefaults
        resetSnapshotsToLoading()
        restoreLastGood()
        isClaudeWebBackupOn = claudeDefaults?.bool(forKey: Self.claudeWebBackupKey) ?? false
        if let saved = claudeDefaults?.object(forKey: Self.claudeOAuthRetryAtKey) as? Date,
           saved > now, saved.timeIntervalSince(now) <= 3600 {
            claudeOAuthRetryAt = saved
        }
    }

    /// Shows the numbers kept from the last run at once (if under `keepLastGoodFor` old), so a
    /// relaunch or a rate limit right after launch shows them instead of only a Retry button.
    private func restoreLastGood(now: Date = Date()) {
        guard let url = lastGoodURL,
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: AIUsageSnapshot].self, from: data) else { return }
        for (key, snap) in saved {
            guard let platform = AIPlatform(rawValue: key), snap.platform == platform, snap.state.isConnected,
                  now.timeIntervalSince(snap.updatedAt) <= UsageRefreshPolicy.keepLastGoodFor,
                  snap.updatedAt.timeIntervalSince(now) < 120 else { continue }
            lastGood[platform] = snap
            snapshots[platform] = snap
        }
    }

    /// Writes the last good numbers (percentages and reset times only) off the main thread.
    private func persistLastGood() {
        guard let url = lastGoodURL else { return }
        let saved = Dictionary(uniqueKeysWithValues: lastGood.map { ($0.key.rawValue, $0.value) })
        guard let data = try? JSONEncoder().encode(saved) else { return }
        Self.lastGoodQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The Mac is going to sleep: fetches running now will be dropped when they come back.
    public func handleSystemWillSleep() {
        sleepEpoch += 1
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
    }

    /// The Mac woke: drop what ran across the sleep, and refresh once the network is back.
    public func handleSystemDidWake(delaySeconds: Double = 20) {
        sleepEpoch += 1
        wakeRefreshTask?.cancel()
        guard isActive else { return }
        wakeRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delaySeconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isActive else { return }
            await self.refreshAll()
        }
    }

    /// Timer slack for the periodic refresh: 10% of the interval, at most 10 seconds.
    public nonisolated static func refreshTolerance(intervalSeconds: Int) -> TimeInterval {
        min(10, Double(max(0, intervalSeconds)) * 0.1)
    }

    private func resetSnapshotsToLoading() {
        for p in AIPlatform.allCases {
            snapshots[p] = AIUsageSnapshot(platform: p, state: .loading)
        }
    }

    public func startPeriodicRefresh(intervalSeconds: Int) {
        self.intervalSeconds = max(60, intervalSeconds)
        isActive = true
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(self.intervalSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAll()
            }
        }
        // Minutes-long poll: a few seconds of slack lets macOS batch the wake-up (energy).
        timer.tolerance = Self.refreshTolerance(intervalSeconds: self.intervalSeconds)
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer

        // One `stat` every 20 s: new Claude numbers show within moments of a Claude Code reply.
        bridgeWatchTimer?.invalidate()
        let watch = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.applyBridgeIfChanged() }
        }
        watch.tolerance = 5
        RunLoop.main.add(watch, forMode: .common)
        bridgeWatchTimer = watch

        Task {
            await refreshAll()
        }
    }

    /// Stops the timer, drops results still on the way, releases the hidden Gemini / Muse pages and clears
    /// what is shown (so no stale alert is left on the menu bar). `startPeriodicRefresh` resumes.
    public func stopPeriodicRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        bridgeWatchTimer?.invalidate()
        bridgeWatchTimer = nil
        lastBridgeModification = nil
        guard isActive else { return }
        isActive = false
        generation += 1
        inFlight.removeAll()
        isRefreshing = false
        isAgyConnectInProgress = false
        cancelGrokBotAuth()
        geminiProvider.tearDown()
        museProvider.tearDown()
        claudeWebProvider.tearDown()
        resetSnapshotsToLoading()
        forgetRefreshHistory()
        // Turning the module back on later must not show an "updated 2 h ago" from before.
        lastUpdatedAt = nil
    }

    /// Turns polling on or off to match the usage module switch; calling it again with the same
    /// values does nothing.
    public func setActive(_ active: Bool, intervalSeconds: Int) {
        if active {
            if !isActive || refreshTimer == nil || self.intervalSeconds != max(60, intervalSeconds) {
                startPeriodicRefresh(intervalSeconds: intervalSeconds)
            }
        } else {
            stopPeriodicRefresh()
        }
    }

    /// Applies the per-platform switches. A platform turned off drops its fetch on the way, its
    /// snapshot and its sign-in helpers; one turned back on is fetched at once.
    public func setEnabledPlatforms(_ platforms: Set<AIPlatform>) {
        guard platforms != enabledPlatforms else { return }
        let removed = enabledPlatforms.subtracting(platforms)
        let added = platforms.subtracting(enabledPlatforms)
        enabledPlatforms = platforms

        for p in removed {
            invalidateInFlight(p)
            forgetRefreshHistory(p)
            snapshots[p] = AIUsageSnapshot(platform: p, state: .loading)
            if p == .gemini { geminiProvider.tearDown() }
            if p == .muse { museProvider.tearDown() }
            if p == .claude { claudeWebProvider.tearDown() }
            if p == .antigravity { cancelAntigravityConnect() }
            if p == .grokBot { cancelGrokBotAuth() }
        }

        if isActive {
            for p in added {
                Task { await self.refresh(p) }
            }
        }
    }

    /// Applies the manual Disconnect switches. A newly disconnected platform drops its fetch on the
    /// way and reads "Disconnected"; one that is reconnected is fetched at once.
    public func setDisconnectedPlatforms(_ platforms: Set<AIPlatform>) {
        guard platforms != disconnectedPlatforms else { return }
        let old = disconnectedPlatforms
        let added = platforms.subtracting(old)
        let reconnected = old.subtracting(platforms)
        disconnectedPlatforms = platforms

        for p in added {
            // A refresh already on the way would otherwise write "connected" back a moment later.
            invalidateInFlight(p)
            forgetRefreshHistory(p)
            if p == .antigravity { cancelAntigravityConnect() }
            snapshots[p] = Self.manuallyDisconnectedSnapshot(for: p)
        }

        for p in reconnected where isActive && enabledPlatforms.contains(p) {
            snapshots[p] = AIUsageSnapshot(platform: p, state: .loading)
            Task { await self.refresh(p) }
        }
    }

    private static func manuallyDisconnectedSnapshot(for platform: AIPlatform) -> AIUsageSnapshot {
        AIUsageSnapshot(platform: platform, state: .needsAuth(.manuallyDisconnected), sourceName: "Tokenisle")
    }

    public func refreshAll() async {
        guard isActive, !isRefreshing else { return }
        isRefreshing = true
        let gen = generation
        defer {
            if gen == generation {
                isRefreshing = false
                lastUpdatedAt = Date()
            }
        }

        // Launch each platform independently so fast providers update the UI immediately
        // without waiting for slower providers (like Gemini WebView).
        let enabled = AIPlatform.allCases.filter { enabledPlatforms.contains($0) }
        // Disconnected by hand: no Keychain / CLI / auth file is read.
        for platform in enabled where disconnectedPlatforms.contains(platform) {
            snapshots[platform] = Self.manuallyDisconnectedSnapshot(for: platform)
        }
        let toFetch = enabled.filter { !disconnectedPlatforms.contains($0) }
        // API / CLI platforms run in parallel. The two hidden-`WKWebView` platforms (Gemini, Muse)
        // run one after the other inside a single child task, so two WebKit content processes
        // never spin up at the same time.
        let webViewPlatforms: [AIPlatform] = [.gemini, .muse]
        let lightweight = toFetch.filter { !webViewPlatforms.contains($0) }
        let webBacked = toFetch.filter { webViewPlatforms.contains($0) }
        await withTaskGroup(of: Void.self) { group in
            for platform in lightweight {
                group.addTask { @MainActor in
                    await self.fetch(platform)
                }
            }
            if !webBacked.isEmpty {
                group.addTask { @MainActor in
                    for platform in webBacked {
                        await self.fetch(platform)
                    }
                }
            }
        }
    }

    public func refresh(_ platform: AIPlatform) async {
        guard isActive else { return }
        let gen = generation
        await fetch(platform)
        if gen == generation {
            lastUpdatedAt = Date()
        }
    }

    private func fetch(_ platform: AIPlatform) async {
        guard isActive, enabledPlatforms.contains(platform) else { return }
        if disconnectedPlatforms.contains(platform) {
            // Disconnected by hand: answer without reading the Keychain, the CLI or `~/.codex/auth.json`.
            snapshots[platform] = Self.manuallyDisconnectedSnapshot(for: platform)
            return
        }
        guard !inFlight.contains(platform) else { return }
        // Claude Code just handed over its numbers: use them, no request (and none to rate-limit).
        if platform == .claude, let bridged = freshBridgedClaude() {
            snapshots[.claude] = merged(bridged, for: .claude)
            return
        }
        // Rate-limited a moment ago: asking again now would only keep the limit going. The last
        // good numbers stay on screen meanwhile.
        if let until = backoffUntil[platform], Date() < until { return }
        inFlight.insert(platform)
        let gen = generation
        let epoch = platformEpoch[platform, default: 0]
        let sleepAtStart = sleepEpoch
        let started = Date()
        let snap: AIUsageSnapshot
        switch platform {
        case .claude: snap = await fetchClaude()
        case .antigravity: snap = await agyProvider.fetchUsage()
        case .gemini: snap = await geminiProvider.fetchUsage()
        case .chatgpt: snap = await chatgptProvider.fetchUsage()
        case .muse: snap = await museProvider.fetchUsage()
        case .grokBot: snap = await grokProvider.fetchUsage()
        }
        guard gen == generation else { return }
        // The sign-in changed while this fetch ran: its result describes the old state.
        // (`invalidateInFlight` already freed the slot, possibly for a newer fetch.)
        guard epoch == platformEpoch[platform, default: 0] else { return }
        inFlight.remove(platform)
        guard sleepAtStart == sleepEpoch else {
            // Ran across a sleep: whatever it says (usually a timeout) is not news.
            UsageDiagnostics.record(platform, "dropped (Mac slept during the fetch)")
            return
        }
        if platform != .muse {
            // Muse logs its own line with the page state.
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            UsageDiagnostics.record(platform, "\(UsageDiagnostics.outcome(of: snap)) \(elapsed)ms")
        }
        snapshots[platform] = merged(snap, for: platform)
    }

    /// Claude: Anthropic's OAuth usage endpoint first. It shares one small limit with Claude Code
    /// and the Claude desktop app (429 with a Retry-After of most of an hour, waited out across
    /// relaunches), and its token sometimes expires before Claude Code renews it (401 / 403). When
    /// it gives no numbers for either reason, claude.ai is read instead if the user turned that
    /// backup on.
    private func fetchClaude() async -> AIUsageSnapshot {
        var oauth: AIUsageSnapshot?
        if Self.shouldAskClaudeOAuth(retryAt: claudeOAuthRetryAt, now: Date()) {
            let snap = await claudeProvider.fetchUsage()
            if let retryAfter = UsageRefreshPolicy.rateLimit(of: snap) {
                claudeOAuthLimitStreak += 1
                setClaudeOAuthRetryAt(Date().addingTimeInterval(
                    UsageRefreshPolicy.backoff(afterRateLimits: claudeOAuthLimitStreak, retryAfterSeconds: retryAfter)
                ))
            } else {
                claudeOAuthLimitStreak = 0
                setClaudeOAuthRetryAt(nil)
            }
            oauth = snap
        }
        guard Self.shouldAskClaudeWeb(afterOAuth: oauth, backupOn: isClaudeWebBackupOn, webSignedOut: claudeWebSignedOut) else {
            return oauth ?? claudeWaitingSnapshot()
        }
        // What to show if claude.ai gives nothing either: Anthropic's own answer, or the wait.
        let fallback = oauth ?? claudeWaitingSnapshot()
        let web = await claudeWebProvider.fetchUsage()
        UsageDiagnostics.record(.claude, "claude.ai \(UsageDiagnostics.outcome(of: web))")
        if web.state.isConnected {
            claudeWebLastRead = web.updatedAt
            return web
        }
        if case .needsAuth = web.state {
            // Signed out of claude.ai: Settings asks for the sign-in again; meanwhile the card
            // shows Anthropic's answer (or keeps the last numbers through its rate limit).
            claudeWebSignedOut = true
            return fallback
        }
        return web
    }

    /// Still waiting out the OAuth endpoint's Retry-After: a rate limit, so the last numbers stay.
    private func claudeWaitingSnapshot() -> AIUsageSnapshot {
        AIUsageSnapshot(
            platform: .claude,
            state: .error(.rateLimited(retryAfterSeconds: claudeOAuthRetryAt.map { max(0, Int($0.timeIntervalSinceNow.rounded(.up))) })),
            sourceName: "OAuth API"
        )
    }

    /// Whether to read claude.ai after the OAuth endpoint's answer (`oauth` nil: it was not asked,
    /// its Retry-After is still running): only with the backup on and signed in, and only when
    /// Anthropic gave no numbers (rate limit, expired or missing credentials, a failed request).
    public nonisolated static func shouldAskClaudeWeb(afterOAuth oauth: AIUsageSnapshot?, backupOn: Bool, webSignedOut: Bool) -> Bool {
        guard backupOn, !webSignedOut else { return false }
        guard let oauth else { return true }
        return !oauth.state.isConnected
    }

    /// Whether Anthropic's OAuth usage endpoint may be asked now.
    public nonisolated static func shouldAskClaudeOAuth(retryAt: Date?, now: Date) -> Bool {
        guard let retryAt else { return true }
        return now >= retryAt
    }

    private func setClaudeOAuthRetryAt(_ date: Date?) {
        claudeOAuthRetryAt = date
        if let date {
            claudeDefaults?.set(date, forKey: Self.claudeOAuthRetryAtKey)
        } else {
            claudeDefaults?.removeObject(forKey: Self.claudeOAuthRetryAtKey)
        }
    }

    /// When Anthropic's OAuth usage endpoint will be asked again, or nil when it is not waiting.
    public func claudeOAuthRetryTime(now: Date = Date()) -> Date? {
        guard let at = claudeOAuthRetryAt, at > now else { return nil }
        return at
    }

    /// The user signed in to claude.ai (or closed that window): turn the backup on and read now.
    public func connectClaudeWeb() async {
        isClaudeWebBackupOn = true
        claudeWebSignedOut = false
        claudeDefaults?.set(true, forKey: Self.claudeWebBackupKey)
        // The OAuth back-off held every Claude fetch; claude.ai has its own limit.
        rateLimitStreak[.claude] = nil
        backoffUntil[.claude] = nil
        await refresh(.claude)
    }

    /// Turns the claude.ai backup off and signs Tokenisle out of claude.ai.
    public func disconnectClaudeWeb() async {
        isClaudeWebBackupOn = false
        claudeWebSignedOut = false
        claudeWebLastRead = nil
        claudeDefaults?.removeObject(forKey: Self.claudeWebBackupKey)
        invalidateInFlight(.claude)
        claudeWebProvider.tearDown()
        await claudeWebProvider.clearCookies()
        await refresh(.claude)
    }

    /// Records `snap` in the platform's refresh history (last good numbers, failure streak, rate
    /// limit back-off) and returns what to show for it.
    private func merged(_ snap: AIUsageSnapshot, for platform: AIPlatform, now: Date = Date()) -> AIUsageSnapshot {
        if snap.state.isConnected {
            lastGood[platform] = snap
            persistLastGood()
            failureStreak[platform] = 0
            rateLimitStreak[platform] = 0
            backoffUntil[platform] = nil
            return snap
        }
        if let retryAfter = UsageRefreshPolicy.rateLimit(of: snap) {
            let count = rateLimitStreak[platform, default: 0] + 1
            rateLimitStreak[platform] = count
            backoffUntil[platform] = now.addingTimeInterval(
                UsageRefreshPolicy.backoff(afterRateLimits: count, retryAfterSeconds: retryAfter)
            )
        }
        guard UsageRefreshPolicy.passingIssue(of: snap) != nil else {
            // Signed out (or similar): the old numbers no longer stand.
            forgetRefreshHistory(platform)
            return snap
        }
        let streak = failureStreak[platform, default: 0] + 1
        failureStreak[platform] = streak
        return UsageRefreshPolicy.displayed(new: snap, lastGood: keptSnapshot(for: platform, now: now), consecutiveFailures: streak, now: now)
    }

    /// The numbers to keep on screen through a passing failure: the last good fetch, or for Claude
    /// the status line's numbers when they are newer (right after launch there is no last fetch).
    private func keptSnapshot(for platform: AIPlatform, now: Date) -> AIUsageSnapshot? {
        let kept = lastGood[platform]
        guard platform == .claude,
              let bridged = ClaudeStatusLineBridge.read(at: claudeBridgeURLs, maxAge: UsageRefreshPolicy.keepLastGoodFor, now: now)
        else { return kept }
        guard let kept else { return bridged }
        return bridged.updatedAt > kept.updatedAt ? bridged : kept
    }

    private func freshBridgedClaude(now: Date = Date()) -> AIUsageSnapshot? {
        ClaudeStatusLineBridge.read(at: claudeBridgeURLs, maxAge: ClaudeStatusLineBridge.freshFor, now: now)
    }

    /// The status line file, plus the pre-rename one when given (an old status line setup).
    private var claudeBridgeURLs: [URL] {
        [claudeBridgeURL] + (claudeBridgeLegacyURL.map { [$0] } ?? [])
    }

    /// Shows new status line numbers as soon as the file changes, without waiting for the poll.
    public func applyBridgeIfChanged(now: Date = Date()) {
        guard isActive, enabledPlatforms.contains(.claude), !disconnectedPlatforms.contains(.claude),
              !inFlight.contains(.claude),
              let modified = ClaudeStatusLineBridge.latestModificationDate(of: claudeBridgeURLs),
              modified != lastBridgeModification else { return }
        lastBridgeModification = modified
        guard let bridged = freshBridgedClaude(now: now) else { return }
        snapshots[.claude] = merged(bridged, for: .claude, now: now)
        lastUpdatedAt = now
    }

    /// Drops the kept numbers and back-off of one platform, or of all of them.
    private func forgetRefreshHistory(_ platform: AIPlatform? = nil) {
        if let platform {
            if lastGood.removeValue(forKey: platform) != nil { persistLastGood() }
            failureStreak[platform] = nil
            rateLimitStreak[platform] = nil
            backoffUntil[platform] = nil
        } else {
            lastGood.removeAll()
            failureStreak.removeAll()
            rateLimitStreak.removeAll()
            backoffUntil.removeAll()
        }
    }

    /// When the platform will be asked again after a rate limit, or nil when it is not waiting.
    public func retryTime(for platform: AIPlatform, now: Date = Date()) -> Date? {
        guard let until = backoffUntil[platform], until > now else { return nil }
        return until
    }

    /// Drops the result of a fetch of `platform` that is still on the way.
    private func invalidateInFlight(_ platform: AIPlatform) {
        platformEpoch[platform, default: 0] += 1
        inFlight.remove(platform)
    }

    /// What the button next to a platform should do right now: an error is retried with a plain
    /// fetch, only a missing sign-in opens the sign-in flow.
    public func action(for platform: AIPlatform) -> UsagePlatformAction {
        UsagePlatformAction.forState(snapshot(for: platform).state)
    }

    public func applyCapturedSnapshot(_ snapshot: AIUsageSnapshot) {
        guard isActive else { return }
        snapshots[snapshot.platform] = merged(snapshot, for: snapshot.platform)
        lastUpdatedAt = Date()
    }

    public var isAgyInstalled: Bool { agyProvider.isCLIInstalled }

    public var isChatGPTInstalled: Bool { chatgptProvider.isChatGPTAppInstalled }

    public func connectAntigravity(english: Bool = false) async {
        guard isActive, !isAgyConnectInProgress else { return }
        // Without `agy` a sign-in terminal can only fail; check again instead (it may have just
        // been installed) and show what was found.
        guard agyProvider.launchCLISignIn(english: english) else {
            await refresh(.antigravity)
            return
        }
        isAgyConnectInProgress = true
        let gen = generation
        let epoch = agyConnectEpoch
        defer {
            if gen == generation && epoch == agyConnectEpoch { isAgyConnectInProgress = false }
        }
        // Poll `agy usage --json` up to 2 minutes while user signs in via Terminal
        for _ in 0..<Self.agyPollAttempts {
            try? await Task.sleep(nanoseconds: Self.agyPollSeconds * 1_000_000_000)
            guard gen == generation, epoch == agyConnectEpoch, isActive else { return }
            await refresh(.antigravity)
            if snapshot(for: .antigravity).state.isConnected { break }
        }
    }

    /// Stops waiting for the Terminal sign-in (e.g. the user closed the window). Nothing is
    /// signed out; the row shows its current state and Connect works again right away.
    public func cancelAntigravityConnect() {
        guard isAgyConnectInProgress else { return }
        agyConnectEpoch += 1
        isAgyConnectInProgress = false
    }

    public func connectGrokBot() async -> Bool {
        guard isActive, !isGrokAuthInProgress else { return false }
        isGrokAuthInProgress = true
        let task = Task { [grokProvider] in
            await grokProvider.startPKCELogin()
        }
        grokAuthTask = task
        let ok = await task.value
        // Only clear the state if a newer sign-in has not replaced this one meanwhile.
        if grokAuthTask == task {
            grokAuthTask = nil
            isGrokAuthInProgress = false
        }
        if ok && isActive {
            await refresh(.grokBot)
        }
        return ok
    }

    public func cancelGrokBotAuth() {
        grokAuthTask?.cancel()
        grokAuthTask = nil
        isGrokAuthInProgress = false
    }

    public func disconnectGrokBot() {
        // A refresh already on the way would otherwise write "connected" back a moment later.
        invalidateInFlight(.grokBot)
        forgetRefreshHistory(.grokBot)
        grokProvider.disconnect()
        snapshots[.grokBot] = AIUsageSnapshot(
            platform: .grokBot,
            state: .needsAuth(.grokSignIn),
            sourceName: "Cursor/Sand"
        )
    }

    public func disconnectGemini() async {
        invalidateInFlight(.gemini)
        forgetRefreshHistory(.gemini)
        await geminiProvider.disconnect()
        snapshots[.gemini] = AIUsageSnapshot(
            platform: .gemini,
            state: .needsAuth(.geminiSignIn),
            sourceName: "Gemini Web"
        )
    }

    /// Signs out of Muse (clears its WebKit records) and drops the hidden web view.
    public func disconnectMuse() async {
        // A refresh already on the way would otherwise write "connected" back a moment later.
        invalidateInFlight(.muse)
        forgetRefreshHistory(.muse)
        museProvider.tearDown()
        await museProvider.clearCookies()
        snapshots[.muse] = AIUsageSnapshot(
            platform: .muse,
            state: .needsAuth(.museSignIn),
            sourceName: "Muse Web"
        )
    }

    public func snapshot(for platform: AIPlatform) -> AIUsageSnapshot {
        snapshots[platform] ?? AIUsageSnapshot(platform: platform, state: .loading)
    }

    public static func formatReset(_ date: Date?, now: Date = Date()) -> ResetCountdown? {
        DateParsing.formatRelativeReset(date, now: now)
    }

    /// "just now" / "42s ago" / "3m ago" for the last refresh.
    public nonisolated static func updatedAgoText(since date: Date, now: Date = Date(), language: ResolvedLanguage) -> String {
        let secs = max(0, Int(now.timeIntervalSince(date)))
        if secs < 15 { return L10n.t("刚刚", "just now", language: language) }
        if secs < 60 { return L10n.t("\(secs)s 前", "\(secs)s ago", language: language) }
        return L10n.t("\(secs / 60)m 前", "\(secs / 60)m ago", language: language)
    }

    public nonisolated static func updatedAgoText(since date: Date, now: Date = Date(), english: Bool) -> String {
        updatedAgoText(since: date, now: now, language: english ? .english : .zhHans)
    }
}
