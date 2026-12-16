import Foundation
import TokenisleCore

/// Update check (1.1.1): version comparison, the 24 h throttle, release parsing and the checker
/// itself with a fake network.
extension TokenisleTestRunner {
    static func runUpdateCheckTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        let page = URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!

        // Version comparison
        check(SemanticVersion("1.1.1")! > SemanticVersion("1.1.0")!, "update: patch is compared")
        check(SemanticVersion("1.10.0")! > SemanticVersion("1.9.9")!, "update: numbers compare as numbers, not text")
        check(SemanticVersion("2.0.0")! > SemanticVersion("1.99.99")!, "update: major wins")
        check(SemanticVersion("v1.2.0") == SemanticVersion("1.2.0"), "update: leading v is ignored")
        check(SemanticVersion("1.2") == SemanticVersion("1.2.0"), "update: missing patch counts as 0")
        check(SemanticVersion("1.2.0-beta") == nil, "update: pre-release tag is not a version")
        check(SemanticVersion("latest") == nil && SemanticVersion("") == nil && SemanticVersion("1..2") == nil, "update: junk is rejected")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.2.0", url: page)?.version == "1.2.0", "update: newer release is offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.1.1", url: page) == nil, "update: same version is not offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.0.0", url: page) == nil, "update: older release is not offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v9.0.0", url: URL(string: "https://evil.example/x")!) == nil, "update: only a github.com page is accepted")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v9.0.0", url: URL(string: "http://github.com/x")!) == nil, "update: http page is refused")

        // Throttle
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: nil, now: t0), "update: first launch checks")
        check(!UpdateCheckPolicy.shouldCheck(lastSuccess: t0, lastAttempt: t0, now: t0.addingTimeInterval(3600 * 23)), "update: not again within 24 h")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: t0, lastAttempt: t0, now: t0.addingTimeInterval(3600 * 24 + 1)), "update: again after 24 h")
        check(!UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: t0, now: t0.addingTimeInterval(600)), "update: a failed attempt waits an hour")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: t0, now: t0.addingTimeInterval(3601)), "update: retry after a failed attempt")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: t0.addingTimeInterval(1000), lastAttempt: t0.addingTimeInterval(1000), now: t0), "update: a clock set back counts as due")

        // Environment switches
        check(UpdateCheckPolicy.isDisabled(environment: ["TOKENISLE_UPDATE_CHECK": "0"]), "update: env switch turns it off")
        check(!UpdateCheckPolicy.isDisabled(environment: [:]) && !UpdateCheckPolicy.isDisabled(environment: ["TOKENISLE_UPDATE_CHECK": "1"]), "update: on by default")
        check(UpdateCheckPolicy.currentVersion(bundleVersion: "1.1.1", environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "1.0.0"]) == "1.0.0", "update: fake version for demos")
        check(UpdateCheckPolicy.currentVersion(bundleVersion: "1.1.1", environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "junk"]) == "1.1.1", "update: bad fake version ignored")

        // Release JSON
        let good = Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0","draft":false,"prerelease":false}"#.utf8)
        check(UpdateCheckPolicy.parseRelease(good)?.tag == "v1.2.0", "update: release JSON parsed")
        check(UpdateCheckPolicy.parseRelease(Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/x/y","prerelease":true}"#.utf8)) == nil, "update: pre-release ignored")
        check(UpdateCheckPolicy.parseRelease(Data(#"{"message":"rate limit exceeded"}"#.utf8)) == nil, "update: rate-limit answer ignored")
        check(UpdateCheckPolicy.parseRelease(Data("not json".utf8)) == nil, "update: garbage ignored")

        // Setting default
        check(SurfaceSettings().autoCheckForUpdates, "update: automatic check is on by default")
        let oldFile = Data(#"{"showMenuBar":true}"#.utf8)
        check((try? JSONDecoder().decode(SurfaceSettings.self, from: oldFile))?.autoCheckForUpdates == true, "update: settings file from 1.1.0 keeps it on")
        var off = SurfaceSettings(); off.autoCheckForUpdates = false
        let roundTrip = (try? JSONEncoder().encode(off)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
        check(roundTrip?.autoCheckForUpdates == false, "update: the switch is saved")

        // The checker with a fake network (the main run loop is spun until the Task is done)
        final class Counter: @unchecked Sendable { var calls = 0; var agents: [String] = [] }
        func suite() -> UserDefaults {
            let name = "TokenisleUpdateTests-\(UUID().uuidString)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return d
        }
        func run(_ work: @escaping @MainActor () async -> Void) {
            var done = false
            Task { @MainActor in await work(); done = true }
            let limit = Date().addingTimeInterval(10)
            while !done && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            if !done { harness.check(false, "update: async test finished in time", file: #file, line: #line) }
        }
        let latest = Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0"}"#.utf8)
        run {
            let counter = Counter()
            var clock = t0
            let d = suite()
            let checker = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { clock }, fetch: { _, agent in
                counter.calls += 1; counter.agents.append(agent); return latest
            })
            check(checker.available == nil, "update: nothing known at first")
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 1 && checker.available?.version == "1.2.0", "update: launch check finds the newer release")
            check(counter.agents.first == "Tokenisle/1.1.1", "update: only the app version is sent as User-Agent")
            clock = t0.addingTimeInterval(3600 * 5)
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 1, "update: no second request within 24 h")
            let relaunched = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { clock }, fetch: { _, _ in counter.calls += 1; return latest })
            check(relaunched.available?.version == "1.2.0", "update: the known update is remembered across launches")
            clock = t0.addingTimeInterval(3600 * 25)
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 2, "update: checks again after 24 h")
            let manual = await checker.checkNow()
            check(manual == .updateAvailable(UpdateInfo(version: "1.2.0", url: URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!)) && counter.calls == 3, "update: manual check ignores the throttle")
        }
        run {
            let counter = Counter()
            let d = suite()
            let off = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in counter.calls += 1; return latest })
            await off.checkIfDue(enabled: false)
            check(counter.calls == 0, "update: switched off in settings, no request")
            let env = UpdateChecker(defaults: d, environment: ["TOKENISLE_UPDATE_CHECK": "0"], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in counter.calls += 1; return latest })
            await env.checkIfDue(enabled: true)
            check(counter.calls == 0, "update: switched off by environment, no request")
        }
        run {
            let d = suite()
            let same = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.2.0", now: { t0 }, fetch: { _, _ in latest })
            let r = await same.checkNow()
            check(r == .upToDate && same.available == nil, "update: manual check reports up to date")
            struct Offline: Error {}
            let down = UpdateChecker(defaults: suite(), environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in throw Offline() })
            await down.checkIfDue(enabled: true)
            check(down.available == nil, "update: network error is silent")
            check(await down.checkNow() == .failed, "update: manual check reports failure")
            let limited = UpdateChecker(defaults: suite(), environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in Data(#"{"message":"API rate limit exceeded"}"#.utf8) })
            check(await limited.checkNow() == .failed && limited.available == nil, "update: rate limit is silent")
            let fake = UpdateChecker(defaults: suite(), environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "1.0.0"], bundleVersion: "1.2.0", now: { t0 }, fetch: { _, _ in latest })
            check(await fake.checkNow() == .updateAvailable(UpdateInfo(version: "1.2.0", url: URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!)), "update: fake version shows the update state")
        }

        // Asset parsing, SHA-256 digest validation, and in-app updater safety checks
        let releaseWithAssets = Data(#"""
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.3.0",
          "body": "Notes here",
          "assets": [
            {
              "name": "Tokenisle-macOS.zip",
              "size": 4500000,
              "digest": "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
              "browser_download_url": "https://github.com/Nervousxixi/Tokenisle/releases/download/v1.3.0/Tokenisle-macOS.zip"
            },
            {
              "name": "Tokenisle-1.3.0-macOS.zip",
              "size": 4500123,
              "digest": "sha256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
              "browser_download_url": "https://github.com/Nervousxixi/Tokenisle/releases/download/v1.3.0/Tokenisle-1.3.0-macOS.zip"
            }
          ]
        }
        """#.utf8)
        let parsedAssets = UpdateCheckPolicy.parseRelease(releaseWithAssets)
        check(parsedAssets?.downloadURL?.lastPathComponent == "Tokenisle-1.3.0-macOS.zip", "updater: prefers versioned macOS zip asset")
        check(parsedAssets?.expectedSHA256 == String(repeating: "b", count: 64), "updater: parses and lowercases sha256 digest")
        check(parsedAssets?.assetSize == 4500123, "updater: parses asset size")
        check(parsedAssets?.releaseNotes == "Notes here", "updater: parses release notes")

        // Untrusted download URLs are rejected
        check(UpdateCheckPolicy.isTrustedDownloadURL(URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/download/v1.3.0/Tokenisle-1.3.0-macOS.zip")!), "updater: trusts official GitHub release zip")
        check(!UpdateCheckPolicy.isTrustedDownloadURL(URL(string: "https://evil.example/Tokenisle-1.3.0-macOS.zip")!), "updater: rejects non-GitHub download host")
        check(!UpdateCheckPolicy.isTrustedDownloadURL(URL(string: "http://github.com/Nervousxixi/Tokenisle/releases/download/v1.3.0/Tokenisle-1.3.0-macOS.zip")!), "updater: rejects http download URL")
        check(!UpdateCheckPolicy.isTrustedDownloadURL(URL(string: "https://github.com/someone/else/releases/download/v1.3.0/Tokenisle.zip")!), "updater: rejects other repo download URL")

        // Fallback SHA-256 extraction from release body
        let bodySHA = UpdateCheckPolicy.extractSHA256(fromBody: "Checksum:\n`2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824`")
        check(bodySHA == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "updater: extracts fallback SHA-256 from release body")

        // AppUpdater.sha256Hex on known vector ("hello")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleUpdaterTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let helloFile = tempDir.appendingPathComponent("hello.txt")
        try? Data("hello".utf8).write(to: helloFile)
        check((try? AppUpdater.sha256Hex(of: helloFile)) == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "updater: sha256Hex matches known vector")

        // AppUpdater.canReplaceInPlace safety guards
        if case .failure(.notRunningFromAppBundle) = AppUpdater.canReplaceInPlace(bundleURL: URL(fileURLWithPath: "/Applications/NotAnApp")) {
            check(true, "updater: rejects non-.app bundle")
        } else {
            check(false, "updater: rejects non-.app bundle")
        }
        if case .failure(.appTranslocated) = AppUpdater.canReplaceInPlace(bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/Tokenisle.app")) {
            check(true, "updater: rejects AppTranslocation path")
        } else {
            check(false, "updater: rejects AppTranslocation path")
        }
        if case .failure(.targetDirectoryNotWritable("/Applications")) = AppUpdater.canReplaceInPlace(bundleURL: URL(fileURLWithPath: "/Applications/Tokenisle.app"), isWritable: { _ in false }) {
            check(true, "updater: rejects read-only target directory")
        } else {
            check(false, "updater: rejects read-only target directory")
        }
        if case .success = AppUpdater.canReplaceInPlace(bundleURL: URL(fileURLWithPath: "/Applications/Tokenisle.app"), isWritable: { _ in true }) {
            check(true, "updater: accepts writable .app bundle")
        } else {
            check(false, "updater: accepts writable .app bundle")
        }

        // AppUpdater.validateExtractedApp checks
        func makeMockApp(name: String, bundleID: String, version: String, withExecutable: Bool) -> URL {
            let app = tempDir.appendingPathComponent(name)
            let contents = app.appendingPathComponent("Contents")
            let macOS = contents.appendingPathComponent("MacOS")
            try? FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleShortVersionString": version
            ]
            let plistData = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try? plistData.write(to: contents.appendingPathComponent("Info.plist"))
            if withExecutable {
                let exec = macOS.appendingPathComponent("Tokenisle")
                try? Data("#!/bin/sh\n".utf8).write(to: exec)
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
            }
            return app
        }

        let validMock = makeMockApp(name: "Valid.app", bundleID: AppUpdater.expectedBundleIdentifier, version: "1.3.0", withExecutable: true)
        check(AppUpdater.validateExtractedApp(at: validMock, currentVersion: "1.2.2") == .success("1.3.0"), "updater: validates valid newer .app bundle")

        let wrongIDMock = makeMockApp(name: "WrongID.app", bundleID: "com.evil.Fake", version: "1.3.0", withExecutable: true)
        if case .failure(.invalidAppBundle) = AppUpdater.validateExtractedApp(at: wrongIDMock, currentVersion: "1.2.2") {
            check(true, "updater: rejects wrong bundle ID")
        } else {
            check(false, "updater: rejects wrong bundle ID")
        }

        let olderMock = makeMockApp(name: "Older.app", bundleID: AppUpdater.expectedBundleIdentifier, version: "1.2.2", withExecutable: true)
        if case .failure(.invalidAppBundle) = AppUpdater.validateExtractedApp(at: olderMock, currentVersion: "1.2.2") {
            check(true, "updater: rejects non-newer version")
        } else {
            check(false, "updater: rejects non-newer version")
        }

        let noExecMock = makeMockApp(name: "NoExec.app", bundleID: AppUpdater.expectedBundleIdentifier, version: "1.3.0", withExecutable: false)
        if case .failure(.invalidAppBundle) = AppUpdater.validateExtractedApp(at: noExecMock, currentVersion: "1.2.2") {
            check(true, "updater: rejects missing executable")
        } else {
            check(false, "updater: rejects missing executable")
        }
    }
}
