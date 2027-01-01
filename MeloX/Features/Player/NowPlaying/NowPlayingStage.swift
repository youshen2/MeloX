import MelismaKit
import MelismaStage
import SwiftUI
import UIKit

/// Shares one MelismaKit canvas between the player backdrop and the lyrics page.
///
/// The backdrop fills the screen behind every page and the lyrics cover only a
/// part of one page. Drawing both into one canvas lets MelismaKit blend the
/// lyrics with the backdrop pixels itself, instead of relying on Core Animation
/// to composite one Metal layer additively over another.
@MainActor
final class NowPlayingStage {
    private(set) var view: MelismaStageView?
    /// The lyrics page that currently drives `lyricsView`.
    private(set) weak var lyricsOwner: AnyObject?
    private var placement: StageLyricsPlacement?
    private var reveal: Reveal?
    private var revealLink: CADisplayLink?

    /// Pages can update before the backdrop is mounted, so either may create it.
    func mountedView() -> MelismaStageView {
        if let view { return view }
        let created = MelismaStageView(frame: .zero)
        view = created
        return created
    }

    func release() {
        stopReveal()
        placement = nil
        lyricsOwner = nil
        view?.releaseRenderingResources()
        view = nil
    }

    /// Returns `true` when `owner` takes over a view another page configured.
    func claimLyrics(for owner: AnyObject) -> Bool {
        guard lyricsOwner !== owner else { return false }
        lyricsOwner = owner
        return true
    }

    /// Pages are replaced on a song change, and the new one can appear first.
    func releaseLyrics(from owner: AnyObject) {
        guard lyricsOwner === owner else { return }
        lyricsOwner = nil
        stopReveal()
        placement = nil
        guard let lyrics = view?.lyricsView else { return }
        lyrics.onLineTap = nil
        lyrics.onLongPress = nil
        lyrics.onUserScroll = nil
        lyrics.clear()
    }

    /// Moves apply at once. When only the bottom edge changes, because the
    /// controls appear or hide, it glides there, also in the middle of a scroll.
    func placeLyrics(_ target: StageLyricsPlacement, animated: Bool) {
        let current = placement
        let currentBottom = current.map(shownBottom) ?? target.bottom
        placement = target
        if let reveal, reveal.to == target.bottom {
            // Already on the way there.
        } else if animated, let current,
                  current.pageSize == target.pageSize, currentBottom != target.bottom {
            reveal = Reveal(from: currentBottom, to: target.bottom, start: CACurrentMediaTime())
            startRevealLink()
        } else {
            stopReveal()
        }
        applyPlacement()
    }

    /// Focus and edge fades are fractions of the height, which can be mid-glide.
    func applyGeometry(to configuration: inout LyricsConfiguration) {
        guard let placement else { return }
        let bottom = shownBottom(of: placement)
        guard bottom.clear > 0 else { return }
        let height = Double(bottom.clear)
        configuration.layout.focusPosition = Double(placement.focusY) / height
        configuration.effects.topEdgeFadeFraction = Double(placement.topFade) / height
        configuration.effects.bottomEdgeFadeFraction = Double(bottom.clear - bottom.opaque) / height
    }

    private func shownBottom(of placement: StageLyricsPlacement) -> StageLyricsPlacement.Bottom {
        reveal?.value(at: CACurrentMediaTime()) ?? placement.bottom
    }

    private func applyPlacement() {
        guard let view, let placement else { return }
        let bottom = shownBottom(of: placement)
        let frame = CGRect(
            origin: placement.origin,
            size: CGSize(width: placement.pageSize.width, height: bottom.clear)
        )
        if view.stageConfiguration.lyricsFrame != frame {
            keepScrolling(in: view.lyricsView, resizedTo: frame.size)
            view.stageConfiguration.lyricsFrame = frame
            // The size and the fractions below must reach the same frame.
            view.layoutIfNeeded()
        }
        var configuration = view.lyricsView.configuration
        applyGeometry(to: &configuration)
        if view.lyricsView.configuration != configuration {
            view.lyricsView.configuration = configuration
        }
    }

    /// MelismaKit 1.2 stops a scroll when it has to resize its scroll view to
    /// match the lyrics. Giving that view its new size first avoids the stop.
    private func keepScrolling(in lyrics: LyricsView, resizedTo size: CGSize) {
        guard let scroll = lyrics.subviews.lazy.compactMap({ $0 as? UIScrollView }).first,
              scroll.isTracking || scroll.isDragging || scroll.isDecelerating,
              scroll.frame.width == size.width, scroll.frame.height != size.height
        else { return }
        let growth = size.height - scroll.frame.height
        // Keep the scrollable range, and never let it shrink in between.
        if growth > 0 { scroll.contentSize.height += growth }
        scroll.frame.size = size
        if growth < 0 { scroll.contentSize.height += growth }
    }

    private func startRevealLink() {
        guard revealLink == nil else { return }
        let target = RevealTarget { [weak self] in self?.revealTick() }
        let link = CADisplayLink(target: target, selector: #selector(RevealTarget.tick))
        link.add(to: .main, forMode: .common)
        revealLink = link
    }

    private func revealTick() {
        if let reveal, reveal.isFinished(at: CACurrentMediaTime()) { stopReveal() }
        applyPlacement()
    }

    private func stopReveal() {
        reveal = nil
        revealLink?.invalidate()
        revealLink = nil
    }

    private struct Reveal {
        static let duration: CFTimeInterval = 0.28
        let from: StageLyricsPlacement.Bottom
        let to: StageLyricsPlacement.Bottom
        let start: CFTimeInterval

        func isFinished(at now: CFTimeInterval) -> Bool { now - start >= Self.duration }

        func value(at now: CFTimeInterval) -> StageLyricsPlacement.Bottom {
            let t = CGFloat(min(1, max(0, (now - start) / Self.duration)))
            let eased = t * t * (3 - 2 * t)
            return .init(
                opaque: from.opaque + (to.opaque - from.opaque) * eased,
                clear: from.clear + (to.clear - from.clear) * eased
            )
        }
    }

    private final class RevealTarget: NSObject {
        private let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        @objc @MainActor func tick() { action() }
    }
}

/// Where the lyrics sit on the shared canvas, in canvas points.
struct StageLyricsPlacement: Equatable {
    /// Distances from the top of the page. The lyrics fade out in between.
    struct Bottom: Equatable {
        var opaque: CGFloat
        var clear: CGFloat
    }

    let origin: CGPoint
    let pageSize: CGSize
    let focusY: CGFloat
    let topFade: CGFloat
    let bottom: Bottom
    let opacity: Double
}

extension EnvironmentValues {
    @Entry var nowPlayingStage: NowPlayingStage? = nil
    /// The stage draws outside the lyrics page, so the page's fade is passed on.
    @Entry var lyricsPresentationOpacity: Double = 1
}

/// Marks where the lyrics go and hands touches to the shared canvas below.
final class StageLyricsPlaceholderView: UIView {
    weak var lyricsView: LyricsView? {
        didSet {
            guard oldValue !== lyricsView else { return }
            accessibilityElements = lyricsView.map { [$0] }
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, bounds.contains(point), let lyricsView else { return nil }
        return lyricsView.hitTest(convert(point, to: lyricsView), with: event)
    }
}
