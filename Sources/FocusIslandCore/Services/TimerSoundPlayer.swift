import Foundation
import AppKit
import AVFoundation

/// Synthesizes gentle stereo 44.1 kHz 16-bit PCM WAV focus tones in pure Swift.
/// Results are cached in memory per tone so playback is instantaneous and deterministic.
public enum FocusToneSynthesizer {
    public static let sampleRate: Double = 44_100

    private static let cacheLock = NSLock()
    private static var cache: [BuiltInFocusTone: Data] = [:]

    public static func wavData(for tone: BuiltInFocusTone) -> Data {
        cacheLock.lock()
        if let existing = cache[tone] {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        let data = renderWAV(for: tone)

        cacheLock.lock()
        cache[tone] = data
        cacheLock.unlock()
        return data
    }

    private static func renderWAV(for tone: BuiltInFocusTone) -> Data {
        let duration: Double
        switch tone {
        case .zenBowl: duration = 2.6
        case .windChime: duration = 2.0
        case .warmMarimba: duration = 1.6
        case .crystalBell: duration = 2.1
        case .softDroplet: duration = 1.1
        case .gentlePulse: duration = 1.4
        }

        let frameCount = Int(duration * sampleRate)
        var left = [Double](repeating: 0, count: frameCount)
        var right = [Double](repeating: 0, count: frameCount)

        switch tone {
        case .zenBowl:
            // Singing bowl: 396 Hz fundamental + warm 2x/3x overtones with subtle 1.4 Hz stereo shimmer.
            for i in 0..<frameCount {
                let t = Double(i) / sampleRate
                let attack = min(1.0, t / 0.028)
                let env1 = attack * exp(-t * 1.45)
                let env2 = attack * exp(-t * 2.25)
                let env3 = attack * exp(-t * 3.10)
                let l = 0.62 * env1 * sin(2 * .pi * 396.0 * t)
                    + 0.25 * env2 * sin(2 * .pi * 792.0 * t)
                    + 0.10 * env3 * sin(2 * .pi * 1188.0 * t)
                let r = 0.62 * env1 * sin(2 * .pi * 397.4 * t + 0.12)
                    + 0.25 * env2 * sin(2 * .pi * 793.4 * t + 0.18)
                    + 0.10 * env3 * sin(2 * .pi * 1189.4 * t)
                left[i] = l
                right[i] = r
            }

        case .windChime:
            // Two-step ascending chime: D5 (587.33 Hz) -> A5 (880 Hz) + D6 (1174.66 Hz) sparkle.
            addChimeNote(freq: 587.33, start: 0.0, decay: 2.3, amp: 0.55, pan: -0.22, left: &left, right: &right)
            addChimeNote(freq: 880.00, start: 0.22, decay: 2.1, amp: 0.50, pan: 0.20, left: &left, right: &right)
            addChimeNote(freq: 1174.66, start: 0.24, decay: 2.8, amp: 0.28, pan: 0.30, left: &left, right: &right)

        case .warmMarimba:
            // Warm woody Cmaj9 arpeggio.
            let notes: [(freq: Double, start: Double, pan: Double)] = [
                (523.25, 0.00, -0.30),
                (659.25, 0.11, -0.10),
                (783.99, 0.22, 0.12),
                (1174.66, 0.34, 0.30)
            ]
            for note in notes {
                addMarimbaNote(freq: note.freq, start: note.start, pan: note.pan, left: &left, right: &right)
            }

        case .crystalBell:
            // Clear C6 (1046.50 Hz) + soft bell partials (2.0x, 2.756x).
            for i in 0..<frameCount {
                let t = Double(i) / sampleRate
                let attack = min(1.0, t / 0.004)
                let p1 = 0.60 * exp(-t * 2.1) * sin(2 * .pi * 1046.50 * t)
                let p2 = 0.26 * exp(-t * 3.4) * sin(2 * .pi * (1046.50 * 2.0) * t + 0.1)
                let p3 = 0.12 * exp(-t * 5.0) * sin(2 * .pi * (1046.50 * 2.756) * t)
                let l = attack * (p1 + p2 * 0.95 + p3 * 1.05)
                let r = attack * (p1 * 0.98 + p2 * 1.05 + p3 * 0.92)
                left[i] = l
                right[i] = r
            }

        case .softDroplet:
            // Two gentle upward pitch-glide water droplets.
            addDroplet(start: 0.00, f0: 420.0, f1: 680.0, duration: 0.28, amp: 0.72, pan: -0.15, left: &left, right: &right)
            addDroplet(start: 0.18, f0: 560.0, f1: 860.0, duration: 0.34, amp: 0.65, pan: 0.18, left: &left, right: &right)

        case .gentlePulse:
            // Warm soft Rhodes/FM Fmaj7 chord double-pulse.
            let chord = [349.23, 440.00, 523.25, 659.25]
            for (idx, freq) in chord.enumerated() {
                let pan = -0.25 + Double(idx) * 0.16
                addElectricNote(freq: freq, start: 0.00, amp: 0.24, pan: pan, left: &left, right: &right)
                addElectricNote(freq: freq, start: 0.24, amp: 0.19, pan: pan, left: &left, right: &right)
            }
        }

        // Click-free cosine fade-in (4ms) & fade-out (60ms) + peak normalize to ~0.72.
        let fadeInSamples = min(frameCount / 4, Int(0.004 * sampleRate))
        let fadeOutSamples = min(frameCount / 3, Int(0.060 * sampleRate))
        var peak = 0.0001
        for i in 0..<frameCount {
            var gain = 1.0
            if i < fadeInSamples {
                gain = 0.5 * (1.0 - cos(.pi * Double(i) / Double(max(1, fadeInSamples))))
            } else if i >= frameCount - fadeOutSamples {
                let rem = frameCount - 1 - i
                gain = 0.5 * (1.0 - cos(.pi * Double(rem) / Double(max(1, fadeOutSamples))))
            }
            left[i] *= gain
            right[i] *= gain
            peak = max(peak, abs(left[i]), abs(right[i]))
        }

        let norm = 0.72 / peak
        return encodeStereoWAV(left: left, right: right, gain: norm)
    }

    private static func addChimeNote(
        freq: Double,
        start: Double,
        decay: Double,
        amp: Double,
        pan: Double,
        left: inout [Double],
        right: inout [Double]
    ) {
        let startIndex = Int(start * sampleRate)
        let lGain = cos((pan + 1.0) * .pi * 0.25)
        let rGain = sin((pan + 1.0) * .pi * 0.25)
        for i in startIndex..<left.count {
            let t = Double(i - startIndex) / sampleRate
            let attack = min(1.0, t / 0.006)
            let sample = amp * attack * (
                0.72 * exp(-t * decay) * sin(2 * .pi * freq * t)
                + 0.22 * exp(-t * decay * 1.8) * sin(2 * .pi * (freq * 2.0) * t)
                + 0.08 * exp(-t * decay * 2.6) * sin(2 * .pi * (freq * 3.01) * t)
            )
            left[i] += sample * lGain
            right[i] += sample * rGain
        }
    }

    private static func addMarimbaNote(
        freq: Double,
        start: Double,
        pan: Double,
        left: inout [Double],
        right: inout [Double]
    ) {
        let startIndex = Int(start * sampleRate)
        let lGain = cos((pan + 1.0) * .pi * 0.25)
        let rGain = sin((pan + 1.0) * .pi * 0.25)
        for i in startIndex..<left.count {
            let t = Double(i - startIndex) / sampleRate
            let attack = min(1.0, t / 0.003)
            let body = 0.78 * exp(-t * 3.8) * sin(2 * .pi * freq * t)
            let click = 0.22 * exp(-t * 28.0) * sin(2 * .pi * (freq * 4.0) * t)
            let sample = 0.45 * attack * (body + click)
            left[i] += sample * lGain
            right[i] += sample * rGain
        }
    }

    private static func addDroplet(
        start: Double,
        f0: Double,
        f1: Double,
        duration: Double,
        amp: Double,
        pan: Double,
        left: inout [Double],
        right: inout [Double]
    ) {
        let startIndex = Int(start * sampleRate)
        let len = Int(duration * sampleRate)
        let endIndex = min(left.count, startIndex + len)
        let lGain = cos((pan + 1.0) * .pi * 0.25)
        let rGain = sin((pan + 1.0) * .pi * 0.25)
        var phase = 0.0
        for i in startIndex..<endIndex {
            let t = Double(i - startIndex) / sampleRate
            let progress = t / duration
            let freq = f0 + (f1 - f0) * (1.0 - pow(1.0 - progress, 2.0))
            phase += 2.0 * .pi * freq / sampleRate
            let attack = min(1.0, t / 0.008)
            let env = attack * exp(-t * 11.5)
            let sample = amp * env * sin(phase)
            left[i] += sample * lGain
            right[i] += sample * rGain
        }
    }

    private static func addElectricNote(
        freq: Double,
        start: Double,
        amp: Double,
        pan: Double,
        left: inout [Double],
        right: inout [Double]
    ) {
        let startIndex = Int(start * sampleRate)
        let lGain = cos((pan + 1.0) * .pi * 0.25)
        let rGain = sin((pan + 1.0) * .pi * 0.25)
        for i in startIndex..<left.count {
            let t = Double(i - startIndex) / sampleRate
            let attack = min(1.0, t / 0.010)
            let mod = 0.35 * exp(-t * 10.0) * sin(2 * .pi * (freq * 2.0) * t)
            let sample = amp * attack * exp(-t * 3.4) * sin(2 * .pi * freq * t + mod)
            left[i] += sample * lGain
            right[i] += sample * rGain
        }
    }

    private static func encodeStereoWAV(left: [Double], right: [Double], gain: Double) -> Data {
        let frameCount = left.count
        let channels: UInt16 = 2
        let bitsPerSample: UInt16 = 16
        let sampleRateU32 = UInt32(sampleRate)
        let byteRate = sampleRateU32 * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(frameCount * Int(blockAlign))
        let riffSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ s: String) { data.append(contentsOf: s.utf8) }
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRateU32)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)

        for i in 0..<frameCount {
            let lClamped = max(-1.0, min(1.0, left[i] * gain))
            let rClamped = max(-1.0, min(1.0, right[i] * gain))
            let lInt = Int16((lClamped * Double(Int16.max)).rounded())
            let rInt = Int16((rClamped * Double(Int16.max)).rounded())
            appendLE(lInt)
            appendLE(rInt)
        }
        return data
    }
}

/// Manages user-imported notification audio files inside `PersistencePaths.customSoundsDirectory`.
public struct CustomSoundLibrary: Sendable {
    public static let supportedExtensions: Set<String> = ["mp3", "m4a", "wav", "aiff", "aif", "caf", "aac", "flac"]
    public static let maxImportBytes: Int64 = 50 * 1024 * 1024

    public enum ImportError: Error, Equatable, Sendable {
        case unsupportedFormat
        case fileTooLarge
        case unreadable
        case copyFailed
        case invalidFileName
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func listSounds() -> [CustomSoundItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [CustomSoundItem] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext) else { continue }
            let fileName = url.lastPathComponent
            let displayName = url.deletingPathExtension().lastPathComponent
            items.append(CustomSoundItem(fileName: fileName, displayName: displayName, fileURL: url))
        }
        return items.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    public static func sanitizedBaseName(from rawName: String) -> String {
        let cleanedScalars = rawName.unicodeScalars.filter { scalar in
            scalar != "/" && scalar != "\\" && scalar != ":" && !CharacterSet.controlCharacters.contains(scalar)
        }
        var result = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix(".") {
            result.removeFirst()
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? "CustomSound" : result
    }

    public func importSound(from sourceURL: URL) throws -> CustomSoundItem {
        let ext = sourceURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            throw ImportError.unsupportedFormat
        }
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: sourceURL.path) else {
            throw ImportError.unreadable
        }
        if let attrs = try? fm.attributesOfItem(atPath: sourceURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > Self.maxImportBytes {
            throw ImportError.fileTooLarge
        }

        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ImportError.copyFailed
        }

        let base = Self.sanitizedBaseName(from: sourceURL.deletingPathExtension().lastPathComponent)
        var candidateName = "\(base).\(ext)"
        var destinationURL = directory.appendingPathComponent(candidateName, isDirectory: false)
        var counter = 2
        while fm.fileExists(atPath: destinationURL.path) {
            candidateName = "\(base)-\(counter).\(ext)"
            destinationURL = directory.appendingPathComponent(candidateName, isDirectory: false)
            counter += 1
        }

        do {
            try fm.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            throw ImportError.copyFailed
        }

        return CustomSoundItem(
            fileName: candidateName,
            displayName: destinationURL.deletingPathExtension().lastPathComponent,
            fileURL: destinationURL
        )
    }

    public func deleteSound(fileName: String) throws {
        guard isSafeSingleFileName(fileName) else {
            throw ImportError.invalidFileName
        }
        let target = directory.appendingPathComponent(fileName, isDirectory: false)
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            try fm.removeItem(at: target)
        }
    }

    public func fileURL(for fileName: String) -> URL? {
        guard isSafeSingleFileName(fileName) else { return nil }
        let url = directory.appendingPathComponent(fileName, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func isSafeSingleFileName(_ fileName: String) -> Bool {
        !fileName.isEmpty
            && fileName != "."
            && fileName != ".."
            && !fileName.contains("/")
            && !fileName.contains("\\")
    }
}

/// Plays timer phase-completion sounds and live Settings previews with volume control and
/// automatic 10-second fade-out for long custom audio files.
@MainActor
public final class TimerSoundPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    public nonisolated static let maxPlaybackDuration: TimeInterval = 10.0
    public nonisolated static let fadeOutDuration: TimeInterval = 1.5

    public let customLibrary: CustomSoundLibrary

    @Published public private(set) var activePreviewTag: String? = nil
    @Published public private(set) var customSounds: [CustomSoundItem] = []

    private var currentPlayer: AVAudioPlayer?
    private var currentNSSound: NSSound?
    private var fadeWorkItem: DispatchWorkItem?
    private var stopWorkItem: DispatchWorkItem?

    public init(paths: PersistencePaths = PersistencePaths()) {
        self.customLibrary = CustomSoundLibrary(directory: paths.customSoundsDirectory)
        super.init()
        reloadCustomSounds()
    }

    public func reloadCustomSounds() {
        customSounds = customLibrary.listSounds()
    }

    @discardableResult
    public func importCustomSound(from url: URL) throws -> CustomSoundItem {
        let item = try customLibrary.importSound(from: url)
        reloadCustomSounds()
        return item
    }

    public func deleteCustomSound(fileName: String) throws {
        if activePreviewTag == "custom:\(fileName)" {
            stop()
        }
        try customLibrary.deleteSound(fileName: fileName)
        reloadCustomSounds()
    }

    public func play(
        _ choice: TimerSoundChoice,
        volume: Double,
        previewTag: String? = nil,
        maxDuration: TimeInterval = TimerSoundPlayer.maxPlaybackDuration
    ) {
        stop()

        let clamped = Float(TimerSettings.clampSoundVolume(volume))
        if let player = makeAVPlayer(for: choice) {
            player.volume = clamped
            player.delegate = self
            player.prepareToPlay()
            if player.play() {
                currentPlayer = player
                activePreviewTag = previewTag
                scheduleDurationLimitIfNeeded(duration: player.duration, maxDuration: maxDuration)
                return
            }
        }

        // Fallback to NSSound for named system sounds if AVAudioPlayer couldn't open a file URL.
        if case .system(let name) = choice, let nsSound = NSSound(named: NSSound.Name(name)) {
            nsSound.volume = clamped
            if nsSound.play() {
                currentNSSound = nsSound
                activePreviewTag = previewTag
                let nsDuration = nsSound.duration
                if nsDuration > maxDuration {
                    scheduleHardStop(after: maxDuration)
                } else {
                    scheduleHardStop(after: max(0.3, nsDuration + 0.1))
                }
            }
        }
    }

    public func setLiveVolume(_ volume: Double) {
        let clamped = Float(TimerSettings.clampSoundVolume(volume))
        currentPlayer?.volume = clamped
        currentNSSound?.volume = clamped
    }

    public func stop() {
        fadeWorkItem?.cancel()
        fadeWorkItem = nil
        stopWorkItem?.cancel()
        stopWorkItem = nil

        if let player = currentPlayer {
            player.delegate = nil
            player.stop()
            currentPlayer = nil
        }
        if let nsSound = currentNSSound {
            nsSound.stop()
            currentNSSound = nil
        }
        if activePreviewTag != nil {
            activePreviewTag = nil
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.currentPlayer === player else { return }
            self.stop()
        }
    }

    private func makeAVPlayer(for choice: TimerSoundChoice) -> AVAudioPlayer? {
        switch choice {
        case .focusTone(let tone):
            return try? AVAudioPlayer(data: FocusToneSynthesizer.wavData(for: tone))
        case .system(let name):
            if let url = systemSoundURL(named: name) {
                return try? AVAudioPlayer(contentsOf: url)
            }
            return nil
        case .custom(let fileName):
            if let url = customLibrary.fileURL(for: fileName),
               let player = try? AVAudioPlayer(contentsOf: url) {
                return player
            }
            return try? AVAudioPlayer(data: FocusToneSynthesizer.wavData(for: .zenBowl))
        }
    }

    private func systemSoundURL(named name: String) -> URL? {
        let fm = FileManager.default
        let systemURL = URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff")
        if fm.fileExists(atPath: systemURL.path) {
            return systemURL
        }
        if let libDir = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
            let userSounds = libDir.appendingPathComponent("Sounds", isDirectory: true)
            for ext in ["aiff", "wav", "caf", "m4a"] {
                let candidate = userSounds.appendingPathComponent("\(name).\(ext)")
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    private func scheduleDurationLimitIfNeeded(duration: TimeInterval, maxDuration: TimeInterval) {
        guard duration > maxDuration else { return }
        let fadeStart = max(0, maxDuration - Self.fadeOutDuration)
        let fadeItem = DispatchWorkItem { [weak self] in
            guard let self, let player = self.currentPlayer else { return }
            player.setVolume(0, fadeDuration: Self.fadeOutDuration)
        }
        fadeWorkItem = fadeItem
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeStart, execute: fadeItem)
        scheduleHardStop(after: maxDuration)
    }

    private func scheduleHardStop(after delay: TimeInterval) {
        let stopItem = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        stopWorkItem = stopItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: stopItem)
    }
}
