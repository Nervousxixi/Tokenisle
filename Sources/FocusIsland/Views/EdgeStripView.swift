import SwiftUI
import TokenisleCore

struct EdgeStripView: View {
    @ObservedObject var timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    let edge: DockEdge
    let invisibleWhenIdle: Bool
    /// Strip width in points (`2...10`). Nil follows `surfaces.floatingHUDStripWidth` live.
    var stripWidth: CGFloat? = nil

    var body: some View {
        let hidden = invisibleWhenIdle && !timerStore.isRunning
        let fraction = timerStore.completedFraction
        // The strip is a timer progress indicator: it follows the selected study tag's color.
        let tagColor = Color(hex: timerStore.currentTag?.colorHex ?? StudyTag.defaultColorHex)
        let width = EdgeSnapGeometry.clampedStripWidth(
            stripWidth ?? CGFloat(themeManager.surfaces.floatingHUDStripWidth)
        )
        let length = EdgeSnapGeometry.stripLength
        // The glow grows with the strip so a 10pt strip does not look flat next to a 3pt one.
        let glowScale = max(1, width / EdgeSnapGeometry.stripThickness)

        ZStack {
            if !hidden {
                ZStack(alignment: .bottom) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(width >= 4 ? 0.22 : 0), lineWidth: 0.5)
                        )
                        .frame(width: width, height: length)

                    if timerStore.hasActiveSession {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tagColor, tagColor.opacity(0.75), tagColor],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(
                                width: width,
                                // Never shorter than the strip is wide, so the cap stays a capsule.
                                height: max(CGFloat(8), width, length * CGFloat(max(fraction, 0.15)))
                            )
                            .shadow(
                                color: tagColor.opacity(timerStore.isRunning ? 0.85 : 0.45),
                                radius: (timerStore.isRunning ? 5 : 3) * min(glowScale, 2)
                            )
                            .animation(timerStore.isRunning ? nil : .easeOut(duration: 0.25), value: fraction)
                    } else {
                        Capsule(style: .continuous)
                            .fill(tagColor.opacity(0.65))
                            .frame(width: width, height: length * 0.5)
                            .shadow(color: tagColor.opacity(0.4), radius: 3 * min(glowScale, 2))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.isLeftSide ? .leading : .trailing)
                .padding(.horizontal, 2)
                .animation(.easeOut(duration: 0.15), value: width)
            }
        }
        .frame(width: EdgeSnapGeometry.stripHitZoneThickness(forStripWidth: width), height: EdgeSnapGeometry.hitZoneLength)
        .contentShape(Rectangle())
    }
}
