import SwiftUI

/// Mirrors MeiloX's two springs. A reversal samples both live positions and
/// velocities, independently of the enclosing row's scroll transition.
struct AccompanimentMotion {
    struct Sample {
        let position: Double
        let velocity: Double
    }

    private static let slotSpring = Spring(mass: 1, stiffness: 100, damping: 18)
    private static let enterSpring = Spring(mass: 1, stiffness: 30, damping: 9)
    private static let exitSpring = Spring(mass: 1, stiffness: 100 * .pi * .pi, damping: 20 * .pi)

    private let slot: Sample
    private let ink: Sample
    let expanded: Bool
    let start: Date?
    let duration: TimeInterval

    init(expanded: Bool) {
        self.expanded = expanded
        slot = Sample(position: expanded ? 1 : 0, velocity: 0)
        ink = slot
        start = nil
        duration = 0
    }

    init(from previous: Self, expanded: Bool, at date: Date) {
        self.expanded = expanded
        start = date
        (slot, ink) = previous.sample(at: date)
        let target = expanded ? 1.0 : 0.0
        let appearance = expanded ? Self.enterSpring : Self.exitSpring
        duration = max(
            Self.slotSpring.settlingDuration(
                target: target - slot.position, initialVelocity: slot.velocity, epsilon: 0.001
            ),
            appearance.settlingDuration(
                target: target - ink.position, initialVelocity: ink.velocity, epsilon: 0.001
            )
        )
    }

    func sample(at date: Date) -> (slot: Sample, ink: Sample) {
        guard let start else { return (slot, ink) }
        let elapsed = max(0, date.timeIntervalSince(start))
        let target = expanded ? 1.0 : 0.0
        func advance(_ initial: Sample, spring: Spring) -> Sample {
            guard elapsed < duration else { return Sample(position: target, velocity: 0) }
            let distance = target - initial.position
            return Sample(
                position: initial.position + spring.value(target: distance, initialVelocity: initial.velocity, time: elapsed),
                velocity: spring.velocity(target: distance, initialVelocity: initial.velocity, time: elapsed)
            )
        }
        return (advance(slot, spring: Self.slotSpring), advance(ink, spring: expanded ? Self.enterSpring : Self.exitSpring))
    }
}

/// Measure the complete caption at the final width. Only its reserved height
/// changes, so expanding the row never rewraps or vertically squashes text.
private struct AccompanimentLayout: Layout {
    let progress: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let size = text.sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: (size.height + spacing) * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
    }
}

struct AccompanimentSlot<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectiveLyricsRefreshRate) private var refreshRate
    @State private var motion: AccompanimentMotion
    let expanded: Bool
    let before: Bool
    let anchor: UnitPoint
    let spacing: CGFloat
    let restScale: CGFloat
    private let content: () -> Content

    init(
        expanded: Bool,
        before: Bool,
        alignment: SynchronizedLyricTextAlignment,
        spacing: CGFloat,
        restScale: CGFloat,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.expanded = expanded
        self.before = before
        self.anchor = UnitPoint(x: alignment.scaleAnchor.x, y: before ? 1 : 0)
        self.spacing = max(0, spacing)
        self.restScale = restScale
        self.content = content
        _motion = State(initialValue: AccompanimentMotion(expanded: expanded))
    }

    var body: some View {
        Group {
            if motion.expanded || motion.start != nil {
                let caption = content()
                TimelineView(.animation(minimumInterval: refreshRate.timelineMinimumInterval,
                                        paused: motion.start == nil)) { clock in
                    let sample = motion.sample(at: clock.date)
                    let slot = min(1, max(0, sample.slot.position))
                    let ink = min(1, max(0, sample.ink.position))
                    let scale = restScale + (1 - restScale) * ink
                    AccompanimentLayout(progress: slot, spacing: spacing) {
                        caption.visualEffect { effect, geometry in
                            let height = geometry.size.height
                            let reserved = (height + spacing) * slot
                            let room = reserved - height * scale
                            let gap = min(spacing, max(0, room))
                            let alpha = room < 0 ? 0 : min(ink, spacing > 0 ? 2 * room / spacing : 1)
                            return effect
                                .scaleEffect(scale, anchor: anchor)
                                .opacity(alpha)
                                .offset(y: before ? reserved - gap - height : gap)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { motion = AccompanimentMotion(expanded: expanded) }
        }
        .onChange(of: expanded) { _, visible in
            motion = reduceMotion
                ? AccompanimentMotion(expanded: visible)
                : AccompanimentMotion(from: motion, expanded: visible, at: .now)
        }
        .task(id: motion.start) {
            guard let start = motion.start else { return }
            do {
                try await Task.sleep(for: .seconds(motion.duration))
                guard motion.start == start else { return }
                motion = AccompanimentMotion(expanded: motion.expanded)
            } catch { return }
        }
    }
}
