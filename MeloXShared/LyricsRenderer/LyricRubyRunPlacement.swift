import SwiftUI

nonisolated struct LyricRubyPlacementTextAttribute:
    TextAttribute,
    Hashable,
    Sendable
{
    let horizontalOffset: CGFloat
    /// When set, the run's unit is centered on this x position, measured
    /// against where the unit's glyphs actually land in the rendered layout.
    /// Pre-measured widths drift from real glyph advances, so a fixed offset
    /// alone leaves short pronunciations visibly off-center.
    var unitIndex: Int? = nil
    var targetMidX: CGFloat? = nil
}

/// Resolves ruby placement for runs of an already laid-out line.
enum LyricRubyRunPlacement {
    typealias Centers = [Int: CGFloat]

    static func centers<Runs: Sequence>(
        of runs: Runs
    ) -> Centers where Runs.Element == Text.Layout.Run {
        #if os(macOS)
        var visible: [Int: (CGFloat, CGFloat)] = [:]
        var all: [Int: (CGFloat, CGFloat)] = [:]
        for run in runs {
            guard let placement = run[LyricRubyPlacementTextAttribute.self],
                  placement.targetMidX != nil,
                  let index = placement.unitIndex else {
                continue
            }
            let rect = run.typographicBounds.rect
            guard rect.width.isFinite else { continue }
            func extend(_ store: inout [Int: (CGFloat, CGFloat)]) {
                let current = store[index]
                store[index] = (
                    min(current?.0 ?? rect.minX, rect.minX),
                    max(current?.1 ?? rect.maxX, rect.maxX)
                )
            }
            extend(&all)
            if run[LyricTimingTextAttribute.self]?.isWhitespace != true {
                extend(&visible)
            }
        }
        var result: Centers = [:]
        for index in all.keys {
            let bounds = visible[index] ?? all[index]!
            result[index] = (bounds.0 + bounds.1) / 2
        }
        return result
        #else
        return [:]
        #endif
    }

    static func horizontalOffset(
        for run: Text.Layout.Run,
        centers: Centers
    ) -> CGFloat {
        guard let placement = run[LyricRubyPlacementTextAttribute.self] else {
            return 0
        }
        if let target = placement.targetMidX,
           let index = placement.unitIndex,
           let actual = centers[index] {
            return target - actual
        }
        return placement.horizontalOffset
    }
}
