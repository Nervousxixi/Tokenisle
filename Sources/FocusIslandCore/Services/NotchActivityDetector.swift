import Foundation
import CoreGraphics

/// One on-screen window as the window list reports it without any permission: owner name, owner
/// pid, window layer, alpha and bounds (Quartz coordinates, origin at the primary display's
/// top-left). Window titles need Screen Recording permission and are never read.
public struct NotchWindowSample: Equatable, Sendable {
    public let ownerName: String
    public let ownerPID: Int32
    public let layer: Int
    public let alpha: Double
    public let bounds: CGRect

    public init(ownerName: String, ownerPID: Int32, layer: Int, alpha: Double, bounds: CGRect) {
        self.ownerName = ownerName
        self.ownerPID = ownerPID
        self.layer = layer
        self.alpha = alpha
        self.bounds = bounds
    }
}

/// Where the notch is, in the same Quartz coordinates as `NotchWindowSample.bounds`.
public struct NotchRegion: Equatable, Sendable {
    /// The hardware cutout (or, on a screen without one, a 60pt stand-in at the top centre).
    public let cutoutRect: CGRect
    /// The whole screen in Quartz coordinates.
    public let screenRect: CGRect
    /// True on a screen whose cutout hosts the system's own Music / camera islands
    /// (`IslandPresentationStyle.floatingPill` on a Dynamic-Island-style cutout). Those islands are
    /// already handled by the slot logic (`SystemMediaMonitor.resolveSlot`), so here only windows
    /// clearly wider than them count.
    public let hostsSystemMediaIslands: Bool

    public init(cutoutRect: CGRect, screenRect: CGRect, hostsSystemMediaIslands: Bool) {
        self.cutoutRect = cutoutRect
        self.screenRect = screenRect
        self.hostsSystemMediaIslands = hostsSystemMediaIslands
    }

    /// Converts an AppKit screen-space rect (origin bottom-left of the primary display) to Quartz.
    public static func quartzRect(fromAppKit rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Recognises "the system is showing its own activity in the notch" (AirPods connecting, and other
/// short system HUDs that widen the notch) from the plain window list, so the island can get out
/// of the way. Pure functions: window list + notch region + time in, decisions out.
public enum NotchActivityDetector {
    /// Owners whose windows at the top centre are never a notch activity: the menu bar strip
    /// itself, the Dock, the Full-Screen backdrop and the wallpaper.
    public static let ignoredOwners: Set<String> = ["Window Server", "Dock", "WindowManager", "Wallpaper"]
    /// A notch activity touches the very top of the screen (within this many points).
    public static let topEdgeTolerance: CGFloat = 4
    /// Taller than this is a real window or a card, not a notch HUD.
    public static let maxActivityHeight: CGFloat = 160
    /// Wider than this share of the screen is a bar (menu bar, full-screen title bar), not a HUD.
    public static let maxScreenWidthFraction: CGFloat = 0.6
    /// The narrowest window that counts as a notch activity on a screen without system media islands.
    public static let minActivityWidth: CGFloat = 40
    /// Widest system Music / camera island (`rightSecondaryCamera` ~149pt) plus margin; on screens
    /// that host those islands only wider windows count, so music and FaceTime keep their slots.
    public static let systemMediaIslandMaxWidth: CGFloat = 175
    /// A window must reach at least this far past the cutout centre on both sides.
    public static let centerStraddle: CGFloat = 10

    /// Windows that sit at the top centre of the screen at all (used for the diagnostic log; looser
    /// than `isActivityWindow`, so the log shows near misses too).
    public static func topCenterWindows(_ windows: [NotchWindowSample], region: NotchRegion, ownPID: Int32) -> [NotchWindowSample] {
        let centerX = region.cutoutRect.midX
        return windows.filter { w in
            w.ownerPID != ownPID
                && region.screenRect.intersects(w.bounds)
                && w.bounds.minY <= region.screenRect.minY + 80
                && w.bounds.minX <= centerX && w.bounds.maxX >= centerX
        }
    }

    /// Whether one window is a system activity drawn in / around the notch.
    public static func isActivityWindow(_ w: NotchWindowSample, region: NotchRegion, ownPID: Int32) -> Bool {
        guard w.ownerPID != ownPID, !ignoredOwners.contains(w.ownerName) else { return false }
        // Ordinary app windows (layer 0) and anything below them are never notch HUDs; a visible
        // alpha is needed so an idle, transparent system window does not count.
        guard w.layer > 0, w.alpha > 0.05 else { return false }
        let screen = region.screenRect
        let b = w.bounds
        guard b.width > 0, b.height > 0, screen.intersects(b) else { return false }
        guard abs(b.minY - screen.minY) <= topEdgeTolerance else { return false }
        guard b.height <= maxActivityHeight else { return false }
        guard b.width <= screen.width * maxScreenWidthFraction else { return false }
        let minWidth = region.hostsSystemMediaIslands ? systemMediaIslandMaxWidth : minActivityWidth
        guard b.width >= minWidth else { return false }
        let centerX = region.cutoutRect.midX
        return b.minX <= centerX - centerStraddle && b.maxX >= centerX + centerStraddle
    }

    /// The first window that counts as a notch activity, if any.
    public static func activityWindow(in windows: [NotchWindowSample], region: NotchRegion, ownPID: Int32) -> NotchWindowSample? {
        windows.first { isActivityWindow($0, region: region, ownPID: ownPID) }
    }
}

/// Debounce for the window signal: yields only after `enterSamples` sightings in a row, and gives
/// the space back once the activity has been gone for `exitDelay`, so a single stray sample never
/// makes the island blink.
public struct NotchYieldDebouncer: Equatable, Sendable {
    public static let defaultEnterSamples = 2
    public static let defaultExitDelay: TimeInterval = 0.5

    public let enterSamples: Int
    public let exitDelay: TimeInterval
    public private(set) var consecutiveSightings = 0
    public private(set) var lastSeenAt: Date?
    public private(set) var isYielding = false

    public init(enterSamples: Int = NotchYieldDebouncer.defaultEnterSamples,
                exitDelay: TimeInterval = NotchYieldDebouncer.defaultExitDelay) {
        self.enterSamples = max(1, enterSamples)
        self.exitDelay = exitDelay
    }

    /// Feeds one probe result; returns the new yielding state.
    @discardableResult
    public mutating func record(detected: Bool, at now: Date) -> Bool {
        if detected {
            consecutiveSightings += 1
            lastSeenAt = now
            if consecutiveSightings >= enterSamples { isYielding = true }
        } else {
            consecutiveSightings = 0
            if isYielding, let lastSeenAt, now.timeIntervalSince(lastSeenAt) >= exitDelay {
                isYielding = false
            }
        }
        return isYielding
    }

    /// One sighting short of yielding: worth probing again soon instead of a whole poll later.
    public var isPendingEnter: Bool { !isYielding && consecutiveSightings > 0 }

    /// Activity gone but the exit delay not yet over: probe again when it ends.
    public func isPendingExit(at now: Date) -> Bool {
        guard isYielding, consecutiveSightings == 0, let lastSeenAt else { return false }
        return now.timeIntervalSince(lastSeenAt) < exitDelay
    }
}

/// An audio output device as CoreAudio lists it.
public struct AudioOutputDeviceInfo: Equatable, Sendable {
    public let uid: String
    public let transportType: UInt32

    public init(uid: String, transportType: UInt32) {
        self.uid = uid
        self.transportType = transportType
    }

    /// `kAudioDeviceTransportTypeBluetooth` ('blue') and `kAudioDeviceTransportTypeBluetoothLE`
    /// ('blea'), spelled out so this file does not need CoreAudio.
    public static let bluetoothTransportTypes: Set<UInt32> = [0x626C_7565, 0x626C_6561]

    public var isBluetooth: Bool { Self.bluetoothTransportTypes.contains(transportType) }
}

/// Fallback signal for AirPods and other Bluetooth headphones: when one appears in the audio device
/// list the system shows its connection HUD in the notch, so the island yields for a fixed time.
public enum BluetoothAudioYield {
    /// How long to stay out of the way after a Bluetooth output device appears. The macOS AirPods
    /// notch animation runs about 8–10 seconds; 6s (052) gave the space back while it was still
    /// showing. Tune here.
    public static let yieldDuration: TimeInterval = 9.0

    /// UIDs of Bluetooth output devices in `current` that were not in `knownUIDs`.
    public static func newBluetoothDevices(knownUIDs: Set<String>, current: [AudioOutputDeviceInfo]) -> [String] {
        current.filter { $0.isBluetooth && !knownUIDs.contains($0.uid) }.map(\.uid)
    }

    /// Bluetooth output UIDs currently present (the next `knownUIDs`). A device that leaves and
    /// comes back counts as new again, the way the system shows its HUD again.
    public static func bluetoothUIDs(in current: [AudioOutputDeviceInfo]) -> Set<String> {
        Set(current.filter(\.isBluetooth).map(\.uid))
    }

    /// End of the yield window after a device appeared at `now`, extending (never shortening) one
    /// already running.
    public static func yieldDeadline(appearedAt now: Date, existing: Date?) -> Date {
        let candidate = now.addingTimeInterval(yieldDuration)
        guard let existing else { return candidate }
        return max(existing, candidate)
    }
}

/// Which CoreAudio signal reported a Bluetooth output first (diagnostics only).
public enum BluetoothConnectSource: String, Equatable, Sendable {
    /// `kAudioHardwarePropertyDevices`: the device list gained a Bluetooth output.
    case deviceList
    /// `kAudioHardwarePropertyDefaultOutputDevice`: the default output became a Bluetooth device
    /// not in the last device list (macOS switches output to AirPods as they connect).
    case defaultOutput
}

/// Merges the CoreAudio signals for "a Bluetooth output just connected": whichever arrives first
/// triggers, the others for the same device are dropped. Never looks at the Bluetooth pairing
/// list; only UIDs of audio outputs CoreAudio already lists, kept in memory and never logged.
public struct BluetoothConnectMerger: Equatable, Sendable {
    /// A device that triggered this recently does not trigger again (a second signal for the same
    /// connection, or a quick drop-and-reconnect while the system HUD is still up).
    public static let dedupeWindow: TimeInterval = 3

    /// Bluetooth output UIDs present; `nil` until the first device list (the baseline), so
    /// headphones already connected at launch do not count as new.
    public private(set) var knownUIDs: Set<String>?
    public private(set) var lastTriggerAt: [String: Date] = [:]

    public init() {}

    /// A device list read. Returns the UIDs that trigger now (empty for the baseline).
    public mutating func ingestDeviceList(_ devices: [AudioOutputDeviceInfo], at now: Date) -> [String] {
        let current = BluetoothAudioYield.bluetoothUIDs(in: devices)
        guard let known = knownUIDs else {
            knownUIDs = current
            return []
        }
        knownUIDs = current
        let fresh = BluetoothAudioYield.newBluetoothDevices(knownUIDs: known, current: devices)
        return fresh.filter { claim($0, at: now) }
    }

    /// The default output changed to `device` (nil: none / unreadable). Returns the UIDs that
    /// trigger now: a Bluetooth output not in the last device list.
    public mutating func ingestDefaultOutput(_ device: AudioOutputDeviceInfo?, at now: Date) -> [String] {
        guard var known = knownUIDs, let device, device.isBluetooth, !known.contains(device.uid) else { return [] }
        known.insert(device.uid)
        knownUIDs = known
        return claim(device.uid, at: now) ? [device.uid] : []
    }

    private mutating func claim(_ uid: String, at now: Date) -> Bool {
        if let last = lastTriggerAt[uid], now.timeIntervalSince(last) < Self.dedupeWindow { return false }
        lastTriggerAt[uid] = now
        return true
    }
}

/// Why the island is out of the way, if it is.
public enum NotchYieldReason: String, Equatable, Sendable {
    case systemWindow
    case systemIslandPixel
    case bluetoothAudio
}

public enum NotchYieldPolicy {
    /// Where the collapsed island goes while the system shows an activity in the notch: the yield
    /// bubble right of it, whatever the slot setting (fixed positions included; the setting comes
    /// back by itself once `reason` is nil again). On a screen without a hardware cutout the
    /// Bluetooth signal alone does not move it: the system draws its AirPods HUD at the notch of
    /// the built-in display, not on an external one; a window actually seen at the top centre does.
    public static func slot(base: IslandSlotMode, reason: NotchYieldReason?, screenHasCutout: Bool) -> IslandSlotMode {
        guard let reason else { return base }
        if reason == .systemIslandPixel && base == .leftCompactPill { return .leftCompactPill }
        if !screenHasCutout && reason == .bluetoothAudio { return base }
        return .rightYieldBubble
    }

    /// Combines the debounced window signal, pixel-strip signal, and Bluetooth timer.
    public static func reason(
        windowYielding: Bool,
        pixelYielding: Bool = false,
        bluetoothYieldUntil: Date?,
        now: Date
    ) -> NotchYieldReason? {
        if windowYielding { return .systemWindow }
        if pixelYielding { return .systemIslandPixel }
        if let until = bluetoothYieldUntil, now < until { return .bluetoothAudio }
        return nil
    }

    /// Diagnostic log switch: `TOKENISLE_NOTCH_DIAG=1` (also `true` / `yes` / `on`). Off by default.
    public static func diagnosticsEnabled(environment: [String: String]) -> Bool {
        let raw = (environment["TOKENISLE_NOTCH_DIAG"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
    }

    /// Diagnostic timestamps: ISO 8601 in UTC with milliseconds (`2026-12-12T01:12:18.123Z`).
    public static func diagnosticTimestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    /// Whole milliseconds from `start` to `end` (never negative).
    public static func milliseconds(from start: Date, to end: Date) -> Int {
        max(0, Int((end.timeIntervalSince(start) * 1000).rounded()))
    }

    /// "Something says a system notch activity started / ended", with the signal's own time.
    public static func triggerLine(timestamp: String, event: String, source: String, detail: String? = nil) -> String {
        "\(timestamp) trigger \(event) source=\(source)" + (detail.map { " \($0)" } ?? "")
    }

    /// The panel applied a slot: `+N ms` since the trigger that caused it.
    public static func slotAppliedLine(timestamp: String, from: IslandSlotMode, to: IslandSlotMode,
                                       triggerSource: String?, elapsedMs: Int?) -> String {
        let what = to.isNotchYieldBubble ? "move to side bubble" : (from.isNotchYieldBubble ? "back from side bubble" : "slot change")
        var line = "\(timestamp) slot applied \(from.rawValue) -> \(to.rawValue) (\(what))"
        if let elapsedMs, let triggerSource {
            line += " +\(elapsedMs)ms since trigger \(triggerSource)"
        }
        return line
    }

    /// `x 496 y 0 w 520 h 780`, whole points.
    public static func rectText(_ r: CGRect) -> String {
        String(format: "x %.0f y %.0f w %.0f h %.0f", r.minX, r.minY, r.width, r.height)
    }

    /// 055: the island's windows right before / after a slot change (AppKit coordinates, origin
    /// bottom-left of the primary display). No titles, no content.
    public static func panelStateLine(
        timestamp: String, phase: String, slot: IslandSlotMode,
        panelFrame: CGRect, level: Int, isVisible: Bool, alpha: Double, screenFrame: CGRect,
        hitFrame: CGRect?, hitLevel: Int?, hitVisible: Bool
    ) -> String {
        var line = "\(timestamp) panel \(phase) slot=\(slot.rawValue) frame=[\(rectText(panelFrame))] level=\(level)"
            + " visible=\(isVisible ? 1 : 0) alpha=" + String(format: "%.2f", alpha)
            + " screen=[\(rectText(screenFrame))]"
        if let hitFrame, let hitLevel {
            line += " hit=[\(rectText(hitFrame))] hitLevel=\(hitLevel) hitVisible=\(hitVisible ? 1 : 0)"
        } else {
            line += " hit=-"
        }
        return line
    }

    /// 055: where SwiftUI actually laid out the island shell (canvas coordinates, origin top-left,
    /// offset included), and the same rect in Quartz screen coordinates (origin top-left of the
    /// primary display, like the window list), so it can be compared with the window bounds.
    public static func islandFrameLine(timestamp: String, slot: IslandSlotMode, state: String,
                                       canvasFrame: CGRect, quartzFrame: CGRect?) -> String {
        "\(timestamp) island frame slot=\(slot.rawValue) state=\(state) canvas=[\(rectText(canvasFrame))]"
            + " screen=" + (quartzFrame.map { "[\(rectText($0))]" } ?? "-")
    }

    /// The island's frame in Quartz screen coordinates from its frame in the canvas (top-left
    /// origin) and the canvas panel's AppKit frame.
    public static func quartzFrame(ofCanvasRect r: CGRect, panelFrame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let panelTopQuartz = primaryScreenHeight - panelFrame.maxY
        return CGRect(x: panelFrame.minX + r.minX, y: panelTopQuartz + r.minY, width: r.width, height: r.height)
    }

    /// 055: Tokenisle's own on-screen windows as the window list reports them (owner, pid, layer,
    /// alpha, bounds; no titles). The notch probe filters our pid out, so these are logged apart.
    public static func ownWindowsLine(timestamp: String, label: String, windows: [NotchWindowSample]) -> String {
        let list = windows.map { w in
            "\(w.ownerName)[pid \(w.ownerPID) layer \(w.layer) alpha "
                + String(format: "%.2f", w.alpha) + " \(rectText(w.bounds))]"
        }.joined(separator: " ")
        return "\(timestamp) own windows \(label) \(list.isEmpty ? "-" : list)"
    }

    /// One diagnostic line: owner names, layers, alpha and bounds only (no window titles).
    public static func diagnosticLine(windows: [NotchWindowSample], reason: NotchYieldReason?, timestamp: String) -> String {
        let list = windows.map { w in
            "\(w.ownerName)[pid \(w.ownerPID) layer \(w.layer) alpha "
                + String(format: "%.2f x %.0f y %.0f w %.0f h %.0f]",
                         w.alpha, w.bounds.minX, w.bounds.minY, w.bounds.width, w.bounds.height)
        }.joined(separator: " ")
        return "\(timestamp) yield=\(reason?.rawValue ?? "none") windows=\(list.isEmpty ? "-" : list)"
    }
}

/// `TOKENISLE_NOTCH_DIAG=1` only: which distributed notifications to note (name only, never the
/// object or user info), so a test run shows what public signal Focus / AirPods actually send.
public struct DistributedNotificationSniffer: Equatable, Sendable {
    public static let keywords = ["focus", "donotdisturb", "dnd", "bluetooth", "audio", "airpods",
                                  "controlcenter", "screenlock", "notch", "headphone"]
    /// Lines per launch, at most.
    public static let defaultMaxLines = 400
    /// The same name is noted at most once in this interval.
    public static let repeatInterval: TimeInterval = 1

    public let maxLines: Int
    public private(set) var written = 0
    public private(set) var lastWritten: [String: Date] = [:]

    public init(maxLines: Int = DistributedNotificationSniffer.defaultMaxLines) {
        self.maxLines = maxLines
    }

    public static func isInteresting(_ name: String) -> Bool {
        let lower = name.lowercased()
        return keywords.contains { lower.contains($0) }
    }

    /// Whether to write a line for `name` now (and counts it).
    public mutating func shouldRecord(_ name: String, at now: Date) -> Bool {
        guard written < maxLines, Self.isInteresting(name) else { return false }
        if let last = lastWritten[name], now.timeIntervalSince(last) < Self.repeatInterval { return false }
        lastWritten[name] = now
        written += 1
        return true
    }

    public static func line(timestamp: String, name: String) -> String {
        "\(timestamp) distnote name=\(name)"
    }
}

/// Measured opaque span of `MenuBarAgent`'s layer-26 top-center strip.
public struct SystemIslandPixelMeasurement: Equatable, Sendable {
    public let hasSystemIsland: Bool
    public let opaqueWidth: CGFloat
    public let rightEdgeFromCenter: CGFloat

    public init(hasSystemIsland: Bool, opaqueWidth: CGFloat, rightEdgeFromCenter: CGFloat) {
        self.hasSystemIsland = hasSystemIsland
        self.opaqueWidth = opaqueWidth
        self.rightEdgeFromCenter = rightEdgeFromCenter
    }
}

/// Pure alpha-row analyzer for `MenuBarAgent`'s top-center strip (used by `MenuBarAgentPixelMonitor`).
public enum MenuBarAgentIslandAnalyzer {
    public static let stripWidth: CGFloat = 360
    public static let stripHeight: CGFloat = 44
    public static let sampleRowY: Int = 23
    public static let sampleRowYs: [Int] = [16, 23, 30]
    public static let alphaThreshold: UInt8 = 24
    public static let idleCutoutMargin: CGFloat = 18
    public static let maxYieldBubbleOffsetX: CGFloat = 195

    public static func mergeAlphaRows(_ rows: [[UInt8]]) -> [UInt8] {
        guard let first = rows.first, !first.isEmpty else { return [] }
        var merged = first
        for row in rows.dropFirst() {
            let count = min(merged.count, row.count)
            for i in 0..<count {
                if row[i] > merged[i] {
                    merged[i] = row[i]
                }
            }
        }
        return merged
    }

    public static func analyzeAlphaRow(_ alphas: [UInt8], cutoutWidth: CGFloat) -> SystemIslandPixelMeasurement {
        guard !alphas.isEmpty else {
            return SystemIslandPixelMeasurement(hasSystemIsland: false, opaqueWidth: 0, rightEdgeFromCenter: 0)
        }
        var runs: [ClosedRange<Int>] = []
        var runStart: Int?
        var gapCount = 0

        for i in 0..<alphas.count {
            if alphas[i] >= alphaThreshold {
                if runStart == nil {
                    runStart = i
                }
                gapCount = 0
            } else if let start = runStart {
                gapCount += 1
                if gapCount > 2 {
                    let end = i - gapCount
                    if end >= start {
                        runs.append(start...end)
                    }
                    runStart = nil
                    gapCount = 0
                }
            }
        }
        if let start = runStart {
            var end = alphas.count - 1
            while end > start && alphas[end] < alphaThreshold {
                end -= 1
            }
            if end >= start {
                runs.append(start...end)
            }
        }

        let validRuns = runs.filter { ($0.upperBound - $0.lowerBound + 1) >= 12 }
        guard let first = validRuns.first, let last = validRuns.last else {
            return SystemIslandPixelMeasurement(hasSystemIsland: false, opaqueWidth: 0, rightEdgeFromCenter: 0)
        }

        let leftmost = first.lowerBound
        let rightmost = last.upperBound
        let spanWidth = CGFloat(rightmost - leftmost + 1)
        let fullBarThreshold = CGFloat(alphas.count) - 4
        if spanWidth >= fullBarThreshold {
            return SystemIslandPixelMeasurement(
                hasSystemIsland: false,
                opaqueWidth: spanWidth,
                rightEdgeFromCenter: 0
            )
        }
        let safeCutout = cutoutWidth.isFinite ? cutoutWidth : 59
        let idleLimit = max(safeCutout, 59) + idleCutoutMargin
        let hasSystemIsland = spanWidth > idleLimit
        let rightEdgeFromCenter = max(0, CGFloat(rightmost) - CGFloat(alphas.count) * 0.5)
        return SystemIslandPixelMeasurement(
            hasSystemIsland: hasSystemIsland,
            opaqueWidth: spanWidth,
            rightEdgeFromCenter: rightEdgeFromCenter
        )
    }

    public static func shouldRunPixelProbe(
        enhancedEnabled: Bool,
        menuBarVisible: Bool,
        hasHardwareCutout: Bool
    ) -> Bool {
        enhancedEnabled && menuBarVisible && hasHardwareCutout
    }

    public static func pixelProbeInterval(isYielding: Bool, pollInterval: TimeInterval) -> TimeInterval {
        if isYielding { return 0.4 }
        return pollInterval > 1.2 ? max(pollInterval, 1.5) : 0.8
    }

    public static func yieldBubbleOffsetX(
        measuredRightEdge: CGFloat?,
        presentationStyle: IslandPresentationStyle
    ) -> CGFloat {
        let fallback = presentationStyle == .legacyNotch
            ? DynamicIslandGeometry.notchYieldLegacyBubbleOffsetX
            : DynamicIslandGeometry.rightBubbleMusicOffsetX
        if let edge = measuredRightEdge, edge.isFinite, edge > 0 {
            let dynamic = edge + DynamicIslandGeometry.nativeIslandGap + DynamicIslandGeometry.rightBubbleDiameter * 0.5
            return min(max(dynamic, fallback), maxYieldBubbleOffsetX)
        }
        return fallback
    }
}

/// Append-only diagnostic log for `TOKENISLE_NOTCH_DIAG=1` (`notch-diag.log` in the app's data
/// directory). Stops writing once the file reaches `maxBytes`; it never deletes or truncates.
public final class NotchDiagnosticsLog: @unchecked Sendable {
    public static let fileName = "notch-diag.log"
    public static let maxBytes: UInt64 = 512 * 1024

    public let fileURL: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent(Self.fileName)
    }

    public func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end < Self.maxBytes else { return }
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}
