import Foundation
import CoreGraphics
import SwiftUI
import TokenisleCore

/// Checks for Core code that no other group reached, ordered by risk — persisted-file
/// decoding and migration, geometry on several screen sizes and external displays, the usage
/// parsers fed malformed input, bilingual time text, and the settings repair rules.
/// Everything runs in throw-away temp directories; no real data, no keychain.
extension TokenisleTestRunner {
    static func runCoverageGapTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        func tempDir() -> URL {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        func hasCJK(_ s: String) -> Bool { s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
        func close(_ a: Double?, _ b: Double, _ eps: Double = 0.01) -> Bool {
            guard let a else { return false }
            return abs(a - b) < eps
        }
        let iso = ISO8601DateFormatter()

        // MARK: 1. Persistence: decoding and migration

        // Single records decode field by field.
        do {
            let dec = JSONDecoder()
            let tag = try? dec.decode(StudyTag.self, from: Data(#"{"id":"6F1B3C1E-0000-4000-8000-000000000009","name":"Bio"}"#.utf8))
            check(tag?.name == "Bio" && tag?.colorHex == StudyTag.defaultColorHex, "a tag without a color gets the default blue")
            let badColor = try? dec.decode(StudyTag.self, from: Data(#"{"id":"6F1B3C1E-0000-4000-8000-000000000009","name":"Bio","colorHex":7}"#.utf8))
            check(badColor?.colorHex == StudyTag.defaultColorHex, "a tag color of the wrong type falls back to the default")
            check((try? dec.decode(StudyTag.self, from: Data(#"{"name":"NoID"}"#.utf8))) == nil, "a tag without an id is rejected (LossyArray then skips it)")

            let bare = try? dec.decode(CompletedSession.self, from: Data(#"{"durationSeconds":600,"endedAt":786000000}"#.utf8))
            check(bare?.tagName == "Study" && bare?.mode == .pomodoro && bare?.tagId == nil, "a session with only duration and end time still loads with defaults")
            check((try? dec.decode(CompletedSession.self, from: Data(#"{"durationSeconds":600}"#.utf8))) == nil, "a session without an end time is rejected")
            check((try? dec.decode(CompletedSession.self, from: Data(#"{"durationSeconds":"600","endedAt":786000000}"#.utf8))) == nil, "a session whose duration is not a number is rejected")

            let mixedSettings = try? dec.decode(TimerSettings.self, from: Data(#"{"focusMinutes":"fifty","shortBreakMinutes":7,"soundEnabled":"yes","notificationsEnabled":false}"#.utf8))
            check(mixedSettings == TimerSettings(focusMinutes: 25, shortBreakMinutes: 7, notificationsEnabled: false), "timer settings fall back per field on wrong types")
            check((try? dec.decode(TimerSettings.self, from: Data("{}".utf8))) == TimerSettings(), "empty timer settings are the defaults")

            let lossy = try? dec.decode(LossyArray<Int>.self, from: Data(#"[1,"x",[1,[2]],{"a":[1,{"b":null}]},null,true,3]"#.utf8))
            check(lossy?.elements == [1, 3] && lossy?.droppedCount == 5, "LossyArray steps over nested arrays, objects, null and wrong types")
            check((try? dec.decode(LossyArray<Int>.self, from: Data("[]".utf8)))?.droppedCount == 0, "an empty array drops nothing")

            let state = try? dec.decode(TimerStore.PersistedState.self, from: Data(#"{"mode":"warp","phase":"nap","tags":[{"name":"x"}],"sessions":[{"durationSeconds":60,"endedAt":786000000},{"oops":1}],"selectedTagId":"not-a-uuid"}"#.utf8))
            check(state?.mode == .pomodoro && state?.phase == .focus && state?.selectedTagId == nil, "unknown mode / phase / bad selected id fall back")
            check(state?.tags.isEmpty == true && state?.sessions.count == 1 && state?.droppedEntryCount == 2, "skipped tags and sessions are counted as dropped")
            let nulls = try? dec.decode(TimerStore.PersistedState.self, from: Data(#"{"tags":null,"sessions":null}"#.utf8))
            check(nulls?.droppedEntryCount == 0, "explicit null lists are not counted as data loss")
            let wrongType = try? dec.decode(TimerStore.PersistedState.self, from: Data(#"{"tags":{"a":1},"sessions":7}"#.utf8))
            check(wrongType?.droppedEntryCount == 2, "lists of the wrong type are counted as data loss (so a copy is kept)")
        }

        // TimerStore: tags from disk, selected tag, full save -> reload round trip.
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let json = #"{"tags":[{"id":"6F1B3C1E-0000-4000-8000-000000000009","name":"Keep"},{"name":"noid"}],"selectedTagId":"6F1B3C1E-0000-4000-8000-000000000009"}"#
            try? Data(json.utf8).write(to: paths.timerStateURL)
            let store = TimerStore(paths: paths, enableSystemAlerts: false)
            check(store.tags.map(\.name) == ["Keep"] && store.currentTag?.name == "Keep", "good tags load next to an unreadable one, selection kept")
            check(store.loadBackupURL != nil && FileManager.default.fileExists(atPath: paths.timerStateURL.path), "a file with a skipped tag is copied aside and left in place")
        }
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            try? Data(#"{"tags":[],"selectedTagId":"6F1B3C1E-0000-4000-8000-0000000000FF"}"#.utf8).write(to: paths.timerStateURL)
            let store = TimerStore(paths: paths, enableSystemAlerts: false)
            check(store.tags == StudyTag.defaultTags, "an empty tag list restores the default tags")
            check(store.currentTag == StudyTag.defaultTags.first, "a selected tag that no longer exists falls back to the first tag")
            check(store.loadBackupURL == nil, "an empty tag list is not data loss")
        }
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let first = TimerStore(paths: paths, enableSystemAlerts: false)
            let bio = first.addTag(name: "  Bio  ", colorHex: "#10B981")
            check(bio?.name == "Bio", "tag names are trimmed")
            check(first.addTag(name: "   ", colorHex: "#10B981") == nil, "a blank tag name is refused")
            first.setMode(.stopwatch)
            let session = CompletedSession(tagId: bio?.id, tagName: "Bio", mode: .stopwatch, durationSeconds: 1234, endedAt: Date(timeIntervalSinceReferenceDate: 786_000_000))
            first.sessions = [session]
            var custom = first.settings
            custom.focusMinutes = 50
            custom.soundEnabled = false
            first.updateSettings(custom)
            first.saveState()

            let second = TimerStore(paths: paths, enableSystemAlerts: false)
            check(second.tags == first.tags && second.selectedTagId == bio?.id, "tags and the selected tag survive a relaunch")
            check(second.mode == .stopwatch && second.sessions == [session], "mode and history survive a relaunch")
            check(second.settings.focusMinutes == 50 && !second.settings.soundEnabled, "timer settings survive a relaunch")
            check(second.loadBackupURL == nil, "a file written by the app reloads cleanly")
        }

        // Play / pause toggle on an injected clock, and the hotkey status object.
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var clock: TimeInterval = 1000
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false, monotonicNow: { clock })
            store.togglePlayPause()
            check(store.isRunning, "toggle starts a stopped timer")
            clock += 90
            store.togglePlayPause()
            check(!store.isRunning && store.elapsedSeconds == 90, "toggle pauses and keeps the elapsed time")
            clock += 500
            check(store.elapsedSeconds == 90, "a paused timer does not advance")
            store.togglePlayPause()
            clock += 10
            store.togglePlayPause()
            check(store.elapsedSeconds == 100 && store.remainingSeconds == store.totalPhaseDuration - 100, "a resumed run adds on to the paused time")
            store.reset()

            let status = HotkeyRegistrationStatus()
            check(status.problems.isEmpty, "no hotkey problems at start")
            status.update([.toggleTimer: .duplicate])
            check(status.problems == [.toggleTimer: .duplicate], "hotkey problems are stored")
            status.update([:])
            check(status.problems.isEmpty, "clearing hotkey problems")
        }

        // JSONFileStore edges.
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let nested = dir.appendingPathComponent("a/b/c.json")
            check(JSONFileStore.save([1, 2, 3], to: nested), "save creates missing directories")
            check(JSONFileStore.load([Int].self, from: nested).value == [1, 2, 3], "save -> load round trip")

            let blocker = dir.appendingPathComponent("file")
            try? Data("x".utf8).write(to: blocker)
            check(!JSONFileStore.save([1], to: blocker.appendingPathComponent("inner.json")), "save reports failure when the directory cannot be created")

            let name = JSONFileStore.corruptBackupURL(for: dir.appendingPathComponent("x.json")).lastPathComponent
            check(name.range(of: #"^x\.json\.corrupt-\d{8}-\d{6}$"#, options: .regularExpression) != nil, "backup name is <file>.corrupt-yyyyMMdd-HHmmss")

            let wrong = dir.appendingPathComponent("wrong.json")
            try? Data(#""text""#.utf8).write(to: wrong)
            if case .corrupt(let backup) = JSONFileStore.load(Int.self, from: wrong) {
                check(backup != nil && !FileManager.default.fileExists(atPath: wrong.path), "valid JSON of the wrong type is moved aside as corrupt")
            } else {
                check(false, "valid JSON of the wrong type is moved aside as corrupt")
            }

            let keep = dir.appendingPathComponent("keep.json")
            try? Data("[1]".utf8).write(to: keep)
            let copy = JSONFileStore.copyAside(keep)
            check(copy != nil && FileManager.default.fileExists(atPath: keep.path), "copyAside leaves the original in place")
            check(copy.flatMap { try? Data(contentsOf: $0) } == Data("[1]".utf8), "copyAside keeps identical bytes")
            check(JSONFileStore.copyAside(dir.appendingPathComponent("nope.json")) == nil, "copyAside of a missing file reports nil")
            check(JSONFileStore.backUpCorruptFile(at: dir.appendingPathComponent("nope.json")) == nil, "backing up a missing file reports nil")

            let paths = PersistencePaths(baseDirectory: dir)
            let urls = [paths.timerStateURL, paths.themeConfigURL, paths.surfaceSettingsURL, paths.hudStateURL]
            check(Set(urls.map(\.lastPathComponent)) == ["timer_state.json", "theme_config.json", "surface_settings.json", "hud_state.json"], "the four data files keep their names")
            check(urls.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL }, "all data files live in the base directory")
        }

        // ThemeManager: theme migration, palette helpers, settings repair on save and reload.
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let customPalette = PaletteConfig(surfaceTint: RGBAColor(hex: "#112233"), accent: RGBAColor(hex: "#445566"), glow: RGBAColor(hex: "#778899"), glassOpacity: 0.6, glowIntensity: 0.3)

            let v1 = ThemeConfig(configVersion: 1, appearance: .dark, lightPalette: customPalette, darkPalette: customPalette)
            _ = JSONFileStore.save(v1, to: paths.themeConfigURL)
            let migrated = ThemeManager(paths: paths).theme
            check(migrated.configVersion == 2 && migrated.appearance == .dark, "a v1 theme is migrated to v2 and keeps its appearance")
            check(migrated.lightPalette == .defaultLight && migrated.darkPalette == .defaultDark, "a v1 theme gets the v2 default palettes")

            let noVersion = ThemeConfig(configVersion: nil, appearance: .light, lightPalette: customPalette, darkPalette: customPalette)
            _ = JSONFileStore.save(noVersion, to: paths.themeConfigURL)
            check(ThemeManager(paths: paths).theme.lightPalette == .defaultLight, "a theme without a version is treated as v1")

            let v2 = ThemeConfig(configVersion: 2, appearance: .light, lightPalette: customPalette, darkPalette: .defaultDark)
            _ = JSONFileStore.save(v2, to: paths.themeConfigURL)
            check(ThemeManager(paths: paths).theme == v2, "a v2 theme keeps the user's palette")

            // Per-field resilient ThemeConfig decoding: one invalid field falls back without wiping other fields.
            let encodedCustomLight = String(data: try! JSONEncoder().encode(customPalette), encoding: .utf8)!
            let badAppearanceJSON = Data(#"{"configVersion":2,"appearance":"neon","lightPalette":\#(encodedCustomLight)}"#.utf8)
            let decodedBadAppearance = try? JSONDecoder().decode(ThemeConfig.self, from: badAppearanceJSON)
            check(
                decodedBadAppearance?.appearance == .system
                    && decodedBadAppearance?.lightPalette == customPalette
                    && decodedBadAppearance?.darkPalette == .defaultDark,
                "invalid ThemeConfig appearance falls back to system while preserving lightPalette"
            )
            let badDarkPaletteJSON = Data(#"{"configVersion":2,"appearance":"light","darkPalette":"broken"}"#.utf8)
            let decodedBadDark = try? JSONDecoder().decode(ThemeConfig.self, from: badDarkPaletteJSON)
            check(
                decodedBadDark?.appearance == .light && decodedBadDark?.darkPalette == .defaultDark,
                "corrupt ThemeConfig darkPalette falls back to default while preserving appearance"
            )
            check((try? JSONDecoder().decode(ThemeConfig.self, from: Data("[]".utf8))) == nil, "non-object ThemeConfig JSON still throws")

            // Hand-edited out-of-range palette values are clamped like the initializer does.
            var raw = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(PaletteConfig.defaultDark))) as? [String: Any] ?? [:]
            raw["glassOpacity"] = 5.0
            raw["glowIntensity"] = -2.0
            let edited = (try? JSONSerialization.data(withJSONObject: raw)).flatMap { try? JSONDecoder().decode(PaletteConfig.self, from: $0) }
            check(edited?.glassOpacity == 0.98 && edited?.glowIntensity == 0.0, "palette values read from disk are clamped to the valid range")
            check(edited?.accent == PaletteConfig.defaultDark.accent, "clamping on load keeps the colors")
            let roundTrip = (try? JSONEncoder().encode(customPalette)).flatMap { try? JSONDecoder().decode(PaletteConfig.self, from: $0) }
            check(roundTrip == customPalette, "a valid palette round-trips unchanged")

            // Hand-edited color components are clamped to 0...1; in-range values read back exactly.
            let wild = try? JSONDecoder().decode(RGBAColor.self, from: Data(#"{"r":-0.5,"g":1.7,"b":0.25,"a":3}"#.utf8))
            check(wild == RGBAColor(r: 0, g: 1, b: 0.25, a: 1), "color components read from disk are clamped to 0...1")
            check(wild.map { (0...1).contains($0.relativeLuminance) } == true, "a clamped color keeps its luminance in range")
            let exact = RGBAColor(r: 0, g: 1.0 / 3.0, b: 0.123456789, a: 1)
            let exactBack = (try? JSONEncoder().encode(exact)).flatMap { try? JSONDecoder().decode(RGBAColor.self, from: $0) }
            check(exactBack == exact && exactBack?.g == 1.0 / 3.0, "a valid color round-trips bit for bit")
            check((try? JSONDecoder().decode(RGBAColor.self, from: Data(#"{"r":0.1,"g":0.2,"b":0.3}"#.utf8))) == nil, "a color without alpha is still rejected")
            var rawTint = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(PaletteConfig.defaultLight))) as? [String: Any] ?? [:]
            rawTint["accent"] = ["r": 2.0, "g": -1.0, "b": 0.5, "a": 1.0]
            let tinted = (try? JSONSerialization.data(withJSONObject: rawTint)).flatMap { try? JSONDecoder().decode(PaletteConfig.self, from: $0) }
            check(tinted?.accent == RGBAColor(r: 1, g: 0, b: 0.5, a: 1) && tinted?.glow == PaletteConfig.defaultLight.glow, "a palette with an out-of-range color is clamped, other colors kept")
        }
        do {
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let manager = ThemeManager(paths: paths)

            manager.theme.appearance = .dark
            check(manager.effectiveIsDark && manager.preferredColorScheme == .dark && manager.activePalette == manager.theme.darkPalette, "dark appearance uses the dark palette")
            manager.updateActivePalette { $0.glassOpacity = 0.6 }
            check(manager.theme.darkPalette.glassOpacity == 0.6 && manager.theme.lightPalette == .defaultLight, "editing in dark mode changes only the dark palette")
            manager.resetCurrentPaletteToDefault()
            check(manager.theme.darkPalette == .defaultDark, "reset current palette (dark)")

            manager.theme.appearance = .light
            check(!manager.effectiveIsDark && manager.preferredColorScheme == .light && manager.activePalette == manager.theme.lightPalette, "light appearance uses the light palette")
            manager.updateActivePalette { $0.glowIntensity = 0.1 }
            check(manager.theme.lightPalette.glowIntensity == 0.1 && manager.theme.darkPalette == .defaultDark, "editing in light mode changes only the light palette")
            manager.theme.appearance = .dark
            manager.updateActivePalette { $0.glowIntensity = 0.2 }
            manager.resetAllPalettesToDefault()
            check(manager.theme.lightPalette == .defaultLight && manager.theme.darkPalette == .defaultDark, "reset all palettes")

            manager.theme.appearance = .system
            manager.updateSystemIsDark(true)
            check(manager.effectiveIsDark, "system appearance follows the system (dark)")
            manager.updateSystemIsDark(false)
            check(!manager.effectiveIsDark, "system appearance follows the system (light)")

            var off = manager.surfaces
            off.showMenuBar = false
            off.showDynamicIsland = false
            off.showFloatingHUD = false
            manager.surfaces = off
            check(manager.surfaces.showMenuBar && !manager.surfaces.showDynamicIsland && !manager.surfaces.showFloatingHUD, "turning every entry point off brings the menu bar back")
            manager.surfaces = manager.surfaces.withModules(timer: false, usage: false)
            check(manager.surfaces.showTimerModule && !manager.surfaces.showUsageModule, "turning both modules off brings the timer back")
            manager.surfaces = manager.surfaces.withModules(timer: false, usage: true)
            manager.surfaces.language = .english
            manager.surfaces.platformOrder = [.grokBot, .claude]
            let expectedOrder: [AIPlatform] = [.grokBot, .claude, .antigravity, .gemini, .chatgpt, .muse]
            check(manager.isEnglish, "isEnglish follows the in-app language")

            let reloaded = ThemeManager(paths: paths)
            check(reloaded.surfaces == manager.surfaces && reloaded.theme == manager.theme, "theme and settings survive a relaunch")
            check(reloaded.surfaces.isUsageOnly && reloaded.surfaces.orderedPlatforms == expectedOrder, "usage-only mode and platform order survive a relaunch")
        }

        // MARK: 2. Settings combination rules (all 32 switch combinations)

        do {
            var allHold = true
            var validUnchanged = true
            var decodeMatches = true
            var idempotent = true
            for bits in 0..<32 {
                var s = SurfaceSettings()
                s.showMenuBar = bits & 1 != 0
                s.showDynamicIsland = bits & 2 != 0
                s.showFloatingHUD = bits & 4 != 0
                s.showTimerModule = bits & 8 != 0
                s.showUsageModule = bits & 16 != 0
                let n = s.normalizedModules
                let hasModule = n.showTimerModule || n.showUsageModule
                let hasEntry = n.showMenuBar || n.showDynamicIsland || n.showFloatingHUD
                if !(hasModule && hasEntry) { allHold = false }
                let valid = (s.showTimerModule || s.showUsageModule) && (s.showMenuBar || s.showDynamicIsland || s.showFloatingHUD)
                if valid && n != s { validUnchanged = false }
                if n.normalizedModules != n { idempotent = false }
                let decoded = (try? JSONEncoder().encode(s)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
                if decoded != n { decodeMatches = false }
            }
            check(allHold, "every switch combination keeps at least one module and one entry point")
            check(validUnchanged, "a valid combination is never changed by normalizedModules")
            check(idempotent, "normalizedModules is idempotent")
            check(decodeMatches, "loading a saved combination applies the same repair as normalizedModules")

            let noUsage = SurfaceSettings().settingUsageModule(false)
            check(noUsage.showTimerModule && !noUsage.showUsageModule, "turning usage off keeps the timer")
            let noTimer = SurfaceSettings().settingTimerModule(false)
            check(!noTimer.showTimerModule && noTimer.showUsageModule, "turning the timer off keeps usage")
            check(noTimer.settingTimerModule(true).showUsageModule, "turning the timer back on keeps usage on")
            var dup = SurfaceSettings()
            dup.platformOrder = [.gemini, .gemini, .claude, .gemini]
            let dedupedOrder: [AIPlatform] = [.gemini, .claude, .antigravity, .chatgpt, .muse, .grokBot]
            check(dup.orderedPlatforms == dedupedOrder, "duplicate platforms in the saved order are dropped")
        }

        // MARK: 3. Geometry: several Mac screens and external displays

        do {
            // Visible frames (menu bar and Dock removed): 13" Air, 16" Pro, a 1440p display to the left
            // of the built-in one (negative x), and a 1080p display above-right (offset y).
            let screens: [(String, CGRect)] = [
                ("13in", CGRect(x: 0, y: 0, width: 1470, height: 924)),
                ("16in", CGRect(x: 0, y: 0, width: 1728, height: 1079)),
                ("external-left", CGRect(x: -2560, y: 0, width: 2560, height: 1415)),
                ("external-offset", CGRect(x: 1728, y: -300, width: 1920, height: 1055))
            ]
            let edges: [DockEdge] = [.left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight]
            let card = CGSize(width: 356, height: 540)
            for (label, vis) in screens {
                let loose = vis.insetBy(dx: -0.001, dy: -0.001)
                var framesInside = true
                var hitInside = true
                var sideCorrect = true
                for edge in edges {
                    for ratio: CGFloat in [0, 0.5, 1, .nan, 7] {
                        let f = EdgeSnapGeometry.expandedHUDFrame(edge: edge, anchorRatio: ratio, cardSize: card, visibleFrame: vis)
                        if !loose.contains(f) { framesInside = false }
                        let hit = EdgeSnapGeometry.collapsedHitZoneFrame(edge: edge, anchorRatio: ratio, visibleFrame: vis)
                        if !loose.contains(hit) { hitInside = false }
                        let expectedX = edge.isLeftSide ? vis.minX + 10 : vis.maxX - card.width - 10
                        if abs(f.minX - expectedX) > 0.001 { sideCorrect = false }
                    }
                }
                check(framesInside, "\(label): the expanded edge panel stays on screen for every edge and anchor")
                check(hitInside, "\(label): the edge hit zone stays on screen for every edge and anchor")
                check(sideCorrect, "\(label): the expanded panel opens 10pt in from its own edge")

                let w = CGSize(width: 356, height: 540)
                let leftMid = CGRect(x: vis.minX + 5, y: vis.midY - 270, width: w.width, height: w.height)
                let rightMid = CGRect(x: vis.maxX - w.width - 3, y: vis.midY - 270, width: w.width, height: w.height)
                let topLeft = CGRect(x: vis.minX, y: vis.maxY - w.height, width: w.width, height: w.height)
                let middle = CGRect(x: vis.midX - 178, y: vis.midY - 270, width: w.width, height: w.height)
                check(EdgeSnapGeometry.evaluateSnap(windowFrame: leftMid, visibleFrame: vis) == .left
                      && EdgeSnapGeometry.evaluateSnap(windowFrame: rightMid, visibleFrame: vis) == .right
                      && EdgeSnapGeometry.evaluateSnap(windowFrame: topLeft, visibleFrame: vis) == .topLeft
                      && EdgeSnapGeometry.evaluateSnap(windowFrame: middle, visibleFrame: vis) == .none, "\(label): snapping works in this screen's coordinates")
                let bottom = CGRect(x: vis.minX, y: vis.minY, width: 200, height: 100)
                let top = CGRect(x: vis.minX, y: vis.maxY - 100, width: 200, height: 100)
                let mid = CGRect(x: vis.minX, y: vis.minY + (vis.height - 100) / 2, width: 200, height: 100)
                check(EdgeSnapGeometry.verticalAnchorRatio(for: bottom, visibleFrame: vis) == 0
                      && EdgeSnapGeometry.verticalAnchorRatio(for: top, visibleFrame: vis) == 1
                      && abs(EdgeSnapGeometry.verticalAnchorRatio(for: mid, visibleFrame: vis) - 0.5) < 0.001, "\(label): anchor ratio is 0 at the bottom, 1 at the top")
            }
            let vis = CGRect(x: 0, y: 0, width: 1000, height: 800)
            check(EdgeSnapGeometry.verticalAnchorRatio(for: CGRect(x: 0, y: -50, width: 10, height: 10), visibleFrame: vis) == 0
                  && EdgeSnapGeometry.verticalAnchorRatio(for: CGRect(x: 0, y: 900, width: 10, height: 10), visibleFrame: vis) == 1, "anchor ratio is clamped when dragged past the screen")
            let tall = EdgeSnapGeometry.verticalAnchorRatio(for: CGRect(x: 0, y: 0.5, width: 10, height: 2000), visibleFrame: vis)
            check(tall >= 0 && tall <= 1 && tall.isFinite, "a window taller than the screen still gives a ratio in 0...1")
            check(DockEdge.allDockedCases.allSatisfy(\.isDocked) && !DockEdge.none.isDocked, "every edge but none is docked")
            check([DockEdge.left, .topLeft, .bottomLeft].allSatisfy(\.isLeftSide) && ![DockEdge.right, .topRight, .bottomRight, .none].contains(where: \.isLeftSide), "left-side edges")
        }

        // Island: wing offsets, card insets, classic notch clearance.
        do {
            check(DynamicIslandGeometry.primaryOffsetX() == 9 && DynamicIslandGeometry.primaryOffsetX(leftWing: DynamicIslandGeometry.primaryLeftWing(usageOnly: true), rightWing: DynamicIslandGeometry.primaryRightWing(usageOnly: true)) == 0, "timer pill shifts +9pt right while symmetric usage-only pill has 0pt offset")
            check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .centerPrimary, primaryLeftWing: DynamicIslandGeometry.primaryLeftWing(usageOnly: true), primaryRightWing: DynamicIslandGeometry.primaryRightWing(usageOnly: true)) == 0, "usage-only pill stays centered on the cutout")
            check(DynamicIslandGeometry.primaryOffsetX(leftWing: 28, rightWing: 66) == 19, "asymmetric wing formula shifts by half the wing difference")
            check(DynamicIslandGeometry.legacyNotchEarWidthUsage == 48 && DynamicIslandGeometry.noCutoutPillWidthUsage == 88, "usage-only notch ears (48pt) and no-cutout mini-pill (88pt) match icon+percent layout")
            check(DynamicIslandGeometry.cardTopInset(slotMode: .centerPrimary) == 2 && DynamicIslandGeometry.cardTopInset(slotMode: .rightSecondaryMusic) == 48 && DynamicIslandGeometry.cardTopInset(slotMode: .leftCompactPill) == 48, "cards drop under a system island, else start 2pt down")
            check(IslandSlotMode.allCases.allSatisfy { DynamicIslandGeometry.cardTopInset(slotMode: $0, presentationStyle: .legacyNotch) == 0 }, "classic notch cards start at the top edge")
            check(IslandSlotMode.allCases.filter(\.isRightBubble) == [.rightSecondaryMusic, .rightSecondaryCamera, .rightYieldBubble], "only the right-slot modes (music, camera, notch-activity yield) are bubbles")
            let states: [IslandVisualState] = [.hidden, .collapsed, .completionAlert, .compact, .expanded]
            check(states.filter(\.isCard) == [.completionAlert, .compact, .expanded], "cards are the completion alert, compact and expanded states")
            for top: CGFloat in [0, 24, 32, 38] {
                let clearance = max(top, 32)
                check(DynamicIslandGeometry.compactCardSize(showTimer: true, showUsage: true, presentationStyle: .legacyNotch, safeAreaTop: top).height == 150 + clearance
                      && DynamicIslandGeometry.completionCardSize(presentationStyle: .legacyNotch, safeAreaTop: top).height == 132 + clearance, "classic notch (safe area \(Int(top))pt) pushes cards down by \(Int(clearance))pt")
            }
            check(DynamicIslandGeometry.clampedExpandedHeight(300.2) == 301 && DynamicIslandGeometry.clampedExpandedHeight(.infinity) == 720,"expanded height rounds up and clamps infinity")
        }

        // MARK: 4. Usage parsers: malformed and edge input

        // Claude
        do {
            check((try? ClaudeUsageProvider.parseUsageResponse(Data("not json".utf8))) == nil, "Claude: non-JSON throws")
            check((try? ClaudeUsageProvider.parseUsageResponse(Data("[1,2]".utf8))) == nil, "Claude: an array instead of an object throws")
            let empty = try? ClaudeUsageProvider.parseUsageResponse(Data("{}".utf8))
            check(empty?.primaryWindow == nil && empty?.secondaryWindow == nil && empty?.alertLevel == .normal, "Claude: no windows reads as no usage, never an alert")
            let stringUtil = try? ClaudeUsageProvider.parseUsageResponse(Data(#"{"five_hour":{"utilization":"42"},"seven_day":{"utilization":10}}"#.utf8))
            check(stringUtil?.primaryWindow == nil && stringUtil?.secondaryWindow?.usedPercent == 10, "Claude: a non-numeric utilization drops only that window")
            let dates = try? ClaudeUsageProvider.parseUsageResponse(Data(#"{"five_hour":{"utilization":5,"resets_at":"2026-12-08T18:00:00.123Z"},"seven_day":{"utilization":6,"resets_at":"tomorrow"}}"#.utf8))
            check(dates?.primaryWindow?.resetsAt != nil && dates?.secondaryWindow?.resetsAt == nil && dates?.secondaryWindow?.usedPercent == 6, "Claude: fractional-second dates parse, garbage dates are ignored")

            check(ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data(#"{"claudeAiOauth":{"accessToken":"abc"}}"#.utf8)) == "abc", "Claude token from claudeAiOauth")
            check(ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data(#"{"accessToken":"top"}"#.utf8)) == "top", "Claude token from the top level")
            check(ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data(#"{"claudeAiOauth":{"accessToken":""},"accessToken":"fallback"}"#.utf8)) == "fallback", "an empty nested token falls through")
            check(ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data(#"{"claudeAiOauth":{"accessToken":5}}"#.utf8)) == nil
                  && ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data("garbage".utf8)) == nil
                  && ClaudeUsageProvider.extractToken(fromCredentialsJSON: Data("[]".utf8)) == nil, "Claude: no usable token reads as nil")
        }

        // Antigravity
        do {
            check((try? AntigravityUsageProvider.parseGetUserStatusJSON(Data(#"{"other":1}"#.utf8))) == nil, "AGY status: missing userStatus throws")
            check((try? AntigravityUsageProvider.parseGetUserStatusJSON(Data(#"{"userStatus":{"name":"x"}}"#.utf8))) == nil, "AGY status: no quota fields throws")
            check((try? AntigravityUsageProvider.parseGetUserStatusJSON(Data("nope".utf8))) == nil, "AGY status: non-JSON throws")
            let multi = try? AntigravityUsageProvider.parseGetUserStatusJSON(Data(#"{"userStatus":{"a":{"usedPercent":30.0,"resetsAt":"2026-12-09T10:00:00Z"},"b":{"usedPercent":70.0,"resetsAt":"2026-12-09T08:00:00Z"}}}"#.utf8))
            check(close(multi?.primaryWindow?.usedPercent, 70) && close(multi?.secondaryWindow?.usedPercent, 50), "AGY status: headline is the peak, second bar the average")
            check(multi?.primaryWindow?.resetsAt == iso.date(from: "2026-12-09T08:00:00Z") && multi?.primaryWindow?.label == UsageWindow.quotaLabel && multi?.secondaryWindow?.label == UsageWindow.averageLabel, "AGY status: earliest reset and neutral labels")

            let windows = try? AntigravityUsageProvider.parseCLIJSON(Data(#"{"windows":[{"label":"5h","usedPercent":12.5,"resetsAt":"2026-12-09T08:00:00Z"},{"usedPercent":40.0}]}"#.utf8))
            check(windows?.primaryWindow?.label == "5h" && close(windows?.primaryWindow?.usedPercent, 12.5) && windows?.primaryWindow?.resetsAt != nil, "agy CLI windows: first window")
            check(windows?.secondaryWindow?.label == "7d" && close(windows?.secondaryWindow?.usedPercent, 40), "agy CLI windows: second window defaults to 7d")
            check(
                (try? AntigravityUsageProvider.parseCLIJSON(Data(#"{"windows":[{"label":"5h"}]}"#.utf8))) == nil,
                "agy CLI windows: throws when no window has a percentage"
            )
            let partialWindows = try? AntigravityUsageProvider.parseCLIJSON(Data(#"{"windows":[{"label":"5h"},{"label":"7d","usedPercent":40.0}]}"#.utf8))
            check(
                partialWindows?.primaryWindow?.label == "7d" && close(partialWindows?.primaryWindow?.usedPercent, 40) && partialWindows?.secondaryWindow == nil,
                "agy CLI windows: drops windows without a percentage instead of defaulting to 0"
            )
            let clamped = try? AntigravityUsageProvider.parseCLIJSON(Data(#"{"buckets":[{"used_fraction":1.7},{"remaining_fraction":-0.5}]}"#.utf8))
            check(close(clamped?.primaryWindow?.usedPercent, 100) && close(clamped?.secondaryWindow?.usedPercent, 100), "agy CLI: out-of-range fractions clamp to 0...100%")
            check((try? AntigravityUsageProvider.parseCLIJSON(Data("[]".utf8))) == nil && (try? AntigravityUsageProvider.parseCLIJSON(Data("{}".utf8))) == nil, "agy CLI: empty JSON throws")
            check((try? AntigravityUsageProvider.parseCLIJSON(Data("Error: boom".utf8))) == nil, "agy CLI: non-JSON throws")

            let claudeOnly = #"{"response":"Claude and GPT models\tWeekly Limit Remaining\t3%\n"}"#
            check((try? AntigravityUsageProvider.parseCLIJSON(Data(claudeOnly.utf8))) == nil, "agy TSV: without Gemini rows there is no usage")
            let weeklyOnly = #"{"response":"Gemini Models\tFive Hour Limit Remaining\tn/a%\nGemini Models\tWeekly Limit Remaining\t80%\t1970-01-01T00:00:00Z\nshort\tline\n"}"#
            let w = try? AntigravityUsageProvider.parseCLIJSON(Data(weeklyOnly.utf8))
            check(w?.primaryWindow?.label == "7d" && close(w?.primaryWindow?.usedPercent, 20) && w?.secondaryWindow == nil, "agy TSV: unreadable rows are skipped, weekly alone becomes the headline")
            check(w?.primaryWindow?.resetsAt == nil, "agy TSV: an epoch-zero reset is ignored")
            let over = #"{"response":"Gemini Models\tFive Hour Limit Remaining\t120%\nGemini Models\tWeekly Limit Remaining\t-5%\n"}"#
            let o = try? AntigravityUsageProvider.parseCLIJSON(Data(over.utf8))
            check(close(o?.primaryWindow?.usedPercent, 0) && close(o?.secondaryWindow?.usedPercent, 100), "agy TSV: remaining outside 0...100% is clamped")
        }

        // Gemini
        do {
            check((try? GeminiUsageProvider.parseGraphQLResponse(Data("garbage".utf8))) == nil, "Gemini: non-JSON throws")
            check((try? GeminiUsageProvider.parseGraphQLResponse(Data(#"{"data":{}}"#.utf8))) == nil, "Gemini: no pools throws")
            check((try? GeminiUsageProvider.parseGraphQLResponse(Data(#")]}'{"data":{}}"#.utf8))) == nil, "Gemini: an XSSI prefix without a newline is rejected")
            let deep = try? GeminiUsageProvider.parseGraphQLResponse(Data(#"{"x":[{"y":{"poolType":"GXU_WEEKLY","percentageUsed":30,"windowRefreshesAt":"2026-12-12T00:00:00Z"}}]}"#.utf8))
            check(deep?.primaryWindow?.label == "7d" && close(deep?.primaryWindow?.usedPercent, 30) && deep?.secondaryWindow == nil && deep?.primaryWindow?.resetsAt != nil, "Gemini: pools found anywhere in the reply; weekly alone is the headline")
            let unknown = try? GeminiUsageProvider.parseGraphQLResponse(Data(#"{"pools":[{"percentageUsed":0.2}]}"#.utf8))
            check(unknown?.primaryWindow?.label == "5h" && close(unknown?.primaryWindow?.usedPercent, 20), "Gemini: an untyped pool fills the 5h slot (fractions become percent)")
            let zero = try? GeminiUsageProvider.parseGraphQLResponse(Data(#"{"pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0}]}"#.utf8))
            check(close(zero?.primaryWindow?.usedPercent, 0), "Gemini: 0 stays 0%")
            check((try? GeminiUsageProvider.parseGraphQLResponse(Data(#"{"pools":[{"poolType":"GXU_WEEKLY","percentageUsed":"30"}]}"#.utf8))) == nil, "Gemini: a non-numeric percentage is not usage")

            let dom = GeminiUsageProvider.parseDOMUsageText("5-hour limit 42% used · weekly 7.5 % used")
            check(close(dom?.primaryWindow?.usedPercent, 42) && close(dom?.secondaryWindow?.usedPercent, 7.5), "Gemini page text: first two percentages")
            check(GeminiUsageProvider.parseDOMUsageText("Sign in to continue") == nil, "Gemini page text: no percentage, no usage")
            let one = GeminiUsageProvider.parseDOMUsageText("Usage 12%")
            check(close(one?.primaryWindow?.usedPercent, 12) && one?.secondaryWindow == nil, "Gemini page text: a single percentage")
        }

        // Grok Bot
        do {
            check((try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"foo":1}"#.utf8))) == nil, "Grok: missing usagePercent throws")
            check((try? GrokBotUsageProvider.parseSandUsageJSON(Data("[1]".utf8))) == nil, "Grok: an array throws")
            check((try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usagePercent":"10"}"#.utf8))) == nil, "Grok: a string percentage throws")
            let negative = try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usagePercent":-5,"availableBankedResetCount":0}"#.utf8))
            check(close(negative?.primaryWindow?.usedPercent, 0) && negative?.note == nil, "Grok: negative usage reads 0%, zero banked resets show no tag")
            let snakeBank = try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usage_percent":1,"available_banked_reset_count":4}"#.utf8))
            check(snakeBank?.note == .bankedResets(count: 4), "Grok: snake_case banked resets")
            let expected = Date(timeIntervalSince1970: 1_797_000_000)
            for (raw, label) in [("1797000000", "seconds"), ("1797000000000", "milliseconds"), (#""1797000000""#, "numeric string")] {
                let snap = try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usagePercent":1,"nextResetTimestampUtc":\#(raw)}"#.utf8))
                check(snap?.primaryWindow?.resetsAt == expected, "Grok: reset time in \(label)")
            }
            for raw in ["0", #""soon""#, "null"] {
                let snap = try? GrokBotUsageProvider.parseSandUsageJSON(Data(#"{"usagePercent":1,"nextResetTimestampUtc":\#(raw)}"#.utf8))
                check(snap != nil && snap?.primaryWindow?.resetsAt == nil, "Grok: unusable reset time \(raw) is ignored")
            }
        }

        // MARK: 5. Time text, both languages

        do {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            check(UsageCoordinator.formatReset(now.addingTimeInterval(-100), now: now) == .soon, "a reset in the past is 'soon'")
            check(UsageCoordinator.formatReset(now.addingTimeInterval(30), now: now) == .remaining("1m"), "under a minute rounds up to 1m")
            check(UsageCoordinator.formatReset(now.addingTimeInterval(3599), now: now) == .remaining("59m"), "59m59s reads 59m")
            check(UsageCoordinator.formatReset(now.addingTimeInterval(3600), now: now) == .remaining("1h0m"), "one hour")
            check(UsageCoordinator.formatReset(now.addingTimeInterval(86400), now: now) == .remaining("1d0h"), "one day")

            func ago(_ secs: TimeInterval, _ en: Bool) -> String { UsageCoordinator.updatedAgoText(since: now, now: now.addingTimeInterval(secs), english: en) }
            check(ago(14, true) == "just now" && ago(14, false) == "刚刚", "under 15s is 'just now' / 刚刚")
            check(ago(15, true) == "15s ago" && ago(15, false) == "15s 前" && ago(59, true) == "59s ago", "seconds")
            check(ago(60, true) == "1m ago" && ago(3600, false) == "60m 前", "minutes")
            check(ago(-30, true) == "just now", "a clock that moved backwards reads 'just now'")

            let cal = Calendar.current
            let noon = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12)) ?? now
            let dir = tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false, wallNow: { noon })
            check(store.todayFormatted(english: true) == "Today 0m · 0 sessions" && store.todayFormatted(english: false) == "今日 0m · 0 段", "empty day, both languages")
            store.sessions = [CompletedSession(tagId: nil, tagName: "A", mode: .pomodoro, durationSeconds: 3900, endedAt: noon.addingTimeInterval(-60))]
            check(store.todayFormatted(english: true) == "Today 1h 5m · 1 session" && store.todayFormatted(english: false) == "今日 1h 5m · 1 段", "one session, singular in English")
            store.sessions.append(CompletedSession(tagId: nil, tagName: "B", mode: .stopwatch, durationSeconds: 59, endedAt: noon.addingTimeInterval(-120)))
            store.sessions.append(CompletedSession(tagId: nil, tagName: "C", mode: .pomodoro, durationSeconds: 9999, endedAt: noon.addingTimeInterval(-86400)))
            check(store.todayFormatted(english: true) == "Today 1h 5m · 2 sessions", "yesterday is not counted, seconds under a minute are dropped")
        }

        // Display names: every case in both languages, no Chinese in English.
        do {
            var names: [(String, String)] = []
            names += HardwareStyleOverride.allCases.map { ($0.displayName(english: true), $0.displayName(english: false)) }
            names += IslandSlotOverride.allCases.map { ($0.displayName(english: true), $0.displayName(english: false)) }
            names += AppearancePreference.allCases.map { ($0.displayName(english: true), $0.displayName(english: false)) }
            names += TimerMode.allCases.map { ($0.displayName(english: true), $0.displayName(english: false)) }
            names += [PomodoroPhase.focus, .shortBreak, .longBreak].map { ($0.displayName(english: true), $0.displayName(english: false)) }
            check(names.allSatisfy { !$0.0.isEmpty && !hasCJK($0.0) && hasCJK($0.1) }, "every option name exists in English and Chinese")
            check(AppLanguage.system.displayName(english: true) == "System" && AppLanguage.system.displayName(english: false) == "跟随系统", "System language option follows the UI language")
            check(AppLanguage.zhHans.displayName(english: true) == "简体中文" && AppLanguage.english.displayName(english: false) == "English", "fixed languages are named in their own language")
            check(AppLanguage.zhHans.effectiveIsEnglish == false && AppLanguage.english.effectiveIsEnglish, "fixed languages ignore the system")
            check(L10n.t("中", "en", english: true) == "en" && L10n.t("中", "en", english: false) == "中", "L10n.t picks by language")
            let platformCount = AIPlatform.allCases.count
            check(Set(AIPlatform.allCases.map(\.displayName)).count == platformCount && Set(AIPlatform.allCases.map(\.fullName)).count == platformCount
                  && Set(AIPlatform.allCases.map(\.symbolName)).count == platformCount && AIPlatform.allCases.allSatisfy { $0.id == $0.rawValue }, "each platform has its own short name, full name and icon")
            check(AIPlatform.allCases.allSatisfy { !hasCJK($0.fullName) && !$0.symbolName.isEmpty }, "platform names are language-neutral")

            let big = UsageHeadline.top(from: [AIUsageSnapshot(platform: .gemini, primaryWindow: UsageWindow(label: "5h", usedPercent: 150), state: .connected)])
            check(big?.fraction == 1 && big?.percentText == "100%", "a reading above 100% is capped at 100% (UsageWindow clamps)")
            let rounded = UsageHeadline.top(from: [AIUsageSnapshot(platform: .gemini, primaryWindow: UsageWindow(label: "5h", usedPercent: 42.6), state: .connected)])
            check(rounded?.percentText == "43%", "headline percent is rounded")
        }

        // Tokenisle v1.0.0 feature coverage (PowerMonitor, D9-D18, direct expand).
        do {
            // PowerMonitor policies
            check(!PowerMonitor.effectiveIsEco(preference: .automatic, source: .acPower, isLowPowerMode: false), "automatic on AC is performance")
            check(PowerMonitor.effectiveIsEco(preference: .automatic, source: .battery, isLowPowerMode: false), "automatic on battery is eco")
            check(PowerMonitor.effectiveIsEco(preference: .automatic, source: .acPower, isLowPowerMode: true), "automatic in Low Power Mode is eco")
            check(!PowerMonitor.effectiveIsEco(preference: .performance, source: .battery, isLowPowerMode: true), "performance stays fast on battery")
            check(PowerMonitor.effectiveIsEco(preference: .eco, source: .acPower, isLowPowerMode: false), "eco stays eco on AC")
            check(PowerMonitor.mediaPollInterval(isEco: false) == 1.0 && PowerMonitor.mediaPollInterval(isEco: true) == 2.5, "media poll interval adapts 1.0s vs 2.5s")

            // D9, D10, D11: TimerStore sleep pause, quit-and-restore paused progress, next-session duration lock
            let timerDir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTimer-\(UUID().uuidString)")
            var mono: TimeInterval = 100
            let store = TimerStore(paths: PersistencePaths(baseDirectory: timerDir), enableSystemAlerts: false, monotonicNow: { mono })
            store.start()
            mono += 120
            store.tick()
            var edited = store.settings
            edited.focusMinutes = 45
            store.updateSettings(edited)
            check(store.totalPhaseDuration == 25 * 60, "D11: duration edits take effect on the next session, not mid-phase")
            store.handleSystemWillSleep()
            check(!store.isRunning && store.elapsedSeconds == 120, "D9: system sleep pauses a running timer")
            store.prepareForTermination()
            let reloaded = TimerStore(paths: PersistencePaths(baseDirectory: timerDir), enableSystemAlerts: false, monotonicNow: { mono })
            check(!reloaded.isRunning && abs(reloaded.elapsedSeconds - 120) < 0.01 && reloaded.totalPhaseDuration == 25 * 60, "D10: relaunch restores paused elapsed progress and locked duration")
            try? FileManager.default.removeItem(at: timerDir)

            // D12: No-cutout compact mini-pill (<= 28pt)
            let noCutout = DynamicIslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0, auxLeftRect: nil, auxRightRect: nil)
            let miniSize = noCutout.collapsedPrimarySize(presentationStyle: .floatingPill, usageOnly: false)
            check(miniSize.height <= 28 && miniSize.height == DynamicIslandGeometry.noCutoutPillHeight, "D12: no-cutout display uses <=28pt compact mini-pill")
            check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, primaryRightWing: 52, presentationStyle: .floatingPill, cutoutStyle: .none) == 0, "D12: no-cutout pill stays centered with offsetX == 0")

            // D13, D14, D15 & Direct Full Expand
            var s = SurfaceSettings(showMenuBar: true, showDynamicIsland: true, hideIslandWhenIdle: true, islandExpandOnHover: true, islandExpandDirectlyToFull: true, showFloatingHUD: false, floatingHUDInvisibleEdge: true, showTimerModule: true)
            check(s.preferredIslandOpenState == .expanded, "direct full expand opens expanded dashboard on first click")
            check(s.effectiveHideIslandWhenIdle && !s.hoverToExpandControlEnabled && !s.effectiveIslandExpandOnHover, "D13: hide-when-idle disables hover-to-expand mutually")
            s.showMenuBar = false
            check(!s.hideIslandWhenIdleControlEnabled && !s.effectiveHideIslandWhenIdle, "D14: single remaining entry disables hide-when-idle")
            let usageOnlyEdge = SurfaceSettings(showMenuBar: true, showDynamicIsland: false, showFloatingHUD: true, floatingHUDInvisibleEdge: true, showTimerModule: false, showUsageModule: true)
            check(!usageOnlyEdge.floatingHUDInvisibleEdgeControlEnabled && !usageOnlyEdge.effectiveFloatingHUDInvisibleEdge, "D15: usage-only mode keeps edge strip visible")

            // D16: Hotkey registration skips disabled module / island
            let planNoTimer = HotkeyBinding.registrationPlan(enabled: true, timerModuleEnabled: false, islandEnabled: true, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            check(planNoTimer.register.count == 1 && planNoTimer.register[0].0 == .toggleIsland, "D16: disabled timer unregisters timer shortcut")
            let planNoIsland = HotkeyBinding.registrationPlan(enabled: true, timerModuleEnabled: true, islandEnabled: false, toggleTimer: .defaultToggleTimer, toggleIsland: .defaultToggleIsland)
            check(planNoIsland.register.count == 1 && planNoIsland.register[0].0 == .toggleTimer, "D16: disabled island unregisters island shortcut")

            // D18: Strict on-demand osascript helper policy
            check(SystemMediaMonitor.shouldRunNowPlayingHelper(showDynamicIsland: true, presentationStyle: .floatingPill, slotOverride: .automatic, hasHardwareCutout: true), "D18: helper runs on OLED floating pill in automatic mode")
            check(!SystemMediaMonitor.shouldRunNowPlayingHelper(showDynamicIsland: true, presentationStyle: .floatingPill, slotOverride: .forceCenter, hasHardwareCutout: true), "D18: helper skipped in fixed position")
            check(!SystemMediaMonitor.shouldRunNowPlayingHelper(showDynamicIsland: true, presentationStyle: .floatingPill, slotOverride: .automatic, hasHardwareCutout: false), "D18: helper skipped on no-cutout displays")
            check(!SystemMediaMonitor.shouldRunNowPlayingHelper(showDynamicIsland: true, presentationStyle: .legacyNotch, slotOverride: .automatic, hasHardwareCutout: true), "D18: helper skipped on classic notch")
            check(!SystemMediaMonitor.shouldRunNowPlayingHelper(showDynamicIsland: false, presentationStyle: .floatingPill, slotOverride: .automatic, hasHardwareCutout: true), "D18: helper skipped when island is off")
        }
    }
}

private extension DockEdge {
    static var allDockedCases: [DockEdge] { [.left, .right, .bottomLeft, .topLeft, .bottomRight, .topRight] }
}
