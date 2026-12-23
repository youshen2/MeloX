import SwiftUI

enum LyricMovementSpringModel: Equatable, Sendable {
    case durationBounce(usesBounce: Bool, bounce: Double)
    case physical(LyricPhysicalSpringParameters)
}

struct LyricMovementAnimationConfiguration: Equatable {
    let delay: TimeInterval
    let duration: TimeInterval
    let springModel: LyricMovementSpringModel
    let initialVelocity: Double
    let presentationDuration: TimeInterval
    let timeScale: Double
    private(set) var continuation: LyricMovementPresentation?
    private(set) var handoffDisplacement: CGFloat = 0

    /// The scroll view has already moved to its new layout. Continue the old
    /// spring in relative coordinates until this row's own stagger expires.
    init(
        retargeting previous: LyricMovementPresentation?,
        distance: CGFloat,
        delay: TimeInterval,
        spring: LyricPhysicalSpringParameters
    ) {
        let handoff = previous?.advanced(by: delay)
        let displacement = (handoff?.offset ?? 0) - (previous?.offset ?? 0)
        let remaining = distance - displacement
        let velocity = handoff?.velocity ?? 0
        self.init(
            delay: delay,
            duration: 0,
            physicalSpring: spring,
            initialVelocity: abs(remaining) > 0.5 ? Double(velocity / remaining) : 0
        )
        if delay > 0 {
            continuation = previous
            handoffDisplacement = displacement
        }
    }

    init(
        delay: TimeInterval,
        duration: TimeInterval,
        usesBounce: Bool,
        bounce: Double,
        initialVelocity: Double = 0
    ) {
        self.init(
            delay: delay,
            duration: duration,
            springModel: .durationBounce(
                usesBounce: usesBounce,
                bounce: bounce.isFinite ? bounce : 0
            ),
            initialVelocity: initialVelocity
        )
    }

    init(
        delay: TimeInterval,
        duration: TimeInterval,
        physicalSpring: LyricPhysicalSpringParameters,
        initialVelocity: Double = 0
    ) {
        self.init(
            delay: delay,
            duration: duration,
            springModel: .physical(physicalSpring),
            initialVelocity: initialVelocity
        )
    }

    init(
        delay: TimeInterval,
        duration: TimeInterval,
        springModel: LyricMovementSpringModel,
        initialVelocity: Double = 0,
        timeScale: Double = 1
    ) {
        let resolvedDuration = duration.isFinite ? max(duration, 0) : 0
        self.delay = delay.isFinite ? max(delay, 0) : 0
        self.duration = resolvedDuration
        self.springModel = springModel
        self.timeScale = timeScale
        let resolvedInitialVelocity = initialVelocity.isFinite
            ? initialVelocity
            : 0
        self.initialVelocity = resolvedInitialVelocity
        switch springModel {
        case .durationBounce:
            presentationDuration = resolvedDuration / timeScale
        case let .physical(parameters):
            let spring = Spring(
                mass: parameters.mass,
                stiffness: parameters.stiffness,
                damping: parameters.damping,
                allowOverDamping: true
            )
            let settlingDuration = spring.settlingDuration(
                target: 1.0,
                initialVelocity: resolvedInitialVelocity,
                epsilon: 0.001
            )
            presentationDuration = settlingDuration.isFinite
                ? max(settlingDuration, 0) / timeScale
                : resolvedDuration / timeScale
        }
    }

    var usesBounce: Bool {
        guard case let .durationBounce(usesBounce, _) = springModel else {
            return false
        }
        return usesBounce
    }

    var bounce: Double {
        guard case let .durationBounce(_, bounce) = springModel else {
            return 0
        }
        return bounce
    }

    fileprivate func scaledTiming(by scale: Double) -> Self {
        // Keep the solver curve intact. Scaling its display clock also keeps
        // rendering, interruption sampling and completion on one deadline.
        Self(
            delay: delay * scale,
            duration: duration,
            springModel: springModel,
            initialVelocity: initialVelocity,
            timeScale: timeScale / scale
        )
    }

    var resolvedSpring: Spring {
        switch springModel {
        case let .durationBounce(usesBounce, bounce):
            return usesBounce
                ? Spring(duration: duration, bounce: bounce)
                : .snappy(duration: duration)
        case let .physical(parameters):
            return Spring(
                mass: parameters.mass,
                stiffness: parameters.stiffness,
                damping: parameters.damping,
                allowOverDamping: true
            )
        }
    }

}

struct LyricMovementPresentation: Equatable {
    var offset: CGFloat
    let velocity: CGFloat
    var spring: Spring?
    var remaining: CGFloat = 0

    /// One sampled spring is sufficient even after repeated interruptions.
    func advanced(by seconds: TimeInterval) -> Self {
        guard let spring, seconds > 0 else { return self }
        let displacement = spring.value(target: remaining, initialVelocity: velocity, time: seconds)
        return Self(
            offset: offset + displacement,
            velocity: spring.velocity(target: remaining, initialVelocity: velocity, time: seconds),
            spring: spring,
            remaining: remaining - displacement
        )
    }
}

enum LyricMovementPhase: Equatable {
    case stationary(offset: CGFloat)
    case animated(
        transitionID: UUID,
        initialOffset: CGFloat,
        destinationOffset: CGFloat,
        configuration: LyricMovementAnimationConfiguration,
        startedAt: Date
    )

    var targetOffset: CGFloat {
        switch self {
        case let .stationary(offset):
            offset
        case let .animated(_, _, destinationOffset, _, _):
            destinationOffset
        }
    }

    var isAnimated: Bool {
        if case .animated = self {
            true
        } else {
            false
        }
    }

    func presentation(
        at date: Date
    ) -> LyricMovementPresentation {
        switch self {
        case let .stationary(offset):
            return LyricMovementPresentation(
                offset: offset,
                velocity: 0
            )
        case let .animated(
            _,
            initialOffset,
            destinationOffset,
            configuration,
            startedAt
        ):
            return Self.presentation(
                initialOffset: initialOffset,
                destinationOffset: destinationOffset,
                configuration: configuration,
                elapsed: max(date.timeIntervalSince(startedAt), 0)
            )
        }
    }

    fileprivate static func presentation(
        initialOffset: CGFloat,
        destinationOffset: CGFloat,
        configuration: LyricMovementAnimationConfiguration,
        elapsed: TimeInterval
    ) -> LyricMovementPresentation {
        if elapsed < configuration.delay {
            guard let previous = configuration.continuation else {
                return LyricMovementPresentation(offset: initialOffset, velocity: 0)
            }
            var sample = previous.advanced(by: elapsed)
            sample.offset += initialOffset - previous.offset
            return sample
        }
        guard elapsed
                < configuration.delay
                    + configuration.presentationDuration else {
            return LyricMovementPresentation(
                offset: destinationOffset,
                velocity: 0
            )
        }

        let animationElapsed = max(elapsed - configuration.delay, 0)
            * configuration.timeScale
        let spring = configuration.resolvedSpring
        let progress = spring.value(
            target: 1,
            initialVelocity: configuration.initialVelocity,
            time: animationElapsed
        )
        let progressVelocity = spring.velocity(
            target: 1,
            initialVelocity: configuration.initialVelocity,
            time: animationElapsed
        )
        let origin = initialOffset + configuration.handoffDisplacement
        let distance = destinationOffset - origin
        let offset = origin + distance * CGFloat(progress)
        let velocity = distance * CGFloat(progressVelocity * configuration.timeScale)
        return LyricMovementPresentation(
            offset: offset.isFinite ? offset : destinationOffset,
            velocity: velocity.isFinite ? velocity : 0,
            spring: configuration.timeScale == 1 ? spring : nil,
            remaining: offset.isFinite ? destinationOffset - offset : 0
        )
    }
}

struct LyricMovementTransition: Equatable {
    let id: UUID
    let focusID: LyricLine.ID
    private let initialOffsetsByID: [LyricLine.ID: CGFloat]
    private let unmeasuredOffset: CGFloat?
    let destinationOffsetsByID: [LyricLine.ID: CGFloat]
    let animationByID: [
        LyricLine.ID: LyricMovementAnimationConfiguration
    ]
    let startedAt: Date?

    init(
        id: UUID = UUID(),
        focusID: LyricLine.ID,
        initialOffsetsByID: [LyricLine.ID: CGFloat],
        unmeasuredOffset: CGFloat? = nil,
        destinationOffsetsByID: [LyricLine.ID: CGFloat] = [:],
        animationByID: [
            LyricLine.ID: LyricMovementAnimationConfiguration
        ] = [:],
        startedAt: Date? = nil
    ) {
        self.id = id
        self.focusID = focusID
        self.initialOffsetsByID = initialOffsetsByID
        self.unmeasuredOffset = unmeasuredOffset
        self.destinationOffsetsByID = destinationOffsetsByID
        self.animationByID = animationByID
        self.startedAt = startedAt
    }

    /// Only rows touching the old or new viewport need a compensating
    /// offset. Leave the rest of the preloaded stack at rest during layout.
    static func preparedOffsets(
        frames: [LyricLine.ID: CGRect],
        carried: [LyricLine.ID: CGFloat],
        destination: [LyricLine.ID: CGFloat],
        distance: CGFloat,
        height: CGFloat
    ) -> [LyricLine.ID: CGFloat] {
        var result: [LyricLine.ID: CGFloat] = [:]
        for (id, frame) in frames {
            let from = carried[id, default: 0]
            let to = destination[id, default: 0] - distance
            if frame.maxY + max(from, to) > -frame.height,
               frame.minY + min(from, to) < height + frame.height {
                result[id] = distance + from
            } else {
                result[id] = destination[id, default: 0]
            }
        }
        return result
    }

    /// A row first mounted by scrollTo has no source frame. It must enter
    /// with the scroll displacement, just like its already measured neighbors.
    func initialOffset(for id: LyricLine.ID) -> CGFloat {
        initialOffsetsByID[id] ?? unmeasuredOffset ?? destinationOffsetsByID[id, default: 0]
    }

    func starting(
        with animationByID: [
            LyricLine.ID: LyricMovementAnimationConfiguration
        ],
        at date: Date,
        maximumDuration: TimeInterval? = nil
    ) -> Self {
        var animationByID = animationByID
        if let maximumDuration, maximumDuration.isFinite {
            if maximumDuration <= 0 {
                animationByID.removeAll()
            } else if let longestDuration = animationByID.values.map({
                $0.delay + $0.presentationDuration
            }).max(), longestDuration > maximumDuration {
                let scale = maximumDuration / longestDuration
                animationByID = animationByID.mapValues { $0.scaledTiming(by: scale) }
            }
        }
        let animatedInitialOffsets = animationByID.keys.reduce(into: [LyricLine.ID: CGFloat]()) { offsets, id in
            offsets[id] = initialOffset(for: id)
        }
        let animatedDestinationOffsets = destinationOffsetsByID.filter {
            animationByID[$0.key] != nil
        }
        return Self(
            id: id,
            focusID: focusID,
            initialOffsetsByID: animatedInitialOffsets,
            destinationOffsetsByID: animatedDestinationOffsets,
            animationByID: animationByID,
            startedAt: date
        )
    }

    var completionDuration: TimeInterval {
        animationByID.values.reduce(0) { duration, configuration in
            max(
                duration,
                max(configuration.delay, 0)
                    + max(configuration.presentationDuration, 0)
            )
        }
    }

    func presentationStates(
        at date: Date
    ) -> [LyricLine.ID: LyricMovementPresentation] {
        guard let startedAt else {
            return initialOffsetsByID.mapValues {
                LyricMovementPresentation(offset: $0, velocity: 0)
            }
        }
        let elapsed = max(date.timeIntervalSince(startedAt), 0)
        var animatedIDs = Set(initialOffsetsByID.keys)
        animatedIDs.formUnion(destinationOffsetsByID.keys)
        return animatedIDs.reduce(into: [:]) { states, id in
            let destinationOffset = destinationOffsetsByID[id, default: 0]
            let initialOffset = initialOffsetsByID[
                id,
                default: destinationOffset
            ]
            guard let configuration = animationByID[id] else {
                states[id] = LyricMovementPresentation(
                    offset: initialOffset,
                    velocity: 0
                )
                return
            }
            states[id] = LyricMovementPhase.presentation(
                initialOffset: initialOffset,
                destinationOffset: destinationOffset,
                configuration: configuration,
                elapsed: elapsed
            )
        }
    }

    func phase(
        for id: LyricLine.ID,
        fallbackOffset: CGFloat
    ) -> LyricMovementPhase {
        guard let startedAt else {
            return .stationary(offset: initialOffsetsByID[id] ?? unmeasuredOffset ?? fallbackOffset)
        }
        guard let configuration = animationByID[id] else {
            return .stationary(offset: fallbackOffset)
        }
        let destinationOffset = destinationOffsetsByID[id, default: 0]
        let initialOffset = initialOffsetsByID[
            id,
            default: destinationOffset
        ]
        return .animated(
            transitionID: self.id,
            initialOffset: initialOffset,
            destinationOffset: destinationOffset,
            configuration: configuration,
            startedAt: startedAt
        )
    }
}
