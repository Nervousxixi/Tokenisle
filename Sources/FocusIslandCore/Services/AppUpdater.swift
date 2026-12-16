import AppKit
import CryptoKit
import Foundation

public enum UpdateInstallState: Equatable, Sendable {
    case idle
    case downloading(progress: Double, receivedBytes: Int64, totalBytes: Int64)
    case verifying
    case installing
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .downloading, .verifying, .installing: return true
        case .idle, .failed: return false
        }
    }
}

public enum UpdateInstallError: Error, Equatable, Sendable {
    case noDownloadAsset
    case untrustedDownloadURL
    case notRunningFromAppBundle
    case appTranslocated
    case targetDirectoryNotWritable(String)
    case downloadFailed(String)
    case checksumMismatch
    case extractionFailed
    case invalidAppBundle(String)
    case codeSignVerificationFailed
    case relaunchFailed(String)

    public func message(language: ResolvedLanguage) -> String {
        switch self {
        case .noDownloadAsset:
            return L10n.t("此版本未附带可自动下载的安装包，请前往 GitHub 手动下载。", "This release has no downloadable zip asset. Please download manually from GitHub.", language: language)
        case .untrustedDownloadURL:
            return L10n.t("下载地址未通过安全校验，已中止。", "Download URL failed trust verification.", language: language)
        case .notRunningFromAppBundle:
            return L10n.t("当前不是从 .app 应用包运行，无法自动覆盖安装。", "Not running from an .app bundle; please update manually.", language: language)
        case .appTranslocated:
            return L10n.t("应用正在系统随机化隔离路径中运行，请先将 Tokenisle.app 移入“应用程序”文件夹。", "App is running from an App Translocation path. Move Tokenisle.app to Applications first.", language: language)
        case .targetDirectoryNotWritable(let dir):
            return L10n.t("没有权限写入目标目录（\(dir)），请前往 GitHub 手动替换。", "Destination folder is not writable (\(dir)). Please replace manually from GitHub.", language: language)
        case .downloadFailed(let detail):
            return L10n.t("下载更新失败：\(detail)", "Download failed: \(detail)", language: language)
        case .checksumMismatch:
            return L10n.t("安装包 SHA-256 校验不匹配，已中止安装。", "Installer SHA-256 checksum mismatch. Aborting.", language: language)
        case .extractionFailed:
            return L10n.t("解压更新包失败。", "Failed to extract update archive.", language: language)
        case .invalidAppBundle(let reason):
            return L10n.t("更新包内容校验失败：\(reason)", "Extracted app bundle is invalid: \(reason)", language: language)
        case .codeSignVerificationFailed:
            return L10n.t("新版本应用签名完整性校验失败，已中止安装。", "Code signature verification failed for the downloaded app.", language: language)
        case .relaunchFailed(let detail):
            return L10n.t("启动替换脚本失败：\(detail)", "Failed to launch installer helper: \(detail)", language: language)
        }
    }
}

/// Built-in, zero-dependency pure-Swift in-app updater:
/// 1. Downloads the release `.zip` from GitHub Releases with live progress.
/// 2. Verifies SHA-256 digest (when provided by GitHub or release notes).
/// 3. Extracts via `ditto`, checks bundle ID / newer version / executable / `codesign --verify`,
///    and strips `com.apple.quarantine`.
/// 4. Spawns a detached POSIX helper that waits for the current PID to exit, atomically swaps
///    the `.app` bundle (with automatic rollback on failure), and relaunches Tokenisle.
@MainActor
public final class AppUpdater: ObservableObject {
    @Published public private(set) var state: UpdateInstallState = .idle

    private var activeTask: Task<Void, Never>?
    private var activeDelegate: DownloadDelegate?

    public nonisolated static let expectedBundleIdentifier = "io.github.nervousxixi.Tokenisle"
    public nonisolated static let maxDownloadBytes: Int64 = 150 * 1024 * 1024

    public init() {}

    public func reset() {
        cancel()
        state = .idle
    }

    public func cancel() {
        activeDelegate?.cancel()
        activeDelegate = nil
        activeTask?.cancel()
        activeTask = nil
        if case .downloading = state {
            state = .idle
        }
    }

    public func downloadAndInstall(
        _ info: UpdateInfo,
        currentVersion: String,
        language: ResolvedLanguage,
        targetAppURL: URL = Bundle.main.bundleURL,
        onWillTerminate: @escaping @MainActor () -> Void
    ) {
        guard !state.isBusy else { return }

        guard let downloadURL = info.downloadURL else {
            state = .failed(UpdateInstallError.noDownloadAsset.message(language: language))
            return
        }
        guard UpdateCheckPolicy.isTrustedDownloadURL(downloadURL) else {
            state = .failed(UpdateInstallError.untrustedDownloadURL.message(language: language))
            return
        }
        if case .failure(let err) = Self.canReplaceInPlace(bundleURL: targetAppURL) {
            state = .failed(err.message(language: language))
            return
        }

        state = .downloading(progress: 0, receivedBytes: 0, totalBytes: info.assetSize ?? 0)

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TokenisleUpdate-\(UUID().uuidString)", isDirectory: true)
            var keepStagingForInstaller = false

            defer {
                self.activeDelegate = nil
                self.activeTask = nil
                if !keepStagingForInstaller {
                    try? FileManager.default.removeItem(at: stagingDir)
                }
            }

            do {
                try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                let zipURL = stagingDir.appendingPathComponent("Tokenisle-update.zip")

                try await self.downloadFile(from: downloadURL, to: zipURL, expectedTotal: info.assetSize ?? 0)
                try Task.checkCancellation()

                self.state = .verifying

                if let expected = info.expectedSHA256 {
                    let actual = try Self.sha256Hex(of: zipURL)
                    guard actual == expected.lowercased() else {
                        throw UpdateInstallError.checksumMismatch
                    }
                }

                let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let dittoExit = try await Self.runProcess(
                    "/usr/bin/ditto",
                    arguments: ["-x", "-k", zipURL.path, extractDir.path]
                )
                guard dittoExit == 0 else {
                    throw UpdateInstallError.extractionFailed
                }

                let stagedAppURL = Self.findAppBundle(in: extractDir)
                guard let stagedAppURL else {
                    throw UpdateInstallError.invalidAppBundle("Tokenisle.app not found")
                }

                if case .failure(let err) = Self.validateExtractedApp(
                    at: stagedAppURL,
                    expectedBundleID: Self.expectedBundleIdentifier,
                    currentVersion: currentVersion
                ) {
                    throw err
                }

                let codesignExit = try await Self.runProcess(
                    "/usr/bin/codesign",
                    arguments: ["--verify", "--deep", "--strict", stagedAppURL.path]
                )
                guard codesignExit == 0 else {
                    throw UpdateInstallError.codeSignVerificationFailed
                }

                // Best-effort strip quarantine attribute so future launches stay frictionless.
                _ = try? await Self.runProcess(
                    "/usr/bin/xattr",
                    arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path]
                )

                self.state = .installing
                keepStagingForInstaller = true

                let helper = Process()
                helper.executableURL = URL(fileURLWithPath: "/bin/sh")
                helper.arguments = [
                    "-c",
                    Self.atomicReplaceAndRelaunchScript,
                    "tokenisle-updater",
                    String(ProcessInfo.processInfo.processIdentifier),
                    targetAppURL.path,
                    stagedAppURL.path,
                    stagingDir.path
                ]
                helper.standardInput = FileHandle.nullDevice
                helper.standardOutput = FileHandle.nullDevice
                helper.standardError = FileHandle.nullDevice

                do {
                    try helper.run()
                } catch {
                    keepStagingForInstaller = false
                    throw UpdateInstallError.relaunchFailed(error.localizedDescription)
                }

                onWillTerminate()
                NSApp.terminate(nil)
            } catch is CancellationError {
                self.state = .idle
            } catch let installError as UpdateInstallError {
                self.state = .failed(installError.message(language: language))
            } catch {
                self.state = .failed(UpdateInstallError.downloadFailed(error.localizedDescription).message(language: language))
            }
        }
    }

    private func downloadFile(from url: URL, to destination: URL, expectedTotal: Int64) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegate(
                destinationURL: destination,
                fallbackTotalBytes: expectedTotal,
                onProgress: { [weak self] progress, received, total in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .downloading = self.state {
                            self.state = .downloading(progress: progress, receivedBytes: received, totalBytes: total)
                        }
                    }
                },
                onComplete: { result in
                    continuation.resume(with: result)
                }
            )
            self.activeDelegate = delegate
            delegate.start(url: url)
        }
    }

    // MARK: - Pure Verification & Replacement Helpers

    public nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public nonisolated static func canReplaceInPlace(
        bundleURL: URL,
        isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }
    ) -> Result<Void, UpdateInstallError> {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return .failure(.notRunningFromAppBundle)
        }
        let path = bundleURL.path
        if path.contains("/AppTranslocation/") {
            return .failure(.appTranslocated)
        }
        let parentDir = bundleURL.deletingLastPathComponent().path
        guard isWritable(parentDir) else {
            return .failure(.targetDirectoryNotWritable(parentDir))
        }
        return .success(())
    }

    public nonisolated static func validateExtractedApp(
        at appURL: URL,
        expectedBundleID: String = expectedBundleIdentifier,
        currentVersion: String
    ) -> Result<String, UpdateInstallError> {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return .failure(.invalidAppBundle("Missing Info.plist"))
        }

        guard let bundleID = plist["CFBundleIdentifier"] as? String, bundleID == expectedBundleID else {
            return .failure(.invalidAppBundle("Unexpected bundle identifier"))
        }
        guard let rawVersion = plist["CFBundleShortVersionString"] as? String,
              let newVer = SemanticVersion(rawVersion),
              let curVer = SemanticVersion(currentVersion),
              newVer > curVer
        else {
            return .failure(.invalidAppBundle("Version is not newer than v\(currentVersion)"))
        }

        let execURL = appURL.appendingPathComponent("Contents/MacOS/Tokenisle")
        guard FileManager.default.isExecutableFile(atPath: execURL.path) else {
            return .failure(.invalidAppBundle("Missing executable"))
        }
        return .success(newVer.description)
    }

    private nonisolated static func findAppBundle(in directory: URL) -> URL? {
        let direct = directory.appendingPathComponent("Tokenisle.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return items.first { $0.pathExtension.lowercased() == "app" }
    }

    private nonisolated static func runProcess(_ executable: String, arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { proc in
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Positional args: `$1=OLD_PID`, `$2=TARGET_APP`, `$3=STAGED_APP`, `$4=STAGING_DIR`.
    public nonisolated static let atomicReplaceAndRelaunchScript = #"""
OLD_PID="$1"
TARGET_APP="$2"
STAGED_APP="$3"
STAGING_DIR="$4"
BACKUP_APP="${TARGET_APP}.updating-backup"

# Wait up to 10s for the old process to exit cleanly.
i=0
while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
    sleep 0.1
    i=$((i + 1))
done

rm -rf "$BACKUP_APP"
if [ -e "$TARGET_APP" ]; then
    mv "$TARGET_APP" "$BACKUP_APP" || { rm -rf "$STAGING_DIR"; exit 1; }
fi

if mv "$STAGED_APP" "$TARGET_APP" 2>/dev/null || cp -R "$STAGED_APP" "$TARGET_APP"; then
    rm -rf "$BACKUP_APP"
    rm -rf "$STAGING_DIR"
    /usr/bin/open -n "$TARGET_APP"
    exit 0
else
    rm -rf "$TARGET_APP"
    if [ -e "$BACKUP_APP" ]; then
        mv "$BACKUP_APP" "$TARGET_APP"
    fi
    rm -rf "$STAGING_DIR"
    exit 1
fi
"""#
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let fallbackTotalBytes: Int64
    private let onProgress: @Sendable (Double, Int64, Int64) -> Void
    private let onComplete: @Sendable (Result<Void, Error>) -> Void

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var finished = false
    private let lock = NSLock()

    init(
        destinationURL: URL,
        fallbackTotalBytes: Int64,
        onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void,
        onComplete: @escaping @Sendable (Result<Void, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.fallbackTotalBytes = fallbackTotalBytes
        self.onProgress = onProgress
        self.onComplete = onComplete
    }

    func start(url: URL) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Tokenisle/\(AppVersion.current)", forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        let task = session.downloadTask(with: request)
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let currentSession = session
        session = nil
        task = nil
        lock.unlock()

        currentSession?.invalidateAndCancel()
        onComplete(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > AppUpdater.maxDownloadBytes {
            downloadTask.cancel()
            finish(.failure(UpdateInstallError.downloadFailed("File too large")))
            return
        }
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : fallbackTotalBytes
        let progress = expected > 0 ? min(max(Double(totalBytesWritten) / Double(expected), 0), 1) : 0
        onProgress(progress, totalBytesWritten, expected)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            finish(.failure(UpdateInstallError.downloadFailed("HTTP \(code)")))
            return
        }
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: location.path)
            if let size = (attrs[.size] as? NSNumber)?.int64Value, size > AppUpdater.maxDownloadBytes {
                finish(.failure(UpdateInstallError.downloadFailed("File too large")))
                return
            }
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(UpdateInstallError.downloadFailed(error.localizedDescription)))
            }
        }
    }
}
