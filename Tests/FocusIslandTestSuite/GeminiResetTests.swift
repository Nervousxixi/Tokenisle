import Foundation
import TokenisleCore

/// 058: Gemini reset times. The usage page's own code reads `pool.gxu.windowRefreshesAt`, so the
/// parser reads that first and the old top-level field second. Also covers the server-preload read
/// in `networkInterceptorJS` and the `probe …` diagnostics line. All data here is made up.
extension TokenisleTestRunner {
    static func runGeminiResetTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        func close(_ a: Double?, _ b: Double, _ eps: Double = 0.01) -> Bool {
            guard let a else { return false }
            return abs(a - b) < eps
        }
        func parse(_ json: String) -> AIUsageSnapshot? {
            try? GeminiUsageProvider.parseGraphQLResponse(Data(json.utf8))
        }
        func date(_ iso: String) -> Date {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: iso)!
        }
        func same(_ a: Date?, _ b: Date) -> Bool {
            guard let a else { return false }
            return abs(a.timeIntervalSince(b)) < 0.001
        }

        // MARK: Reset time location

        // Shape of the page's Relay reply (query `UsagePageQuery`; `getUsageInfo` sits under an aliased `checkStatus`).
        let nested = #"""
        {"data":{"viewer":{"usage_limits":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER_X","pools":[
          {"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.25,"remainingCredits":null,"gxu":{"windowRefreshesAt":"2030-01-02T03:04:05Z"}},
          {"poolType":"GXU_WEEKLY","percentageUsed":0.5,"remainingCredits":null,"gxu":{"windowRefreshesAt":"2030-01-08T00:00:00.123Z"}}
        ]}}}}}}
        """#
        let n = parse(nested)
        check(n?.state.isConnected == true && n?.sourceName == "Gemini Web", "Gemini gxu: nested reply parses")
        check(n?.primaryWindow?.label == "5h" && close(n?.primaryWindow?.usedPercent, 25), "Gemini gxu: 5h 0.25 → 25%")
        check(n?.secondaryWindow?.label == "7d" && close(n?.secondaryWindow?.usedPercent, 50), "Gemini gxu: weekly 0.5 → 50%")
        check(same(n?.primaryWindow?.resetsAt, date("2030-01-02T03:04:05Z")), "Gemini gxu: 5h reset read from gxu.windowRefreshesAt")
        check(same(n?.secondaryWindow?.resetsAt, date("2030-01-08T00:00:00Z").addingTimeInterval(0.123)), "Gemini gxu: weekly reset with fractional seconds")

        let topOnly = parse(#"{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.1,"windowRefreshesAt":"2030-02-01T10:00:00Z"},{"poolType":"GXU_WEEKLY","percentageUsed":0.2,"windowRefreshesAt":"2030-02-05T10:00:00.5Z"}]}"#)
        check(same(topOnly?.primaryWindow?.resetsAt, date("2030-02-01T10:00:00Z")), "Gemini: a top-level windowRefreshesAt still works (5h)")
        check(same(topOnly?.secondaryWindow?.resetsAt, date("2030-02-05T10:00:00Z").addingTimeInterval(0.5)), "Gemini: a top-level windowRefreshesAt still works (weekly)")

        let both = parse(#"{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.3,"windowRefreshesAt":"2030-03-01T00:00:00Z","gxu":{"windowRefreshesAt":"2030-03-01T05:00:00Z"}}]}"#)
        check(same(both?.primaryWindow?.resetsAt, date("2030-03-01T05:00:00Z")), "Gemini: gxu wins over the top-level field")

        let badNested = parse(#"{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.3,"windowRefreshesAt":"2030-03-01T00:00:00Z","gxu":{"windowRefreshesAt":"soon"}}]}"#)
        check(same(badNested?.primaryWindow?.resetsAt, date("2030-03-01T00:00:00Z")), "Gemini: an unreadable gxu time falls back to the top-level one")

        let none = parse(#"{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.4,"gxu":{}},{"poolType":"GXU_WEEKLY","percentageUsed":0.6,"gxu":null}]}"#)
        check(none?.state.isConnected == true && none?.primaryWindow?.resetsAt == nil && none?.secondaryWindow?.resetsAt == nil, "Gemini: no reset time anywhere → nil, no crash")
        check(close(none?.primaryWindow?.usedPercent, 40) && close(none?.secondaryWindow?.usedPercent, 60), "Gemini: fractions still become percent without reset times")

        let nanos = parse(#"{"pools":[{"poolType":"GXU_WEEKLY","percentageUsed":1,"gxu":{"windowRefreshesAt":"2030-04-01T00:00:00.123456789Z"}}]}"#)
        check(nanos?.primaryWindow?.resetsAt != nil && close(nanos?.primaryWindow?.usedPercent, 100), "Gemini: nanosecond timestamps parse; 1 (fraction) is 100%")

        // Paid overage credits are not a usage window, wherever they appear.
        let overage = parse(#"{"pools":[{"poolType":"OVERAGE_CREDITS","percentageUsed":0.9},{"poolType":"GXU_WEEKLY","percentageUsed":0.2,"gxu":{"windowRefreshesAt":"2030-01-08T00:00:00Z"}}]}"#)
        check(overage?.primaryWindow?.label == "7d" && close(overage?.primaryWindow?.usedPercent, 20) && overage?.secondaryWindow == nil, "Gemini: overage credits do not take the 5h slot")
        check(parse(#"{"pools":[{"poolType":"OVERAGE_CREDITS","percentageUsed":0.9}]}"#) == nil, "Gemini: overage credits alone are not usage")

        // Server-preload stream (chunked `)]}'` + JSON array of payloads), as the script hands it over.
        let chunkedArray = "[" + nested + "]"
        let fromChunks = parse(chunkedArray)
        check(same(fromChunks?.primaryWindow?.resetsAt, date("2030-01-02T03:04:05Z")) && close(fromChunks?.secondaryWindow?.usedPercent, 50), "Gemini: a preload stream's JSON array parses like a single reply")

        // MARK: Interceptor script

        let js = GeminiUsageProvider.networkInterceptorJS
        check(js.contains(GeminiUsageProvider.relayPreloadSelector) && js.contains("data-bg3-relay-preload"), "interceptor reads the server-preload scripts")
        check(js.contains("__BG3_RELAY_PRELOAD__"), "interceptor reads the global preload queue")
        check(js.contains("DOMContentLoaded") && js.contains("'load'"), "interceptor scans the preloads when the document is parsed and on load")
        check(js.contains("messageHandlers.\(GeminiUsageProvider.diagnosticsHandlerName)") && js.contains("messageHandlers.\(GeminiUsageProvider.messageHandlerName)"), "interceptor posts usage and counters on separate handlers")
        check(GeminiUsageProvider.diagnosticsHandlerName != GeminiUsageProvider.messageHandlerName, "the counters handler is not the usage handler")
        check(js.contains("executeQuery") && js.contains("BardChatUi") && js.contains("getUsageInfo"), "interceptor keeps the original URL and keyword filters")
        check(js.contains(".pathname"), "interceptor records URL paths only")
        check(!js.contains("document.cookie") && !js.contains("innerText") && !js.contains("localStorage"), "interceptor never reads cookies, storage or page text")

        // MARK: Probe message and log line

        check(GeminiInterceptProbe(messageBody: "{\"pools\":[]}") == nil, "a string body is not a probe (usage replies never land there)")
        check(GeminiInterceptProbe(messageBody: [1, 2]) == nil, "an array body is not a probe")
        let body: [String: Any] = [
            "candidates": NSNumber(value: 3), "keywordHits": NSNumber(value: 0),
            "paths": ["/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery?x=1", "/usage#top", 7, String(repeating: "a", count: 200)],
            "preloadScripts": NSNumber(value: 2), "preloadGlobal": true,
            "preloadPayloads": NSNumber(value: 4), "preloadHits": NSNumber(value: 1)
        ]
        let p = GeminiInterceptProbe(messageBody: body)
        check(p?.received == true && p?.candidates == 3 && p?.keywordHits == 0 && p?.preloadScripts == 2 && p?.preloadGlobal == true && p?.preloadPayloads == 4 && p?.preloadHits == 1, "probe counters read")
        check(p?.paths == ["/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery", "/usage", String(repeating: "a", count: 80)], "probe paths: no query, no fragment, capped, non-strings dropped")
        let negative = GeminiInterceptProbe(messageBody: ["candidates": NSNumber(value: -5)])
        check(negative?.candidates == 0 && negative?.paths == [], "probe: negative counts clamp to 0")

        let now = date("2030-01-01T00:00:00Z")
        let web = AIUsageSnapshot(platform: .gemini, primaryWindow: UsageWindow(label: "5h", usedPercent: 25, resetsAt: now), secondaryWindow: UsageWindow(label: "7d", usedPercent: 50, resetsAt: now), state: .connected, updatedAt: now, sourceName: "Gemini Web")
        let line = GeminiUsageProvider.probeLogLine(p!, snapshot: web)
        check(line.hasPrefix("probe received=yes candidates=3 "), "log line starts with the probe counts")
        check(line.contains("route=web(preload)") && line.contains("resets=5h+7d"), "log line: preload capture with both reset times")
        check(!line.contains("?x=1") && !line.contains("#top"), "log line has no query strings")

        var network = GeminiInterceptProbe()
        network.received = true
        network.keywordHits = 1
        check(GeminiUsageProvider.probeLogLine(network, snapshot: web).contains("route=web(network)"), "log line: network capture")

        let page = AIUsageSnapshot(platform: .gemini, primaryWindow: UsageWindow(label: "5h", usedPercent: 42), secondaryWindow: nil, state: .connected, updatedAt: now, sourceName: "Gemini Page")
        let pageLine = GeminiUsageProvider.probeLogLine(GeminiInterceptProbe(), snapshot: page)
        check(pageLine.contains("received=no") && pageLine.contains("paths=-") && pageLine.contains("route=page") && pageLine.contains("resets=none"), "log line: page-text fallback has no reset times")

        let auth = AIUsageSnapshot(platform: .gemini, state: .needsAuth(.geminiSignIn), sourceName: "Gemini Web")
        check(GeminiUsageProvider.probeLogLine(GeminiInterceptProbe(), snapshot: auth).contains("route=needsAuth resets=none"), "log line: signed out")
        check(GeminiUsageProvider.probeLogLine(GeminiInterceptProbe(), snapshot: GeminiUsageProvider.failureSnapshot(for: URLError(.timedOut))).contains("route=error"), "log line: load error")
    }
}
