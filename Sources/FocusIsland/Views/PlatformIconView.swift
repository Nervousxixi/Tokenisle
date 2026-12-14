import SwiftUI
import AppKit
import TokenisleCore

/// Each platform's real logo, taken from its app installed on this Mac. Nothing is bundled; when
/// the app is not installed the generic symbol is shown instead.
struct PlatformIconView: View {
    let platform: AIPlatform
    var size: CGFloat = 14
    var fallbackTint: Color = .accentColor

    private static var cache: [AIPlatform: NSImage] = [:]
    private static var missing: Set<AIPlatform> = []

    private static func appNames(_ platform: AIPlatform) -> [String] {
        switch platform {
        case .claude: return ["Claude"]
        case .antigravity: return ["Antigravity", "Antigravity IDE"]
        case .gemini: return ["Gemini"]
        case .chatgpt: return ["ChatGPT", "Codex"]
        case .muse: return ["Muse"]
        case .grokBot: return ["Grok Bot", "Grok"]
        }
    }

    static func icon(for platform: AIPlatform) -> NSImage? {
        if let cached = cache[platform] { return cached }
        if missing.contains(platform) { return nil }
        let roots = ["/Applications", NSHomeDirectory() + "/Applications"]
        for name in appNames(platform) {
            for root in roots {
                let path = "\(root)/\(name).app"
                if FileManager.default.fileExists(atPath: path) {
                    let image = NSWorkspace.shared.icon(forFile: path)
                    cache[platform] = image
                    return image
                }
            }
        }
        missing.insert(platform)
        return nil
    }

    var body: some View {
        if let image = Self.icon(for: platform) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: platform.symbolName)
                .font(.system(size: size * 0.75, weight: .semibold))
                .foregroundStyle(fallbackTint)
                .frame(width: size, height: size)
        }
    }
}

/// Click, then press the new combination. Escape cancels.
///
/// Which button records is shared state owned by Settings (`HotkeyRecorderState`), so clicking the
/// other button or turning global shortcuts off ends this one. Recording also ends when its window
/// closes or stops being key: Settings is reused rather than released when closed, so
/// `.onDisappear` alone would leave the key monitor swallowing typing in other windows.
struct HotkeyRecorderButton: View {
    let action: HotkeyAction
    @Binding var binding: HotkeyBinding
    @Binding var recorder: HotkeyRecorderState
    var isEnglish: Bool = false
    @State private var monitor: Any?
    @State private var recordingWindow: NSWindow?
    @State private var rejected = false

    private var recording: Bool { recorder.isRecording(action) }

    var body: some View {
        Button {
            recorder.toggle(action)
        } label: {
            Text(recording ? HotkeyBinding.recorderPrompt(rejected: rejected, english: isEnglish) : binding.displayString)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .frame(minWidth: 108)
        }
        .controlSize(.small)
        .onChange(of: recording) { _, isRecording in
            if isRecording { installMonitor() } else { removeMonitor() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            endIfRecordingWindow(note.object)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            endIfRecordingWindow(note.object)
        }
        .onDisappear { finish() }
    }

    private func endIfRecordingWindow(_ object: Any?) {
        guard recording, let window = object as? NSWindow, window === recordingWindow else { return }
        finish()
    }

    private func installMonitor() {
        removeMonitor()
        rejected = false
        recordingWindow = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            // Only keys typed into the window that is recording; anything else passes through.
            if let window = recordingWindow, event.window !== window {
                return event
            }
            if event.keyCode == 53 {
                finish()
                return nil
            }
            var mods = 0
            if event.modifierFlags.contains(.control) { mods |= HotkeyBinding.controlBit }
            if event.modifierFlags.contains(.option) { mods |= HotkeyBinding.optionBit }
            if event.modifierFlags.contains(.shift) { mods |= HotkeyBinding.shiftBit }
            if event.modifierFlags.contains(.command) { mods |= HotkeyBinding.commandBit }
            let candidate = HotkeyBinding(keyCode: Int(event.keyCode), modifiers: mods)
            if candidate.isUsable {
                binding = candidate
                finish()
            } else {
                rejected = true
            }
            return nil
        }
    }

    /// Ends this button's recording now; does not touch the other button's.
    private func finish() {
        recorder.stop(action)
        removeMonitor()
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingWindow = nil
    }
}
