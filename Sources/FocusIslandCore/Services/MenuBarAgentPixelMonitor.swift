import Foundation
import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Opt-in pixel-alpha monitor for `MenuBarAgent`'s layer-26 top-center strip.
/// Captures ONLY the `360x44pt` top-center region of the system `MenuBarAgent` window (never
/// any user windows) and inspects only its alpha channel to detect iPhone Live Activities
/// (phone calls, timers, deliveries) that publish no audio or camera signals.
public actor MenuBarAgentPixelMonitor {
    private var cachedWindow: SCWindow?

    public init() {}

    public nonisolated static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public nonisolated static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public nonisolated static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }

    public func invalidateCache() {
        cachedWindow = nil
    }

    public func sample(cutoutCenterX: CGFloat, cutoutWidth: CGFloat) async -> SystemIslandPixelMeasurement? {
        guard Self.hasScreenRecordingPermission() else { return nil }

        let window: SCWindow
        if let cached = cachedWindow, cached.isOnScreen {
            window = cached
        } else {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let candidates = content.windows.filter { $0.owningApplication?.applicationName == "MenuBarAgent" }
                guard let found = candidates.first(where: { $0.windowLayer == 26 }) else {
                    return nil
                }
                cachedWindow = found
                window = found
            } catch {
                cachedWindow = nil
                return nil
            }
        }

        let stripW = min(MenuBarAgentIslandAnalyzer.stripWidth, window.frame.width)
        let stripH = min(MenuBarAgentIslandAnalyzer.stripHeight, window.frame.height)
        guard stripW > 0, stripH > 0 else { return nil }

        let maxX = max(0, window.frame.width - stripW)
        let sourceX = min(max(round(cutoutCenterX - stripW * 0.5) - window.frame.minX, 0), maxX)

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: sourceX, y: 0, width: stripW, height: stripH)
        cfg.width = Int(stripW)
        cfg.height = Int(stripH)
        cfg.showsCursor = false
        cfg.backgroundColor = .clear

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            cachedWindow = nil
            return nil
        }

        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drew = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }

        let rows: [[UInt8]] = MenuBarAgentIslandAnalyzer.sampleRowYs.map { targetY in
            let rowY = min(max(0, targetY), h - 1)
            let rowOffset = rowY * w * 4
            return (0..<w).map { pixels[rowOffset + $0 * 4 + 3] }
        }
        let alphas = MenuBarAgentIslandAnalyzer.mergeAlphaRows(rows)
        return MenuBarAgentIslandAnalyzer.analyzeAlphaRow(alphas, cutoutWidth: cutoutWidth)
    }
}
