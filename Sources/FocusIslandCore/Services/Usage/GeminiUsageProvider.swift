import Foundation
import WebKit

/// Gemini usage. Loads gemini.google.com/usage in a hidden `WKWebView` that shares the default
/// WebKit data store (so the sign-in made in `GeminiSignInSheet` is reused), listens to the page's
/// own fetch/XHR responses through `networkInterceptorJS`, and falls back to reading percentages
/// from the page text. This depends on Google's page structure and may break when it changes.
/// The web view is released when the usage module is turned off (`tearDown`).
@MainActor
public final class GeminiUsageProvider: NSObject, WKNavigationDelegate {
    public static let usageURL = URL(string: "https://gemini.google.com/usage")!
    public static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// WebKit script message handler shared by the hidden fetcher, the sign-in window and the
    /// injected JavaScript below.
    public static let messageHandlerName = "geminiUsageCaptured"

    /// Second handler, for the interceptor's counters only (see `GeminiInterceptProbe`). A separate
    /// name keeps them from ever being parsed as a usage reply; the sign-in sheet does not register
    /// it, so there the script's post fails quietly inside its `try`.
    public static let diagnosticsHandlerName = "geminiUsageDiagnostics"

    /// Selector of the `<script>` elements the server streams Relay query results into
    /// (read by Gemini's own `serverPreloads` consumer before it would send any request).
    public static let relayPreloadSelector = #"script[type="application/json"][data-bg3-relay-preload]"#

    /// The usage page is a Relay "islands" page: `UsagePageQuery` is a preloadable query whose result
    /// the server streams into the HTML (`relayPreloadSelector` scripts and the
    /// `window.__BG3_RELAY_PRELOAD__` queue). Gemini's Relay network layer consumes those first and
    /// only calls `/_/BardChatUi/graphql/.../executeQuery` when the preload fails, so the fetch / XHR
    /// hooks alone usually see nothing. The script therefore also reads the preload payloads once
    /// the document is parsed (`DOMContentLoaded`) and again on `load`; only payloads that mention
    /// the usage query are posted, exactly like a captured reply.
    public static let networkInterceptorJS: String = """
    (function() {
      if (window.__tokenisleInstalled) return;
      window.__tokenisleInstalled = true;

      var diag = { candidates: 0, keywordHits: 0, paths: [], preloadScripts: 0, preloadGlobal: false, preloadPayloads: 0, preloadHits: 0 };

      function report() {
        try {
          window.webkit.messageHandlers.\(GeminiUsageProvider.diagnosticsHandlerName).postMessage(diag);
        } catch (e) {}
      }

      function isUsageText(text) {
        return typeof text === 'string' && (text.includes('getUsageInfo') || text.includes('GXU_FIVE_HOURLY') || text.includes('GXU_WEEKLY'));
      }

      function notifyIfUsage(text) {
        try {
          if (isUsageText(text)) {
            window.webkit.messageHandlers.\(GeminiUsageProvider.messageHandlerName).postMessage(text);
            return true;
          }
        } catch (e) {}
        return false;
      }

      function isCandidateURL(url) {
        return url.includes('executeQuery') || url.includes('BardChatUi') || url.includes('Usage');
      }

      function noteCandidate(url) {
        diag.candidates += 1;
        try {
          var path = new URL(url, location.href).pathname.slice(0, 80);
          if (diag.paths.length < 4 && diag.paths.indexOf(path) < 0) diag.paths.push(path);
        } catch (e) {}
        report();
      }

      function noteResponse(text) {
        if (notifyIfUsage(text)) { diag.keywordHits += 1; report(); }
      }

      const origFetch = window.fetch;
      window.fetch = async function(...args) {
        const res = await origFetch.apply(this, args);
        try {
          const url = (typeof args[0] === 'string') ? args[0] : (args[0] && args[0].url) || '';
          if (isCandidateURL(url)) {
            noteCandidate(url);
            res.clone().text().then(noteResponse).catch(() => {});
          }
        } catch (e) {}
        return res;
      };

      const origOpen = XMLHttpRequest.prototype.open;
      const origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(method, url) {
        this.__lnUrl = url || '';
        return origOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('load', function() {
          try {
            const url = String(this.__lnUrl || '');
            if (isCandidateURL(url)) noteCandidate(url);
            if (this.responseType === 'json') {
              if (this.response) noteResponse(JSON.stringify(this.response));
            } else if (this.responseType === '' || this.responseType === 'text') {
              noteResponse(this.responseText);
            }
          } catch (e) {}
        });
        return origSend.apply(this, arguments);
      };

      // Server-preloaded Relay results: `{expected:[…], events:[{id, kind:'next', payload}|{id, kind:'chunk', chunk}|…]}`.
      function preloadTexts() {
        var out = [];
        function take(obj, chunks) {
          if (!obj || !Array.isArray(obj.events)) return;
          obj.events.forEach(function(ev) {
            if (!ev) return;
            if (ev.kind === 'next' && ev.payload) out.push(JSON.stringify(ev.payload));
            else if (ev.kind === 'chunk' && typeof ev.chunk === 'string') chunks[ev.id] = (chunks[ev.id] || '') + ev.chunk;
          });
        }
        function flush(chunks) {
          Object.keys(chunks).forEach(function(id) {
            var s = chunks[id], i = s.indexOf('[');
            out.push(i >= 0 && i <= 37 ? s.slice(i) : s);
          });
        }
        try {
          var g = window.__BG3_RELAY_PRELOAD__;
          if (g && typeof g === 'object') { diag.preloadGlobal = true; var gc = {}; take(g, gc); flush(gc); }
        } catch (e) {}
        try {
          var nodes = document.querySelectorAll('\(GeminiUsageProvider.relayPreloadSelector)');
          diag.preloadScripts = nodes.length;
          var dc = {};
          nodes.forEach(function(el) { try { take(JSON.parse(el.textContent), dc); } catch (e) {} });
          flush(dc);
        } catch (e) {}
        return out;
      }

      function scanPreloads() {
        var texts = preloadTexts();
        diag.preloadPayloads = texts.length;
        var hits = 0;
        texts.forEach(function(t) { if (notifyIfUsage(t)) hits += 1; });
        diag.preloadHits = Math.max(diag.preloadHits, hits);
        report();
      }

      document.addEventListener('DOMContentLoaded', scanPreloads);
      window.addEventListener('load', scanPreloads);
    })();
    """

    /// Hides WebAuthn from the page at document start. A passkey prompt cannot complete in this
    /// app's `WKWebView` (it ends in a Bluetooth error), so Google Sign-In (`accounts.google.com`)
    /// and Meta Sign-In (`auth.meta.com`) are made to fall straight back to password + phone
    /// prompt / 2FA code.
    public static let disableWebAuthnJS: String = """
    (function() {
      try {
        Object.defineProperty(window, 'PublicKeyCredential', {
          value: undefined,
          configurable: true,
          writable: false
        });
      } catch (e) {
        try { delete window.PublicKeyCredential; } catch (_) {}
      }
      try {
        if (navigator.credentials) {
          Object.defineProperty(navigator, 'credentials', {
            value: undefined,
            configurable: true,
            writable: false
          });
        }
      } catch (e) {}
    })();
    """

    private var webView: WKWebView?
    /// Keeps the page visible to WebKit while it is read (see `HiddenWebViewHost`).
    private let host = HiddenWebViewHost()
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loadTimeoutTask: Task<Void, Never>?
    private var capturedSnapshot: AIUsageSnapshot?
    /// The main frame's latest interceptor counters for the running fetch (diagnostics only).
    private var probe = GeminiInterceptProbe()
    /// Bumped per fetch, so a fetch that was overtaken by a newer one does not tear down the web
    /// view the newer one is using.
    private var fetchGeneration: Int = 0

    public override init() {
        super.init()
    }

    public func fetchUsage() async -> AIUsageSnapshot {
        fetchGeneration += 1
        let myGeneration = fetchGeneration
        // Release the hidden web view (and its WebKit processes) as soon as this fetch is done.
        // The sign-in cookies stay in `WKWebsiteDataStore.default()`.
        defer {
            if myGeneration == fetchGeneration { tearDown() }
        }
        capturedSnapshot = nil
        probe = GeminiInterceptProbe()
        let snapshot = await readUsagePage()
        // One extra log line per fetch: how the interceptor fared, never page text or URLs' queries.
        if myGeneration == fetchGeneration {
            UsageDiagnostics.record(.gemini, Self.probeLogLine(probe, snapshot: snapshot))
        }
        return snapshot
    }

    private func readUsagePage() async -> AIUsageSnapshot {
        do {
            try await loadUsagePage()
            guard let wv = webView else {
                return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
            }

            let currentURL = wv.url?.absoluteString ?? ""
            if currentURL.contains("accounts.google.com") {
                return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
            }

            // Wait up to 8 seconds for the page's own GraphQL request to be captured
            for _ in 0..<40 {
                if let snap = capturedSnapshot {
                    return snap
                }
                if (wv.url?.absoluteString ?? "").contains("accounts.google.com") {
                    return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }

            if let snap = capturedSnapshot {
                return snap
            }

            // DOM fallback if rendered text contains usage percentages
            let domJS = "return document.body ? document.body.innerText : '';"
            if let text = try await wv.callAsyncJavaScript(domJS, arguments: [:], in: nil, contentWorld: .page) as? String {
                if Self.isSignInPageText(text) {
                    return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
                }
                if let fallback = Self.parseDOMUsageText(text) {
                    return fallback
                }
            }

            return AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiConnect), sourceName: "Gemini Web")
        } catch {
            return Self.failureSnapshot(for: error)
        }
    }

    /// The page could not be loaded (offline, the 20 s timeout, a DNS or TLS failure): that is an
    /// error a plain retry may fix, not a missing sign-in, so the button retries instead of opening
    /// the sign-in window.
    public nonisolated static func failureSnapshot(for error: Error) -> AIUsageSnapshot {
        AIUsageSnapshot(platform: .gemini, state: .error(.from(error)), sourceName: "Gemini Web")
    }

    private func loadUsagePage() async throws {
        if webView == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            let ucc = WKUserContentController()
            let script = WKUserScript(source: Self.networkInterceptorJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            ucc.addUserScript(script)
            ucc.add(WeakScriptMessageHandler(target: self), name: Self.messageHandlerName)
            ucc.add(WeakScriptMessageHandler(target: self), name: Self.diagnosticsHandlerName)
            config.userContentController = ucc

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 700), configuration: config)
            wv.customUserAgent = Self.safariUserAgent
            wv.navigationDelegate = self
            self.webView = wv
        }
        guard let wv = webView else { return }
        host.show(wv)
        loadTimeoutTask?.cancel()
        if let stale = loadContinuation {
            loadContinuation = nil
            stale.resume(throwing: CancellationError())
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.loadContinuation = cont
            self.loadTimeoutTask = Task { @MainActor [weak self] in
                // A cancelled timeout must stop here; otherwise it would fail the *next* load.
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                guard let self, !Task.isCancelled, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                self.webView?.stopLoading()
                pending.resume(throwing: URLError(.timedOut))
            }
            wv.load(URLRequest(url: Self.usageURL))
        }
    }

    /// The usage module was turned off: stop any page load and drop the hidden web view so
    /// nothing keeps running for it. A fetch still waiting on the page ends with an error.
    /// Signs out of Gemini by clearing Google / Gemini WebKit cookies and dropping the hidden web view.
    public func disconnect() async {
        tearDown()
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("google.com") || name.contains("gemini.google") || name.contains("gstatic.com") || name.contains("googleapis.com")
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
    }

    public func tearDown() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.diagnosticsHandlerName)
        webView = nil
        host.tearDown()
        capturedSnapshot = nil
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume()
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    /// Detects English and Chinese Google sign-in prompts when usage percentages are absent.
    public nonisolated static func isSignInPageText(_ text: String) -> Bool {
        guard !text.contains("%") else { return false }
        return text.localizedCaseInsensitiveContains("Sign in")
            || text.contains("登录")
            || text.contains("登入")
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public static func parseGraphQLResponse(_ rawData: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        var text = String(data: rawData, encoding: .utf8) ?? ""
        if text.hasPrefix(")]}'") {
            if let nl = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: nl)...])
            }
        }
        guard let cleanData = text.data(using: .utf8) else {
            throw NSError(domain: "GeminiUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 解析失败"])
        }
        let root = try JSONSerialization.jsonObject(with: cleanData)

        var pools: [[String: Any]] = []
        if let dict = root as? [String: Any],
           let dataObj = dict["data"] as? [String: Any],
           let viewer = dataObj["viewer"] as? [String: Any],
           let rpcs = viewer["rpcs"] as? [String: Any],
           let usageInfo = rpcs["getUsageInfo"] as? [String: Any],
           let directPools = usageInfo["pools"] as? [[String: Any]] {
            pools = directPools
        } else {
            collectPoolDicts(from: root, into: &pools)
        }

        var fiveHour: UsageWindow?
        var weekly: UsageWindow?

        for pool in pools {
            let kind = (pool["poolType"] as? String) ?? (pool["id"] as? String) ?? (pool["type"] as? String) ?? ""
            // Paid overage credits are not a usage window (the page shows them apart from 5h / weekly).
            if kind.contains("OVERAGE") { continue }
            guard let rawPct = pool["percentageUsed"] as? Double ?? (pool["percentageUsed"] as? Int).map(Double.init) else {
                continue
            }
            let normalized = rawPct <= 1.0 && rawPct > 0 ? rawPct * 100.0 : rawPct
            let resetDate = resetDate(ofPool: pool)

            if kind.contains("FIVE_HOURLY") {
                fiveHour = UsageWindow(label: "5h", usedPercent: normalized, resetsAt: resetDate)
            } else if kind.contains("WEEKLY") {
                weekly = UsageWindow(label: "7d", usedPercent: normalized, resetsAt: resetDate)
            } else if fiveHour == nil {
                fiveHour = UsageWindow(label: "5h", usedPercent: normalized, resetsAt: resetDate)
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw NSError(domain: "GeminiUsage", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到 GXU 配额池"])
        }

        return AIUsageSnapshot(
            platform: .gemini,
            primaryWindow: fiveHour ?? weekly,
            secondaryWindow: (fiveHour != nil) ? weekly : nil,
            state: .connected,
            updatedAt: now,
            sourceName: "Gemini Web"
        )
    }

    /// The page's own code reads `pool.gxu.windowRefreshesAt` (an ISO 8601 string); the top-level
    /// `windowRefreshesAt` is only a fallback for older replies.
    static func resetDate(ofPool pool: [String: Any]) -> Date? {
        if let gxu = pool["gxu"] as? [String: Any],
           let text = gxu["windowRefreshesAt"] as? String,
           let date = DateParsing.parseISO8601(text) {
            return date
        }
        return (pool["windowRefreshesAt"] as? String).flatMap(DateParsing.parseISO8601)
    }

    /// `probe … route=… resets=…` for `usage_diagnostics.log`. Paths only (no queries), counts only.
    public nonisolated static func probeLogLine(_ probe: GeminiInterceptProbe, snapshot: AIUsageSnapshot) -> String {
        let route: String
        switch snapshot.state {
        case .connected:
            if snapshot.sourceName == "Gemini Page" {
                route = "page"
            } else if probe.preloadHits > 0 && probe.keywordHits == 0 {
                route = "web(preload)"
            } else if probe.keywordHits > 0 {
                route = "web(network)"
            } else {
                route = "web"
            }
        case .needsAuth: route = "needsAuth"
        case .error: route = "error"
        case .loading: route = "loading"
        }
        var resets: [String] = []
        if snapshot.state.isConnected {
            for window in [snapshot.primaryWindow, snapshot.secondaryWindow].compactMap({ $0 }) where window.resetsAt != nil {
                resets.append(window.label)
            }
        }
        let paths = probe.paths.isEmpty ? "-" : probe.paths.joined(separator: ",")
        return "probe received=\(probe.received ? "yes" : "no") candidates=\(probe.candidates) paths=\(paths) keywordHits=\(probe.keywordHits) preloadScripts=\(probe.preloadScripts) preloadGlobal=\(probe.preloadGlobal ? "yes" : "no") preloadPayloads=\(probe.preloadPayloads) preloadHits=\(probe.preloadHits) route=\(route) resets=\(resets.isEmpty ? "none" : resets.joined(separator: "+"))"
    }

    private static func collectPoolDicts(from node: Any, into result: inout [[String: Any]]) {
        if let dict = node as? [String: Any] {
            if dict["percentageUsed"] != nil {
                result.append(dict)
            }
            for (_, v) in dict {
                collectPoolDicts(from: v, into: &result)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectPoolDicts(from: item, into: &result)
            }
        }
    }

    public static func parseDOMUsageText(_ text: String, now: Date = Date()) -> AIUsageSnapshot? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#) else {
            return nil
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        let values: [Double] = matches.compactMap { m in
            guard m.numberOfRanges > 1 else { return nil }
            return Double(nsText.substring(with: m.range(at: 1)))
        }
        guard let first = values.first else { return nil }
        let secondVal: Double? = values.count > 1 ? values[1] : nil
        return AIUsageSnapshot(
            platform: .gemini,
            primaryWindow: UsageWindow(label: "5h", usedPercent: first),
            secondaryWindow: secondVal.map { UsageWindow(label: "7d", usedPercent: $0) },
            state: .connected,
            updatedAt: now,
            sourceName: "Gemini Page"
        )
    }
}

extension GeminiUsageProvider: WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == Self.diagnosticsHandlerName {
            // Counters only; sub-frames run the same script and would overwrite the page's numbers.
            if message.frameInfo.isMainFrame, let counted = GeminiInterceptProbe(messageBody: message.body) {
                probe = counted
            }
            return
        }
        guard message.name == Self.messageHandlerName,
              let body = message.body as? String,
              let data = body.data(using: .utf8),
              let snap = try? Self.parseGraphQLResponse(data) else {
            return
        }
        capturedSnapshot = snap
    }
}

public final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    public init(target: WKScriptMessageHandler) {
        self.target = target
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// What `networkInterceptorJS` saw on the usage page, posted on `diagnosticsHandlerName`: request
/// counts, URL paths (no query strings) and preload counts. Never response text.
public struct GeminiInterceptProbe: Equatable, Sendable {
    /// False until the page's script reported at least once.
    public var received = false
    /// fetch / XHR requests whose URL passed the usage filter.
    public var candidates = 0
    /// Responses that mentioned the usage query and were posted.
    public var keywordHits = 0
    /// Up to 4 distinct candidate URL paths.
    public var paths: [String] = []
    /// `<script data-bg3-relay-preload>` elements found.
    public var preloadScripts = 0
    /// `window.__BG3_RELAY_PRELOAD__` was present.
    public var preloadGlobal = false
    /// Preload payloads read (one per `next` event or per chunked stream).
    public var preloadPayloads = 0
    /// Preload payloads that mentioned the usage query and were posted.
    public var preloadHits = 0

    public init() {}

    /// Reads the script's counters; `nil` for anything that is not its dictionary. Paths are cut to
    /// their part before `?` / `#` and to 80 characters, in case a page ever sends a full URL.
    public init?(messageBody: Any) {
        guard let dict = messageBody as? [String: Any] else { return nil }
        func int(_ key: String) -> Int {
            guard let n = dict[key] as? NSNumber else { return 0 }
            return max(0, n.intValue)
        }
        received = true
        candidates = int("candidates")
        keywordHits = int("keywordHits")
        preloadScripts = int("preloadScripts")
        preloadPayloads = int("preloadPayloads")
        preloadHits = int("preloadHits")
        preloadGlobal = (dict["preloadGlobal"] as? Bool) ?? false
        paths = ((dict["paths"] as? [Any]) ?? []).compactMap { $0 as? String }.prefix(4).map { raw in
            let cut = raw.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
            let path = String(cut.prefix(80)).replacingOccurrences(of: " ", with: "%20")
            return path.isEmpty ? "/" : path
        }
    }
}
