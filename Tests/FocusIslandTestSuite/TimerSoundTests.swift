import Foundation
import AVFoundation
import TokenisleCore

extension TokenisleTestRunner {
    static func runTimerSoundTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 1. TimerSoundChoice storageID & Codable round-trips
        do {
            let choices: [TimerSoundChoice] = [
                .focusTone(.zenBowl),
                .focusTone(.windChime),
                .system("Glass"),
                .custom("my gentle bell 铃声.mp3")
            ]
            for choice in choices {
                let parsed = TimerSoundChoice(storageID: choice.storageID)
                check(parsed == choice, "storageID round-trip for \(choice.storageID)")
                let encoded = try? JSONEncoder().encode(choice)
                let decoded = encoded.flatMap { try? JSONDecoder().decode(TimerSoundChoice.self, from: $0) }
                check(decoded == choice, "Codable round-trip for \(choice.storageID)")
            }
            check(TimerSoundChoice(storageID: "unknown:foo") == nil, "unknown storageID prefix returns nil")
            check(TimerSoundChoice(storageID: "tone:nonexistent") == nil, "unknown tone returns nil")
            check(TimerSoundChoice(storageID: "custom:") == nil, "empty custom filename returns nil")
            check(TimerSoundChoice.custom("chime.m4a").displayName(language: .english) == "chime", "custom displayName strips extension")
        }

        // 2. TimerSettings defaults, legacy decode, phase lookup, and volume clamping
        do {
            let defaults = TimerSettings()
            check(defaults.focusEndSound == .defaultFocusEnd, "default focusEndSound is .zenBowl")
            check(defaults.breakEndSound == .defaultBreakEnd, "default breakEndSound is .windChime")
            check(abs(defaults.soundVolume - 0.8) < 0.001, "default soundVolume is 0.8")
            check(defaults.sound(for: .focus) == .defaultFocusEnd, "focus phase uses focusEndSound")
            check(defaults.sound(for: .shortBreak) == .defaultBreakEnd, "shortBreak uses breakEndSound")
            check(defaults.sound(for: .longBreak) == .defaultBreakEnd, "longBreak uses breakEndSound")

            let legacyJSON = #"{"focusMinutes":25,"shortBreakMinutes":5,"longBreakMinutes":15,"stopwatchCycleMinutes":60,"soundEnabled":true,"notificationsEnabled":true}"#.data(using: .utf8)!
            let legacy = try? JSONDecoder().decode(TimerSettings.self, from: legacyJSON)
            check(legacy?.focusEndSound == .defaultFocusEnd && legacy?.breakEndSound == .defaultBreakEnd, "legacy TimerSettings decodes with default sounds")
            check(abs((legacy?.soundVolume ?? 0) - 0.8) < 0.001, "legacy TimerSettings decodes with 0.8 volume")

            check(TimerSettings.clampSoundVolume(-0.5) == 0.0, "negative volume clamps to 0.0")
            check(TimerSettings.clampSoundVolume(1.5) == 1.0, "volume > 1 clamps to 1.0")
            check(abs(TimerSettings.clampSoundVolume(.nan) - 0.8) < 0.001, "NaN volume falls back to 0.8")
            check(abs(TimerSettings.clampSoundVolume(.infinity) - 0.8) < 0.001, "Infinity volume falls back to 0.8")
        }

        // 3. FocusToneSynthesizer generates valid, non-silent WAV data playable by AVAudioPlayer
        do {
            for tone in BuiltInFocusTone.allCases {
                let wav = FocusToneSynthesizer.wavData(for: tone)
                let riff = String(data: wav.prefix(4), encoding: .ascii)
                let wave = String(data: wav.subdata(in: 8..<12), encoding: .ascii)
                check(riff == "RIFF" && wave == "WAVE", "\(tone.rawValue) has RIFF/WAVE header")
                check(wav.count > 44_000, "\(tone.rawValue) WAV has non-trivial audio length (\(wav.count) bytes)")

                var nonZeroSamples = 0
                for offset in stride(from: 44, to: min(wav.count - 1, 44_000), by: 2) {
                    let lo = UInt16(wav[offset])
                    let hi = UInt16(wav[offset + 1]) << 8
                    let sample = Int16(bitPattern: lo | hi)
                    if abs(Int(sample)) > 100 { nonZeroSamples += 1 }
                }
                check(nonZeroSamples > 50, "\(tone.rawValue) WAV is non-silent")

                let player = try? AVAudioPlayer(data: wav)
                check(player != nil && (player?.duration ?? 0) > 0.8, "\(tone.rawValue) WAV decodes cleanly in AVAudioPlayer")
            }
        }

        // 4. CustomSoundLibrary import / deduplication / validation / deletion + TimerStore reset
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleSoundTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let library = CustomSoundLibrary(directory: paths.customSoundsDirectory)

            let srcDir = dir.appendingPathComponent("src", isDirectory: true)
            try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
            let wavURL = srcDir.appendingPathComponent("My Chime.wav")
            try? FocusToneSynthesizer.wavData(for: .crystalBell).write(to: wavURL)

            let imported1 = try? library.importSound(from: wavURL)
            check(imported1?.fileName == "My Chime.wav", "first import keeps original sanitized name")
            check(library.listSounds().count == 1, "listSounds returns imported item")
            check(library.fileURL(for: "My Chime.wav") != nil, "imported file is reachable via fileURL")

            let imported2 = try? library.importSound(from: wavURL)
            check(imported2?.fileName == "My Chime-2.wav", "duplicate import appends -2 suffix")
            check(library.listSounds().count == 2, "listSounds returns both imported items")

            let txtURL = srcDir.appendingPathComponent("notes.txt")
            try? Data("not audio".utf8).write(to: txtURL)
            do {
                _ = try library.importSound(from: txtURL)
                check(false, "unsupported .txt import should throw")
            } catch let err as CustomSoundLibrary.ImportError {
                check(err == .unsupportedFormat, "unsupported .txt throws .unsupportedFormat")
            } catch {
                check(false, "unexpected error for .txt import: \(error)")
            }

            do {
                try library.deleteSound(fileName: "../evil.wav")
                check(false, "path traversal delete should throw")
            } catch let err as CustomSoundLibrary.ImportError {
                check(err == .invalidFileName, "path traversal delete throws .invalidFileName")
            } catch {
                check(false, "unexpected error for path traversal: \(error)")
            }

            let store = TimerStore(paths: paths, enableSystemAlerts: false)
            var s = store.settings
            s.focusEndSound = .custom("My Chime.wav")
            s.breakEndSound = .custom("My Chime-2.wav")
            s.soundVolume = 1.4
            store.updateSettings(s)
            check(store.settings.soundVolume == 1.0, "TimerStore.updateSettings clamps soundVolume to 1.0")

            try? store.removeCustomSound(fileName: "My Chime.wav")
            check(store.settings.focusEndSound == .defaultFocusEnd, "removing active custom focus sound resets to defaultFocusEnd")
            check(store.settings.breakEndSound == .custom("My Chime-2.wav"), "unrelated custom break sound stays intact")
            check(library.fileURL(for: "My Chime.wav") == nil, "deleted sound file is removed from disk")
        }
    }
}
