import AppKit
import SwiftUI
import TokenisleCore

/// Native in-app one-click update sheet/window: displays release notes, download size,
/// live download progress, SHA-256 + codesign verification status, and atomic relaunch.
struct AppUpdateSheetView: View {
    let info: UpdateInfo
    let currentVersion: String
    @ObservedObject var updater: AppUpdater
    @ObservedObject var themeManager: ThemeManager
    let onClose: () -> Void
    let onWillTerminate: () -> Void

    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    private var formattedSize: String? {
        guard let bytes = info.assetSize, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(spacing: 14) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(t("发现新版本 Tokenisle v\(info.version)", "Tokenisle v\(info.version) Available"))
                        .font(.system(size: 16, weight: .bold))
                    HStack(spacing: 6) {
                        Text(t("当前版本 v\(currentVersion) → v\(info.version)", "v\(currentVersion) → v\(info.version)"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        if let sizeText = formattedSize {
                            Text("· \(sizeText)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }

            // Release notes
            ScrollView {
                Text(
                    info.releaseNotes
                        ?? t(
                            "包含最新功能优化与稳定性改进。点击下方「立即更新并重启」即可自动下载、校验并覆盖安装。",
                            "Includes the latest improvements and fixes. Click “Update & Relaunch” to download, verify, and install automatically."
                        )
                )
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.88))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
            )

            // Progress / Status Area
            statusArea

            // Footer Actions
            HStack(spacing: 10) {
                if case .downloading = updater.state {
                    Spacer()
                    Button(t("取消", "Cancel")) {
                        updater.cancel()
                    }
                } else {
                    Button(t("GitHub 发布页", "Release Page")) {
                        NSWorkspace.shared.open(info.url)
                    }
                    Spacer()
                    Button(t("稍后", "Later")) {
                        onClose()
                    }
                    .disabled(updater.state.isBusy)

                    Button(t("立即更新并重启", "Update & Relaunch")) {
                        updater.downloadAndInstall(
                            info,
                            currentVersion: currentVersion,
                            language: lang,
                            onWillTerminate: onWillTerminate
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(info.downloadURL == nil || updater.state.isBusy)
                }
            }
        }
        .padding(20)
        .frame(width: 460, height: 380)
    }

    @ViewBuilder
    private var statusArea: some View {
        switch updater.state {
        case .idle:
            if info.downloadURL == nil {
                Text(t("此版本未检测到内置安装包，请点击「GitHub 发布页」手动下载。", "No direct zip asset found; open the GitHub Release Page to download."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case .downloading(let progress, let received, let total):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: total > 0 ? progress : 0, total: 1.0)
                    .progressViewStyle(.linear)
                HStack {
                    let receivedStr = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
                    if total > 0 {
                        let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                        Text(t("正在下载更新… \(receivedStr) / \(totalStr)", "Downloading update… \(receivedStr) / \(totalStr)"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text(t("正在下载更新… \(receivedStr)", "Downloading update… \(receivedStr)"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        case .verifying:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(t("正在校验 SHA-256 摘要与应用签名…", "Verifying SHA-256 digest & app signature…"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(t("正在覆盖安装并重启 Tokenisle…", "Installing update and relaunching Tokenisle…"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.red.opacity(0.08))
            )
        }
    }
}
