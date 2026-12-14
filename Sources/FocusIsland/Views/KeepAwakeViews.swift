import SwiftUI
import TokenisleCore

/// The coffee cup: turns "keep the display awake" on and off by hand. It observes the controller
/// itself, so hosts that only re-render on their own inputs (the `.equatable()` dashboard) still
/// show the current state.
struct KeepAwakeCupButton: View {
    enum Look {
        /// The dashboard header's 28pt circle (`headerActionPill`).
        case headerPill(isDark: Bool, secondary: Color)
        /// The small island card's 32pt round buttons.
        case cardRound
        /// The usage-only island header's bare icons.
        case plainIcon(secondary: Color)
    }

    @ObservedObject var controller: KeepAwakeController
    let look: Look
    let accent: Color
    let language: ResolvedLanguage

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    private var symbol: String {
        controller.isHolding ? "cup.and.saucer.fill" : "cup.and.saucer"
    }

    private var helpText: String {
        if controller.isManuallyOn {
            return t("屏幕常亮：已开启（点按关闭）", "Keep display awake: on (click to turn off)")
        }
        if controller.isHoldingAutomaticallyOnly {
            return t("专注期间自动常亮中（点按改为一直常亮）", "Kept awake during focus (click to keep it on)")
        }
        return t("保持屏幕常亮", "Keep display awake")
    }

    /// The cup is the accent color when turned on by hand, softly lit while only the focus
    /// setting holds the display awake, and plain otherwise.
    private func iconColor(plain: Color) -> Color {
        if controller.isManuallyOn { return accent }
        if controller.isHoldingAutomaticallyOnly { return accent.opacity(0.6) }
        return plain
    }

    var body: some View {
        Button {
            controller.toggleManual()
        } label: {
            switch look {
            case let .headerPill(isDark, secondary):
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(iconColor(plain: secondary))
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(
                            (isDark ? Color.white : Color.black)
                                .opacity(controller.isManuallyOn ? (isDark ? 0.18 : 0.13) : 0.10)
                        )
                    )
                    .contentShape(Circle())
            case .cardRound:
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(iconColor(plain: .white.opacity(0.9)))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(controller.isManuallyOn ? 0.22 : 0.14)))
                    .contentShape(Circle())
            case let .plainIcon(secondary):
                Image(systemName: symbol)
                    .font(.system(size: 12.5))
                    .foregroundStyle(iconColor(plain: secondary))
            }
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(t("保持屏幕常亮", "Keep display awake"))
        .accessibilityValue(controller.isHolding ? t("已开启", "On") : t("已关闭", "Off"))
    }
}

/// The small cup beside the collapsed island while the display is kept awake. Black like the
/// island itself, so it reads the same over a light or dark menu bar, and never takes a click.
struct KeepAwakeIndicator: View {
    static let diameter: CGFloat = 18
    /// Clear of the music-style pill's outer progress ring (2pt gap + 1.5pt line).
    static let gap: CGFloat = 6

    let language: ResolvedLanguage

    var body: some View {
        Image(systemName: "cup.and.saucer.fill")
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: Self.diameter, height: Self.diameter)
            .background(Circle().fill(Color.black))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            .allowsHitTesting(false)
            .accessibilityLabel(L10n.t("屏幕常亮中", "Display kept awake", language: language))
    }
}
