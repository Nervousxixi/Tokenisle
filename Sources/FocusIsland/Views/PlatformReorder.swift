import AppKit
import SwiftUI
import TokenisleCore

/// Shared state for dragging platform cards / rows into a new order.
@MainActor
final class PlatformReorderState: ObservableObject {
    @Published var dragging: AIPlatform?
    @Published var frames: [AIPlatform: CGRect] = [:]
    var lastMoveAt: Date = .distantPast
}

struct PlatformFramesKey: PreferenceKey {
    static let defaultValue: [AIPlatform: CGRect] = [:]
    static func reduce(value: inout [AIPlatform: CGRect], nextValue: () -> [AIPlatform: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Press and drag a card onto another one to move it there; the others slide out of the way.
struct PlatformReorderModifier: ViewModifier {
    let platform: AIPlatform
    @ObservedObject var state: PlatformReorderState
    @ObservedObject var themeManager: ThemeManager
    let space: String

    @State private var dragLocation: CGPoint = .zero
    @State private var grabFraction: CGPoint = CGPoint(x: 0.5, y: 0.5)

    func body(content: Content) -> some View {
        let isDragging = (state.dragging == platform)
        let frame = state.frames[platform] ?? .zero
        let offset = isDragging
            ? UsageGridGeometry.dragOffset(location: dragLocation, grabFraction: grabFraction, frame: frame)
            : .zero

        content
            .scaleEffect(isDragging ? 1.04 : 1.0)
            .shadow(color: .black.opacity(isDragging ? (themeManager.effectiveIsDark ? 0.5 : 0.22) : 0), radius: 10, y: 4)
            .offset(offset)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: PlatformFramesKey.self, value: [platform: proxy.frame(in: .named(space))])
                }
            )
            .zIndex(isDragging ? 10 : 0)
            // The held card follows the pointer exactly; only the others animate into their new slots.
            .transaction { if isDragging { $0.animation = nil } }
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .named(space))
                    .onChanged { value in
                        if state.dragging == nil {
                            grabFraction = UsageGridGeometry.grabFraction(startLocation: value.startLocation, in: frame)
                            withAnimation(.spring(duration: 0.22, bounce: 0.14)) { state.dragging = platform }
                        }
                        dragLocation = value.location
                        guard Date().timeIntervalSince(state.lastMoveAt) > 0.20 else { return }
                        // Only the visible (enabled) platforms take part in the drag.
                        var order = themeManager.surfaces.enabledOrderedPlatforms
                        guard let to = UsageGridGeometry.targetIndex(
                            for: value.location,
                            dragging: platform,
                            orderedPlatforms: order,
                            frames: state.frames
                        ),
                        let from = order.firstIndex(of: platform) else {
                            return
                        }
                        order.remove(at: from)
                        order.insert(platform, at: to)
                        state.lastMoveAt = Date()
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        // Switched-off platforms keep their relative order after the visible ones.
                        let hidden = themeManager.surfaces.orderedPlatforms.filter {
                            !themeManager.surfaces.isPlatformEnabled($0)
                        }
                        withAnimation(.spring(duration: 0.34, bounce: 0.16)) {
                            themeManager.surfaces.platformOrder = order + hidden
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.spring(duration: 0.30, bounce: 0.18)) { state.dragging = nil }
                    }
            )
            .help(L10n.t("按住拖动可调整顺序", "Drag to reorder", language: themeManager.resolvedLanguage))
    }
}
