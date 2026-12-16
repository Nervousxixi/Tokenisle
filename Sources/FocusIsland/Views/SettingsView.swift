import SwiftUI
import ServiceManagement
import TokenisleCore

/// The pages of the settings window, listed in the left sidebar. Token Ledger shows only while
/// the AI usage module is on (see `SettingsCategory.visible(usageModule:)`).
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case island
    case timer
    case studyHistory
    case tokenLedger
    case usage
    case appearance

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .island: return "capsule.inset.filled"
        case .timer: return "timer"
        case .studyHistory: return "chart.bar.xaxis"
        case .tokenLedger: return "banknote"
        case .usage: return "cpu"
        case .appearance: return "paintpalette"
        }
    }

    var tileColor: Color {
        switch self {
        case .general: return Color(red: 0.56, green: 0.56, blue: 0.58)
        case .island: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .timer: return Color(red: 0.94, green: 0.33, blue: 0.31)
        case .studyHistory: return Color(red: 0.16, green: 0.66, blue: 0.56)
        case .tokenLedger: return Color(red: 0.93, green: 0.62, blue: 0.12)
        case .usage: return Color(red: 0.35, green: 0.34, blue: 0.84)
        case .appearance: return Color(red: 0.11, green: 0.42, blue: 1.00)
        }
    }

    func title(language: ResolvedLanguage) -> String {
        switch self {
        case .general: return L10n.t("通用与语言", "General", language: language)
        case .island: return L10n.t("专注岛", "Tokenisle", language: language)
        case .timer: return L10n.t("计时器", "Timer", language: language)
        case .studyHistory: return L10n.t("学习历史", "Study History", language: language)
        case .tokenLedger: return L10n.t("Token 账本", "Token Ledger", language: language)
        case .usage: return L10n.t("AI 用量", "AI Usage", language: language)
        case .appearance: return L10n.t("外观与配色", "Appearance", language: language)
        }
    }

    /// The sidebar pages: Token Ledger only while the AI usage module is on.
    static func visible(usageModule: Bool) -> [SettingsCategory] {
        allCases.filter { $0 != .tokenLedger || usageModule }
    }

    func title(english: Bool) -> String {
        title(language: english ? .english : .zhHans)
    }
}

/// Browser-style back / forward history over the settings pages.
@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published private(set) var stack: [SettingsCategory] = [.general]
    @Published private(set) var index: Int = 0

    var current: SettingsCategory {
        stack.indices.contains(index) ? stack[index] : .general
    }

    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < stack.count }

    func navigate(to category: SettingsCategory) {
        guard current != category else { return }
        if index + 1 < stack.count {
            stack.removeSubrange((index + 1)..<stack.count)
        }
        stack.append(category)
        index = stack.count - 1
    }

    func goBack() {
        guard canGoBack else { return }
        index -= 1
    }

    func goForward() {
        guard canGoForward else { return }
        index += 1
    }

    /// Island / menu bar "Study History": switches straight to that page and keeps `<` history.
    func openStudyHistoryFromOutside() {
        navigate(to: .studyHistory)
    }
}

/// What every settings page shares: localized text and the small row helpers. Each page is its own
/// `View` struct observing only the stores it shows, so a publish from one store (power source,
/// hotkey status, a background usage refresh) re-renders that page alone.
@MainActor
protocol SettingsPageSupport {
    var themeManager: ThemeManager { get }
}

extension SettingsPageSupport {
    var en: Bool { themeManager.isEnglish }

    func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: themeManager.resolvedLanguage)
    }

    var palette: PaletteConfig { themeManager.activePalette }

    func info(_ feature: SettingsFeaturePreview, onLivePreview: (() -> Void)? = nil) -> FeatureDetailButton {
        FeatureDetailButton(feature: feature, isEnglish: en, palette: palette, onLivePreview: onLivePreview)
    }

    /// A row title with its demo button right after it.
    func titled(_ title: String, _ feature: SettingsFeaturePreview, onLivePreview: (() -> Void)? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title)
            info(feature, onLivePreview: onLivePreview)
        }
    }

    func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Settings window: native sidebar + unified title bar with `< | >` history buttons + detail router.
///
/// The root observes only the theme (language, color scheme) and the navigation history. The
/// timer, usage, power and hotkey stores are passed through unobserved: `TimerStore` publishes
/// `elapsedSeconds` four times a second while a timer runs, and observing it here rebuilt the
/// sidebar, the toolbar and the visible grouped `Form` on every tick.
struct SettingsView: View, SettingsPageSupport {
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    let usageCoordinator: UsageCoordinator
    let tokenLedgerStore: TokenLedgerStore
    let powerMonitor: PowerMonitor
    let hotkeyStatus: HotkeyRegistrationStatus
    let updateChecker: UpdateChecker
    @ObservedObject var nav: SettingsNavigationModel
    var onConnectPlatform: (AIPlatform) -> Void
    var onShowGuide: () -> Void = {}
    var onOpenUpdate: (UpdateInfo) -> Void = { _ in }

    /// Real state rather than `.constant(.all)`, which handed SwiftUI a new binding on every redraw.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    enum PlatformActionHint { case claudeNotSignedIn, agyNotInstalled, chatgptNotSignedIn }
    enum LaunchAtLoginIssue { case needsApproval, failed }

    /// Read from the bundle's Info.plist, which `build_app.sh` fills from the `VERSION` file.
    static var appVersion: String { AppVersion.current }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(nav.current.title(language: themeManager.resolvedLanguage))
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        // No `withAnimation`: cross-fading two AppKit-backed grouped Forms stacks
                        // their teardown and insertion when pages are switched quickly.
                        Button {
                            nav.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!nav.canGoBack)
                        .keyboardShortcut("[", modifiers: .command)
                        .help(t("后退", "Back"))

                        Button {
                            nav.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!nav.canGoForward)
                        .keyboardShortcut("]", modifiers: .command)
                        .help(t("前进", "Forward"))
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 640, idealWidth: 680, maxWidth: .infinity, minHeight: 480, idealHeight: 540, maxHeight: .infinity)
        .preferredColorScheme(themeManager.preferredColorScheme)
        // Keeps the island page's cached display style current while another page is showing.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            IslandSettingsPage.refreshDetectedStyle()
        }
    }

    // MARK: - Sidebar

    /// The sidebar highlight follows the history model, and a click is a normal navigation.
    /// Instant, like System Settings (see the toolbar note about animation).
    private var sidebarSelection: Binding<SettingsCategory?> {
        Binding(
            get: { nav.current },
            set: { newValue in
                if let cat = newValue {
                    nav.navigate(to: cat)
                }
            }
        )
    }

    private var sidebar: some View {
        // `id: \.self` so the row identity is the same type as the selection value.
        List(SettingsCategory.visible(usageModule: themeManager.surfaces.showUsageModule), id: \.self, selection: sidebarSelection) { category in
            HStack(spacing: 8) {
                Image(systemName: category.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(category.tileColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                    )
                Text(category.title(language: themeManager.resolvedLanguage))
                    .lineLimit(1)
            }
            .tag(category)
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 184, ideal: 196, max: 220)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Tokenisle v\(Self.appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    NSApp.terminate(nil)
                } label: {
                    Text(t("退出 Tokenisle", "Quit Tokenisle"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 12)
        }
        .toolbar(removing: .sidebarToggle)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch nav.current {
        case .general:
            GeneralSettingsPage(
                themeManager: themeManager,
                powerMonitor: powerMonitor,
                hotkeyStatus: hotkeyStatus,
                updateChecker: updateChecker,
                onShowGuide: onShowGuide,
                onOpenUpdate: onOpenUpdate
            )
        case .island:
            IslandSettingsPage(timerStore: timerStore, themeManager: themeManager)
        case .timer:
            TimerSettingsPage(timerStore: timerStore, themeManager: themeManager)
        case .studyHistory:
            StudyHistoryView(timerStore: timerStore, themeManager: themeManager, embedded: true)
        case .tokenLedger:
            TokenLedgerPage(themeManager: themeManager, store: tokenLedgerStore)
        case .usage:
            UsageSettingsPage(
                themeManager: themeManager,
                usageCoordinator: usageCoordinator,
                onConnectPlatform: onConnectPlatform
            )
        case .appearance:
            AppearanceSettingsPage(themeManager: themeManager)
        }
    }
}
