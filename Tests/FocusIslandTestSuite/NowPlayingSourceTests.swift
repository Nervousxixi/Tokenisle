import Foundation
import CoreGraphics
import TokenisleCore

/// 057: music counts as playing from the system's Now Playing answer, whichever app holds it
/// (Apple Music, Spotify, music.youtube.com in a browser, a YouTube Music desktop wrapper or PWA);
/// apps without a Now Playing session (calls, plain audio) do not move the island.
extension TokenisleTestRunner {
    static func runNowPlayingSourceTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        typealias M = SystemMediaMonitor

        // MARK: Helper running (pill cutout): only the Now Playing answer counts
        do {
            // Any player macOS reports as Now Playing and playing: the helper prints "2".
            // Measured on Toby's Mac 2026-12-13: Spotify -> client com.spotify.client, playing true;
            // an MPNowPlayingInfoCenter client (how Chromium browsers and Electron wrappers publish,
            // e.g. YouTube Music in Chrome / Arc / Edge, th-ch/youtube-music, Pear Desktop, a Chrome
            // PWA) -> playing true. No bundle id is ever looked at.
            var buf = Data("2\n".utf8)
            let parsed = NowPlayingOutputParser.drain(&buf)
            check(parsed == .some(.playing), "helper '2' (any Now Playing app, e.g. YouTube Music in a browser) parses as playing")
            for (out, cpl) in [(false, false), (true, false), (false, true), (true, true)] {
                check(M.mediaAudioActive(nowPlaying: .playing, outputDeviceRunning: out, explicitPlayerPlaying: cpl),
                      "Now Playing playing (out \(out), Music/Spotify note \(cpl)): music active")
            }
            // A call / meeting app or a plain sound keeps the output device running but has no Now
            // Playing session: not music, the island stays in the centre.
            check(!M.mediaAudioActive(nowPlaying: .inactive, outputDeviceRunning: true, explicitPlayerPlaying: false),
                  "audio without a Now Playing session (meeting app, plain sound): not music")
            check(!M.mediaAudioActive(nowPlaying: .pausedWithItem, outputDeviceRunning: true, explicitPlayerPlaying: false),
                  "Now Playing paused with a track (paused YouTube Music tab) while other audio runs: not music")
            // The Music / Spotify notification no longer overrides the helper (unchanged from v1.1.1).
            check(!M.mediaAudioActive(nowPlaying: .inactive, outputDeviceRunning: false, explicitPlayerPlaying: true),
                  "stale Music/Spotify 'Playing' note with Now Playing inactive: helper wins, not music")
        }

        // MARK: No helper answer: the v1.1.1 fallback, unchanged
        do {
            check(M.mediaAudioActive(nowPlaying: nil, outputDeviceRunning: true, explicitPlayerPlaying: false), "no helper: output device running counts (any app)")
            check(M.mediaAudioActive(nowPlaying: nil, outputDeviceRunning: false, explicitPlayerPlaying: true), "no helper: Music / Spotify notification counts")
            check(!M.mediaAudioActive(nowPlaying: nil, outputDeviceRunning: false, explicitPlayerPlaying: false), "no helper, nothing playing: not music")
        }

        // MARK: Playing -> music bubble, stopped -> centre (Apple Music / Spotify / YouTube Music alike)
        do {
            let playing = M.mediaAudioActive(nowPlaying: .playing, outputDeviceRunning: true, explicitPlayerPlaying: false)
            check(M.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: playing, captureActive: false) == .rightSecondaryMusic,
                  "YouTube Music playing (Now Playing '2'): music bubble")
            let stopped = M.mediaAudioActive(nowPlaying: .inactive, outputDeviceRunning: false, explicitPlayerPlaying: false)
            check(M.resolveSlot(override: .automatic, menuBarVisible: true, audioActive: stopped, captureActive: false) == .centerPrimary,
                  "player stopped / closed: back to the centre")
            check(M.pauseDebounceInterval(for: .inactive) < M.pauseDebounceInterval(for: .pausedWithItem),
                  "closed player returns to the centre sooner than a paused one (system island lingers)")
        }

        // MARK: Where the music bubble exists at all
        do {
            let primary = CGSize(width: 180, height: 33)
            let pill = DynamicIslandGeometry.collapsedDrawnSize(slotMode: .rightSecondaryMusic, primarySize: primary, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland)
            check(pill.width == DynamicIslandGeometry.rightBubbleDiameter, "pill cutout: music slot is drawn as the side bubble")
            check(DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, presentationStyle: .floatingPill, cutoutStyle: .dynamicIsland) == DynamicIslandGeometry.rightBubbleMusicOffsetX,
                  "pill cutout: music bubble beside the system island")
            // Classic notch / no cutout: macOS shows no music island there, so the island never
            // moves for music (any app, Apple Music included). Unchanged from v1.1.1.
            let notch = DynamicIslandGeometry.collapsedDrawnSize(slotMode: .rightSecondaryMusic, primarySize: primary, presentationStyle: .legacyNotch, cutoutStyle: .notch)
            check(notch == primary && DynamicIslandGeometry.collapsedOffsetX(slotMode: .rightSecondaryMusic, presentationStyle: .legacyNotch, cutoutStyle: .notch) == 0,
                  "classic notch: no music bubble, island stays in place for every player")
            let none = DynamicIslandGeometry.collapsedDrawnSize(slotMode: .rightSecondaryMusic, primarySize: primary, presentationStyle: .floatingPill, cutoutStyle: .none)
            check(none == primary, "no cutout: no music bubble, island stays in place for every player")
            check(!M.shouldRunNowPlayingHelper(showDynamicIsland: true, presentationStyle: .legacyNotch, slotOverride: .automatic, hasHardwareCutout: true),
                  "classic notch: Now Playing helper not run (nothing to yield to)")
        }

        // MARK: Diagnostic line (TOKENISLE_NOTCH_DIAG=1 only)
        do {
            let ts = "2026-12-13T22:00:00.000Z"
            check(NowPlayingDiagnostics.line(timestamp: ts, state: .playing) == "\(ts) nowPlaying -> playing (music bubble)", "diag: playing line")
            check(NowPlayingDiagnostics.line(timestamp: ts, state: .pausedWithItem).hasSuffix("nowPlaying -> pausedWithItem (centre after the pause wait)"), "diag: paused line")
            check(NowPlayingDiagnostics.line(timestamp: ts, state: .inactive).hasSuffix("nowPlaying -> inactive (centre)"), "diag: inactive line")
            check(NowPlayingDiagnostics.line(timestamp: ts, state: nil).contains("unknown"), "diag: helper silent line")
        }
    }
}
