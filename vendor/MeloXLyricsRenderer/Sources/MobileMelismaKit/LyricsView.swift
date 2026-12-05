// Portions of this file are derived from AMLL (https://github.com/steve-xmh/applemusic-like-lyrics),
// licensed AGPL-3.0-only, and modified for native AppKit and UIKit. See Documentation/PROVENANCE.md.

import UIKit
import QuartzCore

public struct LyricsGroupFrame: Codable, Sendable {
    public var index: Int
    public var y: Double
    public var height: Double
    public var scale: Double
    public var backgroundScale: Double
    public var backgroundSlide: Double
    public var opacity: Double
    public var blur: Double
    public var active: Bool
    public var maskPosition: Double
}

/// Deterministic presentation state for the three-dot interlude marker.
/// Keeping the geometry in the frame lets the native surface be verified
/// without reaching into its private CALayer tree.
public struct LyricsInterludeFrame: Codable, Sendable, Equatable {
    public var anchor: Int
    public var range: LyricRange
    /// Unscaled layer leading edge. The renderer compensates for the centered
    /// transform so this edge meets the lyric leading edge at peak breathing.
    public var x: Double
    /// Unscaled layer center y, halfway between adjacent lyric rows.
    public var y: Double
    public var width: Double
    public var height: Double
    public var scale: Double
    public var opacity: Double
    public var walk: [Double]
}

public struct LyricsFrame: Codable, Sendable {
    public var timeline: LyricsTimelineSnapshot
    public var groups: [LyricsGroupFrame]
    public var interlude: LyricsInterludeFrame?
    public var following: Bool
    public var glyphCacheBytes: Int
    public var glyphCacheMisses: Int
    public var layoutCount: Int
    public var renderMilliseconds: Double
}

@MainActor private final class DisplayTarget: NSObject {
    weak var view: LyricsView?
    @objc func tick(_ link: CADisplayLink) { view?.displayTick() }
}

/// Long-press menu for a lyric row. A separate object keeps the UIKit delegate
/// conformance out of `LyricsView`'s public interface.
@MainActor private final class LyricsContextMenuDelegate: NSObject, UIContextMenuInteractionDelegate {
    weak var view: LyricsView?
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let text = view?.copyableText(at: location) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: "Copy lyrics", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = text }
            ])
        }
    }
}

private enum LyricsEntryAnimation: Equatable {
    case load
    case wake
}

/// Some Apple/AMLL exports declare word timing but wrap an entire lyric line
/// in one timed span. There is no authored word boundary to render, but
/// keeping the line in the line-timed layout makes its vertical float move as
/// one block. In that narrow case the layout engine may distribute the single
/// span across its visible tokens for presentation only. The document's source
/// ranges and seek semantics remain untouched.
func usesVisualWordTiming(_ line: LyricLine, document: LyricsDocument) -> Bool {
    if line.hasEffectiveWordTiming { return true }
    guard document.timingMode == .word,
          line.isWordTimed,
          line.words.count == 1,
          let text = line.words.first?.text else { return false }
    return text.lazy.filter { !$0.isWhitespace }.count > 1
}

/// A reusable TTML-only, layer-backed native surface. The host owns playback and seek.
@MainActor public final class LyricsView: MelismaPlatformView {
    public var configuration = LyricsConfiguration() {
        didSet {
            guard configuration != oldValue else { return }
            cache.budget = configuration.cacheBudgetBytes
            groups.forEach { $0.disableRasterization() }
            if configuration.timing != oldValue.timing || configuration.profile != oldValue.profile || configuration.preserveCompletedHighlight != oldValue.preserveCompletedHighlight { rebuildTimeline() }
            let c = configuration, o = oldValue
            if c.fontName != o.fontName || c.fontNameCJK != o.fontNameCJK || c.fontSize != o.fontSize || c.fontWeight != o.fontWeight
                || c.translationFontName != o.translationFontName || c.translationFontSize != o.translationFontSize
                || c.translationFontWeight != o.translationFontWeight || c.showTranslation != o.showTranslation
                || c.showRuby != o.showRuby || c.showRomanization != o.showRomanization
                || c.translationLanguage != o.translationLanguage || c.romanizationLanguage != o.romanizationLanguage
                || c.surface != o.surface || c.emphasis != o.emphasis || c.obscenity != o.obscenity
                || c.maskCharacter != o.maskCharacter || c.wordFadeWidth != o.wordFadeWidth { layoutDirty = true }
            wake()
        }
    }
    public var onSeek: ((Double)->Void)?
    public var onFrame: ((LyricsFrame)->Void)?
    public private(set) var document: LyricsDocument?
    public private(set) var lastFrame: LyricsFrame?
    public var automaticDisplayUpdates = true { didSet { wake() } }
    /// True while an overlay (for example the fullscreen mini-player) owns
    /// the pointer. The gate is persistent; clearing hover once is not enough
    /// because the next mouse-moved event can otherwise re-enable it.
    public private(set) var isPointerInteractionSuppressed = false
    /// Whether a window-backed display loop is currently installed.
    /// Hosts can use this to verify that a visible surface actually advances
    /// between sparse playback snapshots without exposing the display link.
    public var isDisplayUpdateRunning: Bool { displayLink != nil }
    public var isFollowing: Bool { !interaction.suspended }
    public var diagnosticTimings: [LyricGroup] { prepared.map { LyricGroup(main:$0.main,background:$0.background) } }
    /// Internal rendering probe used by regression tests. The public frame
    /// intentionally exposes only timing/geometry, while this verifies that
    /// a cleared interlude marker is actually made visible after a reload.
    var areInterludeDotLayersVisible: Bool {
        !dots.isHidden && dotLayers.count == 3 && dotLayers.allSatisfy { !$0.isHidden }
    }
    var glyphContentGroupIndices: [Int] {
        groups.filter { !$0.main.words.isEmpty }.map(\.index)
    }
    /// Rendering probes for the iOS bake and shadow-glow paths.
    var blurBakedGroupIndices: [Int] {
        groups.filter(\.isBlurBaked).map(\.index)
    }
    var hasPendingBlurBake: Bool {
        groups.contains(where: \.isBlurBakePending)
    }
    var shadowGlowGlyphCount: Int {
        groups.reduce(0) { count, group in
            count + group.main.words.reduce(0) { $0 + $1.glyphs.filter { $0.glow.shadowPath != nil && $0.glow.opacity > 0 }.count }
        }
    }

    private var prepared: [PreparedGroup] = []
    private var timeline = LyricsTimeline(bounds:[],profile:.currentPlayer)
    private var clock = LyricsClock()
    private var interaction = LyricsInteraction()
    private let layoutEngine = TextLayoutEngine(), cache = GlyphCache()
    private var groups: [GroupLayers] = []
    private let content = CALayer(), dots = CALayer(), bottom = CATextLayer()
    private var dotLayers: [CALayer] = []
    private var displayLink: CADisplayLink?
    private let displayTarget = DisplayTarget()
    private var observations: [NSObjectProtocol] = []
    private var layoutDirty = true
    private var lastSize = CGSize.zero
    private var lastScale = 0.0
    /// Drain expensive text shaping in small display-frame batches during a
    /// live resize. Existing group layouts remain valid until their queued
    /// replacement is ready, so the main actor never stalls on a whole song.
    private var pendingReflowIndices: [Int] = []
    private var pendingReflowCursor = 0
    private var reflowInProgress = false
    private let reflowBatchLimit = 4
    private let reflowFrameBudget: Double = 0.004
    private var previousHost: Double?
    private var seekPending = true
    private var pendingSeekMotion: LyricsSeekMotion = .immediate
    private var cascadeUntil = 0.0
    private var followPending = false
    private var hoverInside = false
    private var panTranslation = 0.0
    private var flingVelocity = 0.0
    private var flingLastHost: Double?
    private let contextMenuDelegate = LyricsContextMenuDelegate()
    private var clearUntil = -Double.infinity
    private var hoveredIndex: Int?
    private var gapIdentity: LyricInterlude?
    private var gapEntrance = 0.0
    /// Highest media position rendered for the current interlude.  Playback
    /// snapshots can arrive out of order (especially while switching tracks
    /// or completing a seek); keeping the marker's own clock monotonic mirrors
    /// AMLL's delta-driven InterludeDots and prevents a second scale-in.
    private var gapLastMedia = -Double.infinity
    private var lastFocus = -1
    private var lastFocusTime: Double?
    /// A document load starts rows below the viewport. A surface that was
    /// hidden and becomes visible again uses the separate gather animation so
    /// the current row stays anchored while its neighbours close in around it.
    private var pendingEntryAnimation: LyricsEntryAnimation?
    private var runningEntryAnimation: LyricsEntryAnimation?
    /// Keep the entry solver as the owner for a short handoff after it
    /// settles. Replacing it immediately with the normal focus solver can
    /// expose a one-frame jump when the entry spring returns from overshoot.
    private var entryAnimationHandoffUntil = 0.0
    private var rendering = false
    private var scrollBoundary = (min: 0.0, max: 0.0)
    // Debug-only: halt the display link on the exact frame a row flips between
    // the baked and the live blur path, so the switch-instant state can be
    // screenshotted. `KMGCCC_LYRICS_HALT=unbake` halts when a row stops being
    // baked (live path takes over); `KMGCCC_LYRICS_HALT=bake` halts when a row
    // becomes baked. Remove together with this comment once the parity work is
    // done.
    private static let parityDebugEnabled = ProcessInfo.processInfo.environment["KMGCCC_PARITY_DEBUG"] == "1"
    private static let haltSwitch = ProcessInfo.processInfo.environment["KMGCCC_LYRICS_HALT"] ?? ""
    private static let haltAfterSec = Double(ProcessInfo.processInfo.environment["KMGCCC_LYRICS_HALT_AFTER"] ?? "") ?? 0
    private var haltBakedState: [Int: Bool] = [:]
    private var haltPlayStart: Double = .infinity
    // These layers are touched from the display link, but most of their
    // presentation values are static between a resize/configuration change.
    // Avoid re-submitting identical values to Core Animation: the lyric tree
    // shares the window's transaction and redundant setters can invalidate
    // unrelated surfaces while the window is being dragged or scrolled.
    private var lastContentFrame: CGRect?
    private var lastBackdropColor: LyricsColor?
    private var hasAppliedBackdropColor = false
    private var lastContentOpacity: Double?
    private var lastBottomText: String?
    private var lastBottomFontSize: CGFloat?
    private var lastBottomContentsScale: CGFloat?
    private var lastBottomFrame: CGRect?
    private var dotsHidden: Bool?

    private var entryPositionSpring: SpringParameters {
        // Entry motion must retain a real under-damped position solver. A
        // critically damped fallback makes the load animation look like a
        // linear translation and removes the requested settle-back motion.
        configuration.effectivePositionSpring
    }

    /// The interlude marker occupies a real layout slot, rather than being
    /// placed at the midpoint between two already-laid-out rows. Keeping the
    /// marker's box and its edge margin in one place prevents the dot layer
    /// from overlapping the first lyric when font metrics or alignment change.
    private var interludeMarkerHeight: Double {
        let size = configuration.fontSize.isFinite ? configuration.fontSize : 38
        return max(10, size)
    }

    private var interludeMarkerMargin: Double {
        interludeMarkerHeight * 0.4
    }

    private var interludeSlotHeight: Double {
        interludeMarkerHeight + interludeMarkerMargin * 2
    }

    private var entryScaleSpring: SpringParameters {
        SpringParameters(mass: 1, damping: 24, stiffness: 150, soft: true)
    }

    public override init(frame frameRect: CGRect) { super.init(frame:frameRect); setUp() }
    public required init?(coder: NSCoder) { super.init(coder:coder); setUp() }
    private func setUp() {
        cache.budget = configuration.cacheBudgetBytes
        hostLayer.masksToBounds = true; hostLayer.addSublayer(content)
        content.anchorPoint = .zero; content.addSublayer(dots); content.addSublayer(bottom)
        // Keep the interlude indicator's transform centered so its entrance,
        // breathing and exit scaling never pull it toward the leading edge.
        dots.anchorPoint = CGPoint(x:0.5,y:0.5)
        for _ in 0..<3 { let dot = CALayer(); dot.backgroundColor = PlatformColor.white(); dots.addSublayer(dot); dotLayers.append(dot) }
        setDotsHidden(true)
        bottom.alignmentMode = .center; bottom.foregroundColor = PlatformColor.white(alpha:0.3)
        displayTarget.view = self
        isAccessibilityElement = true; accessibilityLabel = "Lyrics"
        isOpaque = false; backgroundColor = .clear
        installTouchInteraction()
    }
    /// The view's backing layer, which always exists once `setUp` has run.
    private var hostLayer: CALayer {
        return layer
    }
    deinit {
        displayLink?.invalidate()
        observations.forEach(NotificationCenter.default.removeObserver)
        groups.forEach { $0.teardown() }
        groups.removeAll()
        cache.removeAll()
        layoutEngine.clear()
    }

    /// Parsing succeeds before the previous document/surface is changed.
    public func load(ttml data: Data, time: Double = 0, playing: Bool = false, hostTime: Double = CACurrentMediaTime()) throws {
        let decoded = try TTMLDecoder().decode(data)
        install(document: decoded, time: time, playing: playing, hostTime: hostTime)
    }

    /// Install a document that was decoded separately, usually with
    /// `TTMLDecoder.decodeAsync(_:)`. The install remains main-actor isolated
    /// with the view, so parsing and renderer mutation cannot race each other.
    /// The state transition is intentionally identical to `load(ttml:)` after
    /// parsing succeeds.
    public func install(document: LyricsDocument, time: Double = 0, playing: Bool = false, hostTime: Double = CACurrentMediaTime()) {
        cache.budget = configuration.cacheBudgetBytes
        cache.removeAll()
        // 新文档装载前清空文本级布局缓存（key 随歌词内容变化）；
        // 字体级缓存跨歌保留复用。
        layoutEngine.beginInstall()
        self.document = document
        groups.forEach { $0.teardown() }; groups.removeAll()
        rebuildTimeline(); interaction.resume(); gapIdentity = nil; gapLastMedia = -Double.infinity; lastFocus = -1
        // A paused document must have a readable first frame, even when its
        // host is still laying out or fading in the lyric surface.
        pendingEntryAnimation = playing ? .load : nil
        pendingSeekMotion = .immediate
        runningEntryAnimation = nil
        entryAnimationHandoffUntil = 0
        clock.synchronize(time:time,playing:playing,host:hostTime,force:true)
        previousHost = nil; layoutDirty = true; seekPending = true
        // A view can be loaded before Auto Layout has assigned its final
        // bounds. Do not commit a zero-sized presentation; the first valid
        // window layout below will perform the initial render.
        if bounds.width > 0 && bounds.height > 0 { render(at:hostTime) }
        wake()
    }
    /// Clear the current document without treating the absence of lyrics as a
    /// parser failure. Playback state is retained so a later valid document can
    /// be installed atomically at the current media position.
    public func clear(time: Double = 0, playing: Bool = false, hostTime: Double = CACurrentMediaTime()) {
        document = nil
        prepared.removeAll()
        timeline = LyricsTimeline(bounds:[],profile:configuration.profile,preserveParallelHighlight:configuration.preserveCompletedHighlight)
        groups.forEach { $0.teardown() }; groups.removeAll()
        cache.removeAll()
        layoutEngine.clear()
        setDotsHidden(true)
        bottom.string = nil
        clock.synchronize(time:time,playing:playing,host:hostTime,force:true)
        interaction.resume(); gapIdentity = nil; gapLastMedia = -Double.infinity; lastFocus = -1
        pendingEntryAnimation = nil
        runningEntryAnimation = nil
        entryAnimationHandoffUntil = 0
        previousHost = nil; layoutDirty = true; seekPending = true; lastFrame = nil
        pendingReflowIndices.removeAll(); pendingReflowCursor = 0; reflowInProgress = false
        stopDisplayLink()
    }
    @discardableResult
    public func synchronize(time: Double, playing: Bool, seek: Bool = false, motion: LyricsSeekMotion = .immediate, hostTime: Double = CACurrentMediaTime()) -> Double {
        guard time.isFinite else { return clock.time(at: hostTime) }
        let predicted = clock.time(at: hostTime)
        let playbackTransition = clock.isPlaying != playing
        let discontinuity = !playbackTransition && (
            abs(time-predicted)>0.5
                || (clock.isPlaying && playing && time < predicted - LyricsClock.backwardsJitterTolerance)
        )
        clock.synchronize(
            time: time,
            playing: playing,
            host: hostTime,
            force: seek || discontinuity
        )
        // Preserve an in-flight tap-seek cascade when the audio engine finishes
        // seeking asynchronously and publishes a small playback discontinuity.
        let activeSeekCascade = !seek && discontinuity && hostTime < cascadeUntil
        if seek || (discontinuity && !activeSeekCascade) {
            seekPending = true; pendingSeekMotion = motion; interaction.resume()
            // A real seek supersedes a wake animation. A loaded document owns
            // its entrance until the position spring settles: transport
            // reconciliation can arrive out of order during a track handoff,
            // and cancelling the load spring here turns the whole entrance
            // into the hard jump seen after a reload. An explicit seek still
            // retargets the active entry spring through the normal render
            // path; it does not need to replace it with a snap.
            let isLoadEntryActive = pendingEntryAnimation == .load
                || runningEntryAnimation == .load
            if !isLoadEntryActive {
                if pendingEntryAnimation == .wake { pendingEntryAnimation = nil }
                runningEntryAnimation = nil
                entryAnimationHandoffUntil = 0
            }
        }
        wake()
        return clock.time(at: hostTime)
    }
    public func followCurrentLyrics() { followPending = interaction.suspended; interaction.resume(); wake() }

    /// Request the reappearance animation used when a lyric surface is shown
    /// again after being hidden or moved between the window and fullscreen
    /// hosts. The request is ignored while a newly loaded document is still
    /// performing its one-time entrance, so that lifecycle transitions cannot
    /// restart that animation halfway through.
    public func prepareWakeEntryAnimation() {
        guard clock.isPlaying, document != nil, !groups.isEmpty, lastFrame != nil,
              pendingEntryAnimation == nil, runningEntryAnimation == nil,
              CACurrentMediaTime() >= entryAnimationHandoffUntil
        else { return }
        interaction.resume()
        pendingEntryAnimation = .wake
        wake()
    }
    public func releaseRenderingResources() {
        displayLink?.invalidate(); displayLink = nil
        groups.forEach { $0.teardown() }; groups.removeAll(); cache.removeAll(); layoutDirty = true
        pendingEntryAnimation = nil
        runningEntryAnimation = nil
        entryAnimationHandoffUntil = 0
        pendingReflowIndices.removeAll(); pendingReflowCursor = 0; reflowInProgress = false
        layoutEngine.clear()
    }
    /// Prune transient text metrics and reduce glyph cache to half budget during background/routine maintenance.
    public func pruneTransientCaches() {
        cache.prune(targetBytes: configuration.cacheBudgetBytes / 2)
        layoutEngine.clear()
        for group in groups where !group.isVisible {
            group.unbakeBlur()
            group.main.discardContent()
            group.background?.discardContent()
        }
    }
    private func rebuildTimeline() {
        guard let document else { return }
        prepared = TimingPolicy.prepare(document,configuration)
        timeline = LyricsTimeline(bounds:prepared.map(\.range),profile:configuration.profile,preserveParallelHighlight:configuration.preserveCompletedHighlight)
        seekPending = true; layoutDirty = true
    }
    public override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        layoutDirty = true
        if document != nil, groups.isEmpty, !bounds.isEmpty {
            render(at: CACurrentMediaTime())
        }
        wake()
    }
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        setPointerInside(false, hostTime: CACurrentMediaTime())
        displayLink?.invalidate(); displayLink = nil
        observations.forEach(NotificationCenter.default.removeObserver); observations.removeAll()
        if let window {
            // Rendering stops in the background and resumes in the foreground;
            // playback state continues independently in the host.
            for name in [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification, UIScene.didActivateNotification] {
                observations.append(NotificationCenter.default.addObserver(forName:name,object:window.windowScene,queue:.main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wake() }
                })
            }
            prepareWakeEntryAnimation()
            layoutIfNeeded()
            if bounds.width > 0 && bounds.height > 0 && document != nil {
                render(at:CACurrentMediaTime())
            }
            wake()
        }
    }
    public override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden {
                setPointerInside(false, hostTime: CACurrentMediaTime())
                stopDisplayLink()
            } else {
                prepareWakeEntryAnimation()
                wake()
            }
        }
    }
    private var isHiddenOrHasHiddenAncestor: Bool {
        var view: UIView? = self
        while let current = view {
            // The host controls page visibility with automaticDisplayUpdates.
            // Its fade-in can start at zero alpha without another clock sample.
            if current.isHidden { return true }
            view = current.superview
        }
        return false
    }
    private func stopDisplayLink() { displayLink?.invalidate(); displayLink = nil }
    private func wake() {
        guard automaticDisplayUpdates, document != nil, !bounds.isEmpty, let window, !isHiddenOrHasHiddenAncestor,
              window.windowScene?.activationState != .background else { stopDisplayLink(); return }
        if let link = displayLink {
            configureDisplayLink(link)
            return
        }
        let link = CADisplayLink(target:displayTarget,selector:#selector(DisplayTarget.tick(_:)))
        configureDisplayLink(link)
        link.add(to:.main,forMode:.common); displayLink = link
    }
    private func configureDisplayLink(_ link: CADisplayLink) {
        let cap = configuration.fpsCap
        if cap > 0 {
            let rate = Float(min(120,max(1,cap)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum:1,maximum:rate,preferred:rate)
        } else {
            // ProMotion iPhones additionally need `CADisableMinimumFrameDurationOnPhone`
            // in the host's Info.plist before the system grants more than 60 Hz.
            let rate = Float(window?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum:min(60,rate),maximum:rate,preferred:rate)
        }
    }
    fileprivate func displayTick() {
        let now = CACurrentMediaTime()
        let wasSeeking = seekPending
        advanceFling(now)
        render(at:now)
        if !clock.isPlaying
            && !interaction.suspended
            && !layoutDirty
            && !reflowInProgress
            && runningEntryAnimation == nil
            && now >= entryAnimationHandoffUntil
            && now >= clearUntil
            // Seeking renders live glyphs for one frame. Keep servicing the
            // one-row bake budget until the other visible rows have caught up.
            && !wasSeeking && !hasPendingBlurBake
            && groups.allSatisfy({ $0.settled(now) })
        {
            stopDisplayLink()
        }
    }

    private var platformBackingScale: Double {
        return Double(window?.screen.scale ?? traitCollection.displayScale)
    }
    private var platformDisplayColorSpace: CGColorSpace {
        let wide = (window?.traitCollection ?? traitCollection).displayGamut == .P3
        return CGColorSpace(name: wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
    private var platformInLiveResize: Bool {
        return false
    }

    /// Deterministic host-time entry point for a replay, trace, or offscreen comparison.
    @discardableResult public func render(at now: Double) -> LyricsFrame {
        let started = CACurrentMediaTime()
        if rendering, let lastFrame { return lastFrame }
        rendering = true; defer { rendering = false }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        previousHost = now
        // Fullscreen/AppKit transitions can swallow a matching mouse-exit
        // event. Reconcile only an already-entered pointer here so a stale
        // hover gate cannot suppress inactive-row blur forever, while a real
        // pointer still receives ownership from tracking-area events.
        reconcilePointerTracking(hostTime: now)
        let seek = seekPending
        let seekMotion = seek ? pendingSeekMotion : .immediate
        seekPending = false
        pendingSeekMotion = .immediate
        let media = clock.time(at:now)
        let seekPreview = seek && seekMotion == .preview
        if interaction.update(now:now,profile:configuration.profile,allowAutoResume:!hoverInside) { followPending = true }
        let snapshot = timeline.update(media,seek:seek,hasBottom:!configuration.bottomText.isEmpty)
        // Manual browsing remains anchored while the pointer is over the lyric
        // surface, even when playback advances into another line.  The
        // interaction timeout is armed on pointer exit and is the only
        // implicit return path; an explicit follow request still returns now.
        let returning = followPending
        followPending = false
        if returning { interaction.resume() }
        let backingScale = platformBackingScale
        let requestedRenderScale = configuration.renderScale.isFinite ? configuration.renderScale : 1
        let renderScale = min(1,max(0.35,requestedRenderScale))
        let scale = backingScale * renderScale
        // The compositor works in the display's color space; rasterizing the
        // snapshot in a different one shifts the row's colour and brightness,
        // which is visible as a small change every time a row switches between
        // the baked bitmap and the live layer.
        let displayColorSpace = platformDisplayColorSpace
        let needsReflow = layoutDirty || lastSize != bounds.size || scale != lastScale
        // AppKit sends a layout pass for every live-resize tick. Keep the
        // existing text shaping while the pointer is still resizing the
        // window; reflow once at the latest size after the resize ends. This
        // avoids repeatedly throwing away an in-progress batch before the
        // text width has even settled, which otherwise makes the windowed
        // lyric surface the dominant main-thread cost during a drag.
        let deferLiveResizeReflow = platformInLiveResize
        // `reflowed` means a new generation started in this frame. A
        // continuation frame keeps the resize spring's current velocity.
        var reflowed = false
        if needsReflow && !deferLiveResizeReflow {
            if groups.count != prepared.count {
                // Keep stable indices and entrance tracks for the whole song,
                // but shape only the focus neighbourhood on this first frame.
                // Empty shells avoid shaping every preceding row when a new
                // surface is installed in the middle of a song.
                prepareGroupShells(now: now, scale: scale)
                beginIncrementalReflow(focus: snapshot.focus)
                _ = processIncrementalReflow(now: now, scale: scale, initial: true)
                lastSize = bounds.size
                lastScale = scale
                layoutDirty = false
                reflowed = true
            } else {
                beginIncrementalReflow(focus: snapshot.focus)
                lastSize = bounds.size
                lastScale = scale
                layoutDirty = false
                reflowed = true
                _ = processIncrementalReflow(now: now, scale: scale)
            }
        } else if reflowInProgress {
            if seek {
                // A seek during installation must prepare the new viewport
                // next, rather than waiting behind the old focus window.
                pendingReflowIndices = pendingReflowIndices.dropFirst(pendingReflowCursor).sorted {
                    let lhs = abs($0 - snapshot.focus), rhs = abs($1 - snapshot.focus)
                    return lhs == rhs ? $0 < $1 : lhs < rhs
                }
                pendingReflowCursor = 0
            }
            _ = processIncrementalReflow(now: now, scale: scale)
        }
        if lastContentFrame != bounds {
            content.frame = bounds
            lastContentFrame = bounds
        }
        let backdropColor = configuration.backdropColor
        if !hasAppliedBackdropColor || lastBackdropColor != backdropColor {
            content.backgroundColor = backdropColor?.cgColor
            lastBackdropColor = backdropColor
            hasAppliedBackdropColor = true
        }
        let blendOpacity = configuration.blendOpacity.isFinite ? Curves.clamp(configuration.blendOpacity) : 1
        if lastContentOpacity.map({ abs($0 - blendOpacity) > 0.0001 }) ?? true {
            content.opacity = Float(blendOpacity)
            lastContentOpacity = blendOpacity
        }
        var focus = snapshot.focus
        if interaction.suspended { focus = interaction.frozenFocus }
        let focusChanged = focus != lastFocus
        if focusChanged || seek || snapshot.interlude != gapIdentity {
            lastFocusTime = now; lastFocus = focus
        }
        let clear = hoverInside || now < clearUntil || seekPreview
        let blurFinishedLines = configuration.blur && !clear && !configuration.preserveCompletedHighlight
        var finishedBlurExits = IndexSet()
        var heights: [Double] = []
        for (i,group) in groups.enumerated() {
            let active = snapshot.playing.contains(i)
            // AMLL's buffered foreground rows are presentation-active even
            // after their own authored range ends.  Treating only `active`
            // as active made a completed duet row shrink/collapse while the
            // long main row and the next duet row were still highlighted.
            let presentationActive = active || snapshot.highlighted.contains(i)
            if seek {
                group.exitTime = nil; group.lastMedia = media; group.exitMedia = media
                group.isReflowing = false; group.reflowTarget = nil
            } else if group.active && !active { group.exitTime = now; group.exitMedia = media }
            else if !group.active && active { group.exitTime = nil }
            group.active = active
            let targetScale = configuration.scale && clock.isPlaying && !presentationActive ? 0.97 : 1.0
            let expanded = presentationActive || !clock.isPlaying
            if blurFinishedLines && !presentationActive && group.exitTime != nil {
                // UIKit displays live glyphs until a blurred bitmap is ready.
                // Waiting for the exit fall here leaves a sung line sharp for 2.4s.
                group.finishExitForBlur(scale: targetScale, expanded: expanded, at: now)
                finishedBlurExits.insert(i)
            } else {
                group.scale.retarget(targetScale,at:now)
                group.reveal.set(expanded ? 1 : 0,at:now,duration:configuration.motion.backgroundTransition)
                if seek { group.reveal.snap(expanded ? 1 : 0) }
            }
            group.scale.resolve(now)
            let reveal = group.reveal.value(now)
            heights.append(group.layout.collapsedHeight+(group.layout.expandedHeight-group.layout.collapsedHeight)*reveal)
        }
        var offsets = [0.0]; for height in heights { offsets.append(offsets.last!+height) }
        let gap = snapshot.interlude
        let introInterlude = gap?.anchor == -1
        let focusIndex = min(max(0,focus),groups.count)
        // An interlude is a real slot in the vertical stack. For a normal
        // gap the marker sits between two real row boundaries. At the start
        // of a song, however, the marker is centred on the virtual active
        // row, so the inserted distance must also include half of that
        // row's measured height. This is the part the old font-size-only
        // offset missed: a tall first row could consume the entire gap.
        let gapHeight: Double = {
            guard gap != nil else { return 0 }
            guard introInterlude, focusIndex < heights.count else {
                return interludeSlotHeight
            }
            return heights[focusIndex] / 2
                + interludeMarkerHeight / 2
                + interludeMarkerMargin
        }()
        if let gap {
            for i in offsets.indices where i>=gap.anchor+1 { offsets[i] += gapHeight }
        }
        let alignOffset = configuration.alignOffset.isFinite ? configuration.alignOffset : 0
        // For an intro gap the marker owns the active height. Keep the stack
        // origin at the normal active anchor instead of subtracting the
        // inserted spacing; the first lyric then lands directly below it.
        let baseOrigin = bounds.height*configuration.alignPosition
            - offsets[focusIndex]
            + (introInterlude ? gapHeight : 0)
        // The interlude is an inserted slot between two rows. Subtracting its
        // height from the entire stack origin moves the completed row upward
        // exactly when the gap starts, which is the visible jump seen after
        // “阖上眼我就是自由灵魂”. When the next row becomes the focus its
        // offset already includes the slot, so no special origin shift is
        // needed here.
        // Keep the same boundary model as AMLL's LayoutCalculator: the
        // minimum reaches the first group before focus, while the maximum
        // places the end of the lyric stack around the viewport midpoint.
        scrollBoundary.min = -offsets[focusIndex]
        scrollBoundary.max = max(scrollBoundary.min,baseOrigin+(offsets.last ?? 0)-bounds.height/2)
        interaction.offset = max(scrollBoundary.min,min(scrollBoundary.max,interaction.offset))
        var origin = baseOrigin
        let anchorHeight = focusIndex<heights.count ? heights[focusIndex] : configuration.fontSize*2
        if configuration.alignAnchor == .center { origin -= anchorHeight/2 }
        if configuration.alignAnchor == .bottom { origin -= anchorHeight }
        origin -= interaction.offset + alignOffset
        let startingEntry = pendingEntryAnimation != nil
        startPendingEntryAnimation(
            focus: focus,
            origin: origin,
            offsets: offsets,
            snapshot: snapshot,
            now: now
        )
        if !startingEntry, runningEntryAnimation != nil, configuration.spring {
            prewarmEntryContent(focus: focus, origin: origin, offsets: offsets, now: now, scale: scale)
        }
        let configuredSpring = configuration.effectivePositionSpring
        let position = seekPreview
            ? .nonBouncyPosition(from: configuredSpring)
            : configuredSpring
        // Clicks cascade in movement direction: top-to-bottom on forward jumps
        // and bottom-to-top on reverse jumps. Scrubbing moves the stack
        // directly, and cannot leave delayed springs from a previous click.
        let seekCascade = ((seek && seekMotion == .cascade) || returning) && !reflowed && configuration.spring
        let immediateSeek = seek && seekMotion == .immediate
        if seekCascade { cascadeUntil = now+0.75 }
        if immediateSeek { cascadeUntil = 0 }
        let firstCurrentVisible = groups.firstIndex { $0.y.value(now)+$0.layout.expandedHeight >= 0 }
        let lastCurrentVisible = groups.lastIndex { $0.y.value(now) <= bounds.height }
        let firstTargetVisible = groups.indices.first { origin+offsets[$0]+heights[$0] >= 0 }
        let lastTargetVisible = groups.indices.last { origin+offsets[$0] <= bounds.height }
        let focusCurrentY = groups.indices.contains(focusIndex) ? groups[focusIndex].y.value(now) : 0
        let focusTargetY = offsets.indices.contains(focusIndex) ? origin+offsets[focusIndex] : focusCurrentY
        let isReverseSeekCascade = focusTargetY > focusCurrentY + 0.5
        let seekViewportsOverlap: Bool = {
            guard let fc = firstCurrentVisible, let lc = lastCurrentVisible,
                  let ft = firstTargetVisible, let lt = lastTargetVisible else {
                return false
            }
            return fc <= lt && ft <= lc
        }()
        let forwardCascadeAnchor = seekViewportsOverlap
            ? (firstCurrentVisible ?? 0)
            : (firstTargetVisible ?? 0)
        let reverseCascadeAnchor = seekViewportsOverlap
            ? (lastCurrentVisible ?? max(groups.count-1, 0))
            : (lastTargetVisible ?? max(groups.count-1, 0))
        let reverseCascadeStep = min(configuration.motion.clickStagger, 0.03)
        var stagger = 0.0, baseDelay = reflowed ? 0 : 0.05
        // Snapshot capture stays on the main thread. Keep only one row per view
        // in flight so repeated display ticks cannot build a blur backlog.
        var bakeBudget = groups.contains(where: \.isBlurBakePending) ? 0 : 1
        // iOS ignores layer filters, so every blurred row is a baked bitmap:
        // rows are re-baked as their radius moves, during playback too, and
        // blurred rows are baked below display scale because a blurred image
        // has no detail to lose. This keeps the GPU free of per-frame blur.
        var frames: [LyricsGroupFrame] = []
        var leadingXs: [Double] = []
        for (i,group) in groups.enumerated() {
            let target = origin+offsets[i]
            let resizeTargetChanged = group.reflowTarget.map { abs($0-target) > 0.5 } ?? false
            let entryMotionActive = runningEntryAnimation != nil || now < entryAnimationHandoffUntil
            if entryMotionActive {
                group.isReflowing = false; group.reflowTarget = nil
                let presentationActive = snapshot.playing.contains(i)
                    || snapshot.highlighted.contains(i)
                // Delay is part of the entry event, not a per-frame layout
                // decision. Re-arming it while the focus/height target moves
                // can strand a row in the pending state and then make it snap
                // to the target after the visible spring has already played.
                let remainingEntryDelay = max(0, group.entryDelayUntil-now)
                let normalScale = configuration.scale && clock.isPlaying
                    && !presentationActive ? 0.97 : 1
                if configuration.spring {
                    group.y.retarget(
                        target,
                        at: now,
                        delay: remainingEntryDelay,
                        parameters: entryPositionSpring,
                        preserveVelocity: true
                    )
                    group.scale.retarget(
                        normalScale,
                        at: now,
                        delay: remainingEntryDelay,
                        parameters: entryScaleSpring,
                        preserveVelocity: true
                    )
                } else {
                    group.y.snap(target,at:now)
                    group.scale.snap(normalScale,at:now)
                }
            } else if group.isReflowing && !seek && !seekCascade && configuration.spring && !focusChanged && !resizeTargetChanged {
                if group.reflowTarget == nil { group.reflowTarget = target }
                group.y.retarget(target,at:now,parameters:configuration.motion.resizeSpring,preserveVelocity:!reflowed)
                if group.y.settled(now) { group.isReflowing = false; group.reflowTarget = nil }
            } else if configuration.spring && !immediateSeek && !interaction.suspended {
                // A playback focus/height transition supersedes a resize
                // reflow. Clearing the marker here prevents the next frame
                // from applying the critically damped resize spring to the
                // authored lyric movement, which otherwise reads as a hitch.
                group.isReflowing = false; group.reflowTarget = nil
                let delay: Double
                if seekCascade {
                    if isReverseSeekCascade {
                        delay = min(0.6, Double(max(0, reverseCascadeAnchor - i)) * reverseCascadeStep)
                    } else {
                        delay = min(0.6, Double(max(0, i - forwardCascadeAnchor)) * configuration.motion.clickStagger)
                    }
                } else {
                    delay = focusChanged && !seekPreview ? stagger : 0
                }
                if seekCascade { group.cascadeStart = now+delay }
                let remainingDelay = now < cascadeUntil ? max(0,group.cascadeStart-now) : delay
                group.y.retarget(target,at:now,delay:remainingDelay,parameters:position)
            } else if interaction.suspended && configuration.spring && !immediateSeek {
                group.isReflowing = false; group.reflowTarget = nil
                group.y.retarget(target,at:now,parameters:position)
            } else {
                group.isReflowing = false; group.reflowTarget = nil
                group.y.snap(target,at:now)
            }
            group.y.resolve(now)
            let y = group.y.value(now)
            let distance = abs(Double(i-focus))
            let parallelHighlight = snapshot.highlighted.contains(i) && !group.active && configuration.preserveCompletedHighlight
            var animationTime = media, floatTime = media, highlightHold = false
            var highlightCatchUpProgress: Double?, highlightFadeDuration: Double?
            if !group.active, let exit = group.exitTime {
                let wordEnd = max(group.main.mask.points.last?.time ?? 0,group.background?.mask.points.last?.time ?? 0)
                let remaining = max(0,wordEnd-group.exitMedia)
                let duration = max(configuration.motion.catchUpMinimum,min(configuration.motion.catchUpMaximum,remaining))
                let catchUpDuration = max(0.001,min(duration,remaining))
                // Discrete words light on their own clock. An early exit fades
                // at the plain exit duration instead of holding the highlight
                // until the mask reaches the line end.
                let discreteHighlight = configuration.usesDiscreteHighlight
                highlightFadeDuration = discreteHighlight ? nil : max(configuration.motion.exitFade,duration*1.5)
                if !discreteHighlight,
                   !parallelHighlight,
                   configuration.profile == .currentPlayer,
                   clock.isPlaying,
                   !seek,
                   remaining > 0.016 {
                    animationTime = exitCatchUpTime(start:group.exitMedia,end:wordEnd,elapsed:now-exit,duration:duration)
                    floatTime = group.exitMedia-(now-exit)
                    // The hold boundary follows the actual warped media time,
                    // not a separate host-time deadline. This keeps blur and
                    // highlight alive until the visible mask reaches the line
                    // end, even when the display link or media clock skips.
                    let catchUpComplete = animationTime >= wordEnd-0.001
                    highlightHold = !catchUpComplete
                    if highlightHold {
                        highlightCatchUpProgress = min(1,max(0,(now-exit)/catchUpDuration))
                    }
                } else {
                    highlightHold = parallelHighlight
                }
            }
            // AMLL keeps every row in the current foreground span crisp.  The
            // highlighted set includes rows retained across a parallel voice,
            // so a completed middle row does not suddenly blur while its
            // neighbouring duet/main rows continue singing.
            let isFocus = snapshot.playing.contains(i) || snapshot.highlighted.contains(i)
            let blurTarget = configuration.blur && !clear && !isFocus && !highlightHold
                ? min(configuration.motion.maximumBlurRadius,configuration.motion.blurRadius+distance*0.45)
                : 0
            if isFocus || seekPreview || highlightHold {
                // A highlighted row must be sharp from its first active frame.
                group.blur.snap(0)
            } else {
                group.blur.set(blurTarget,at:now,duration:configuration.motion.blurTransition)
            }
            let passed = configuration.hidePassedLines && i<(gap.map { $0.anchor+1 } ?? snapshot.focus) && clock.isPlaying
            // The timeline's highlighted set is AMLL's buffered foreground
            // span, not only the currently hot rows. Retained parallel rows
            // therefore keep the same buffered opacity until the next
            // foreground transition rebuilds that span.
            // The upstream fullscreen stylesheet forces the line wrapper to
            // opaque (`lyricLineWrapper { opacity: 1 !important; }`). Keep
            // that same readable baseline on the window surface as well; a
            // blanket .2 wrapper made converted line-timed LRC tracks look
            // washed out and hid their inactive-row contrast.
            let groupAlpha: Double
            if configuration.usesOpaqueCompositing || snapshot.playing.contains(i) {
                groupAlpha = 1
            } else if snapshot.highlighted.contains(i) {
                // Retained parallel rows stay just under the currently hot
                // line, but must not inherit the old blanket 0.2 opacity that
                // made every inactive line-timed LRC row look washed out.
                groupAlpha = 0.85
            } else {
                groupAlpha = 1
            }
            group.opacity.set(passed ? 0 : groupAlpha,at:now)
            let groupOpacity = Float(group.opacity.value(now))
            let groupBounds = CGRect(x:0,y:0,width:bounds.width,height:heights[i])
            group.updateCompositor(configuration)
            let blur = group.blur.value(now)
            let pad = bounds.width<=500 ? 20.0 : configuration.fontSize
            let duet = prepared[i].main.isDuet
            let x = duet ? bounds.width-pad-group.layout.main.width : pad
            leadingXs.append(x)
            let bgFirst = prepared[i].backgroundFirst && !configuration.alwaysPostpositionBackground
            let reveal = group.reveal.value(now)
            let bgHeight = group.layout.background?.height ?? 0
            let bgFlowHeight = bgHeight+group.layout.gap
            let bs = configuration.scale ? 0.9+0.1*reveal : 1
            let mainY = group.layout.padding+(bgFirst ? bgFlowHeight*reveal : 0)
            let ms = group.scale.value(now)
            // AMLL scales a lyric line around its leading edge and vertical
            // centre. Anchoring at the top made the inactive shrink also move
            // the visible baseline, which reads as a small positional jitter
            // while the row is moving to its next stack slot.
            group.main.setPresentation(
                anchor: CGPoint(x:duet ? 1 : 0,y:0.5),
                position: CGPoint(x:x+(duet ? group.layout.main.width : 0),y:mainY+group.layout.main.height/2),
                scale: ms
            )
            let alphaTarget = Curves.clamp((ms-0.97)/0.03)
            group.alpha = alphaTarget
            group.lastMedia = media
            // Warm the focused line while a load entrance is still below the
            // viewport. Without this one-line prewarm the first paused frame
            // reports an uninitialized mask (0), then the mask jumps to its
            // authored position as the spring reaches the viewport.
            let entryFocus = min(max(0, focus), max(0, groups.count-1))
            let prewarmEntryFocus = runningEntryAnimation != nil && i == entryFocus
            group.isVisible = prewarmEntryFocus
                || (y+heights[i] >= -configuration.overscan && y<=bounds.height+configuration.overscan)
            group.setPresentation(
                position: CGPoint(x:0,y:y),
                opacity: groupOpacity,
                bounds: groupBounds,
                hidden: !group.isVisible,
                hoverFrame: groupBounds.insetBy(dx:8,dy:1),
                hoverHidden: hoveredIndex != i || !configuration.hoverBackground
            )
            let active = group.active
            let presentationActive = snapshot.playing.contains(i) || snapshot.highlighted.contains(i)
            // Resolve the freeze state before the live content is refreshed. A row
            // that stops being baked in this frame must refresh its glyph content
            // in this same frame: un-hiding a subtree whose content was frozen at
            // bake time and refreshing it one frame later showed a stale frame at
            // a shifted position, which is what made a hovered row flash and drift
            // before snapping back.
            // Settled-blur mode rejects rasterization whenever this row has blur,
            // so don't walk its glyph tree to compute a result that will be unused.
            let canRasterize = blur <= 0.01
                && group.isVisible
                && !active
                && !presentationActive
                && !highlightHold
                && !parallelHighlight
                && !seek
                && !entryMotionActive
                && !group.isReflowing
                // A group that is already cached has already passed the
                // settled check. Avoid walking every glyph again on every
                // display tick while it remains in the static state.
                && (group.isRasterized || group.settled(now))
            // A blurred row is always rendered from its baked bitmap. Bake
            // directly at `blurTarget` (let `bakeTransition()` handle the
            // cross-fade) instead of re-capturing the layer tree on the main
            // thread at every intermediate ramp radius.
            let canBake = group.isVisible
                && !active
                && !presentationActive
                && !highlightHold
                && !parallelHighlight
                && !seek
                // The entry animation, the blur ramp and playback do not block
                // a bake: without a live filter, waiting for them would leave
                // the visible rows sharp for seconds. The row's own content
                // being static (checked below) is what a bake actually needs.
                && !group.isReflowing
                && blurTarget > 0.01
                // A hovered row would bake the hover tint into the bitmap and
                // outlive the pointer, so leave it on the live path.
                && !group.isHovered
                && group.bakedContentIsStatic(now)
            if !canBake { group.unbakeBlur() }
            if Self.parityDebugEnabled {
                print("[parity] i=\(i) canBake=\(canBake) baked=\(group.isBlurBaked) static=\(group.bakedContentIsStatic(now)) visible=\(group.isVisible) active=\(group.active) presActive=\(presentationActive) hh=\(highlightHold) ph=\(parallelHighlight) seek=\(seek) entry=\(entryMotionActive) entryUntil=\(String(format: "%.2f", entryAnimationHandoffUntil)) now=\(String(format: "%.2f", now)) reflow=\(group.isReflowing) hover=\(group.isHovered)")
            }
            // Only skip the content refresh while the baked bitmap is what is on
            // screen. A rasterized row that is not baked still draws its live
            // subtree, so that subtree has to stay current for the unfreeze to be
            // seamless.
            let contentIsFrozenOnScreen = group.isBlurBaked
            let canReuseRasterizedContent = contentIsFrozenOnScreen
                && !active
                && !presentationActive
                && !highlightHold
                && !parallelHighlight
                && !seek
                && !entryMotionActive
                && !group.isReflowing
            if group.isVisible {
                if !canReuseRasterizedContent {
                    group.main.ensureContent(cache:cache,scale:scale,config:configuration,now:now)
                    group.background?.ensureContent(cache:cache,scale:scale,config:configuration,now:now)
                        group.main.update(now:now,media:animationTime,floatTime:floatTime,active:group.active,alpha:group.alpha,background:false,config:configuration,playing:clock.isPlaying,seek:seek,highlightHold:highlightHold,highlightCatchUpProgress:highlightCatchUpProgress,highlightFadeDuration:highlightFadeDuration,preserveHighlight:parallelHighlight)
                }
                if let background = group.background {
                    // For a background-first group, AMLL's negative margin
                    // keeps the visual bottom of the chorus attached to the
                    // main line while it is scaled and revealed.  Recreate
                    // that relation in points instead of letting the two
                    // layers drift independently.
                    //
                    // `main.root` is vertically centered.  The old formula
                    // treated `mainY` as the top edge and therefore applied
                    // the scale a second time to the background offset.  As
                    // the focused row changed scale this made the background
                    // snap by a fraction of a point, which is visible as
                    // granular line-to-line jitter.  Resolve the scaled main
                    // bounds first, then attach the background to those
                    // bounds with the fixed group gap.
                    let mainHeight = group.layout.main.height
                    let mainTop = mainY + (mainHeight-mainHeight*ms)/2
                    let mainBottom = mainTop + mainHeight*ms
                    let by = bgFirst
                        ? mainTop-group.layout.gap-background.layout.height*bs
                        : mainBottom+group.layout.gap
                    group.setBackgroundPresentation(position: CGPoint(x:x,y:by),opacity: Float(reveal))
                    background.setPresentation(
                        anchor: CGPoint(x:duet ? 1 : 0,y:0),
                        position: CGPoint(x:duet ? background.layout.width : 0,y:0),
                        scale: bs
                    )
                    background.setOpacity(configuration.usesOpaqueCompositing ? 1 : 0.4)
                    if !canReuseRasterizedContent {
                        background.update(now:now,media:animationTime,floatTime:floatTime,active:group.active,alpha:group.alpha,background:true,config:configuration,playing:clock.isPlaying,seek:seek,highlightHold:highlightHold,highlightCatchUpProgress:highlightCatchUpProgress,highlightFadeDuration:highlightFadeDuration,preserveHighlight:parallelHighlight)
                    }
                }
            } else { group.main.discardContent(); group.background?.discardContent() }
            // The decision was already taken above, before the content refresh;
            // here the bitmap is produced from the content that was just updated.
            // The one-row budget keeps baking from stacking synchronous
            // rasterization work into a single display tick.
            let bakeScale = blurTarget >= 1 ? max(1, backingScale*0.5) : backingScale
            if canBake, bakeBudget > 0, finishedBlurExits.isEmpty || finishedBlurExits.contains(i),
               group.bakeBlur(radius: blurTarget, scale: bakeScale, renderScale: renderScale, colorSpace: displayColorSpace, tolerance: 0.3) {
                bakeBudget = 0
            }
            // Keep rasterization for static sharp rows only: a baked row is a
            // single image already.
            let rasterizeEligible = canRasterize && !group.isBlurBaked
            group.setRasterized(rasterizeEligible, scale: scale)
            if !Self.haltSwitch.isEmpty {
                if clock.isPlaying {
                    if haltPlayStart.isInfinite { haltPlayStart = now }
                } else {
                    haltPlayStart = .infinity
                }
                let armed = Self.haltAfterSec <= 0 || (now - haltPlayStart) >= Self.haltAfterSec
                let wasBaked = haltBakedState[i] ?? false
                let isBakedNow = group.isBlurBaked
                haltBakedState[i] = isBakedNow
                if armed && ((Self.haltSwitch == "unbake" && wasBaked && !isBakedNow)
                    || (Self.haltSwitch == "bake" && !wasBaked && isBakedNow)) {
                    let msg = "[MelismaKit/halt] \(Self.haltSwitch) row=\(i) blur=\(String(format: "%.2f", blur)) y=\(String(format: "%.0f", y))\n"
                    try? msg.write(toFile: "/tmp/melismakit_halt.log", atomically: true, encoding: .utf8)
                    print(msg)
                    stopDisplayLink()
                }
            }
            frames.append(.init(index:i,y:y,height:heights[i],scale:ms,backgroundScale:bs,backgroundSlide:0,opacity:group.opacity.value(now),blur:blur,active:group.active,maskPosition:group.main.renderedCursor))
            if target+heights[i]>=0 && !seekCascade { stagger += baseDelay; if i>=focus { baseDelay /= 1.05 } }
        }
        if runningEntryAnimation != nil,
           groups.allSatisfy({ $0.y.settled(now) && $0.scale.settled(now) }) {
            runningEntryAnimation = nil
            entryAnimationHandoffUntil = now + 0.18
            for group in groups { group.entryDelayUntil = 0 }
        }
        if runningEntryAnimation == nil, now >= entryAnimationHandoffUntil {
            entryAnimationHandoffUntil = 0
        }
        let introMarkerY: Double? = {
            guard introInterlude else { return nil }
            // `LyricsInterludeFrame.y` is a center coordinate. Resolve the
            // normal focused row first, then remove the intro virtual slot
            // from its offset. This keeps .top/.center/.bottom semantics
            // identical for the marker and the real active line.
            let focusOffsetWithoutIntro = offsets[focusIndex] - gapHeight
            var normalOrigin = bounds.height*configuration.alignPosition - focusOffsetWithoutIntro
            if configuration.alignAnchor == .center { normalOrigin -= anchorHeight/2 }
            if configuration.alignAnchor == .bottom { normalOrigin -= anchorHeight }
            // The dots are centred on the same active-row anchor that the
            // first lyric will use after the intro slot is removed.
            return normalOrigin + anchorHeight/2 - interaction.offset - alignOffset
        }()
        let interludeFrame = updateDots(
            snapshot,
            media: media,
            now: now,
            frames: frames,
            leadingXs: leadingXs,
            introMarkerY: introMarkerY
        )
        let bottomText = configuration.bottomText
        if lastBottomText != bottomText {
            bottom.string = bottomText
            lastBottomText = bottomText
        }
        let bottomFontSize = CGFloat(max(10, configuration.fontSize * 0.5))
        if lastBottomFontSize != bottomFontSize {
            bottom.fontSize = bottomFontSize
            lastBottomFontSize = bottomFontSize
        }
        if lastBottomContentsScale != scale {
            bottom.contentsScale = scale
            lastBottomContentsScale = scale
        }
        // An empty bottom caption is not rendered. Do not move its text layer
        // along with every lyric frame; re-enable frame tracking when a
        // caption is configured later.
        if bottomText.isEmpty {
            lastBottomFrame = nil
        } else {
            let bottomFrame = CGRect(
                x: 20,
                y: origin + (offsets.last ?? 0) + configuration.fontSize,
                width: max(0, bounds.width - 40),
                height: configuration.fontSize * 2
            )
            if lastBottomFrame != bottomFrame {
                bottom.frame = bottomFrame
                lastBottomFrame = bottomFrame
            }
        }
        CATransaction.commit()
        let result = LyricsFrame(timeline:snapshot,groups:frames,interlude:interludeFrame,following:!interaction.suspended,glyphCacheBytes:cache.bytes,glyphCacheMisses:cache.misses,layoutCount:layoutEngine.layoutCount,renderMilliseconds:(CACurrentMediaTime()-started)*1000)
        lastFrame = result; onFrame?(result); return result
    }

    private func startPendingEntryAnimation(
        focus: Int,
        origin: Double,
        offsets: [Double],
        snapshot: LyricsTimelineSnapshot,
        now: Double
    ) {
        guard let pending = pendingEntryAnimation else { return }
        guard !groups.isEmpty else {
            pendingEntryAnimation = nil
            return
        }

        pendingEntryAnimation = nil
        runningEntryAnimation = pending
        let entryFocus = min(max(0, focus), max(0, groups.count-1))

        switch pending {
        case .load:
            // Groups are created below the viewport. A small initial scale
            // gives the spring rise a little depth without affecting the
            // authored text layout.
            let initialScale = configuration.scale ? 0.94 : 1
            // Re-arm the position track explicitly. A document can be
            // reloaded while the previous frame is still visible, so relying
            // only on GroupLayers' construction-time value can leave the new
            // entry starting at (or already settled on) its final target.
            let entryStartY = max(1, bounds.height * 2)
            for (i, group) in groups.enumerated() {
                group.y.snap(entryStartY, at: now)
                group.entryDelayUntil = now + min(0.28, Double(max(0, i-entryFocus))*0.04)
                group.scale.snap(initialScale,at:now)
            }
        case .wake:
            // The focused row starts exactly at its normal target. Rows above
            // begin farther above and rows below farther below, then both sides
            // move inward so the initial state has expanded line spacing.
            let spacing = min(180, max(20, configuration.fontSize*0.9))
            for i in groups.indices {
                let target = origin + (offsets.indices.contains(i) ? offsets[i] : 0)
                let distance = Double(abs(i-entryFocus))
                let direction: Double
                if i < entryFocus { direction = -1 }
                else if i > entryFocus { direction = 1 }
                else { direction = 0 }
                groups[i].y.snap(target + direction*distance*spacing,at:now)
                groups[i].entryDelayUntil = now + min(0.24, distance*0.04)

                let presentationActive = snapshot.playing.contains(i)
                    || snapshot.highlighted.contains(i)
                let normalScale = configuration.scale && clock.isPlaying
                    && !presentationActive ? 0.97 : 1
                groups[i].scale.snap(configuration.scale ? min(normalScale,0.97) : normalScale,at:now)
            }
        }
    }

    /// Build one upcoming row before its entry spring reaches the viewport.
    /// Visible rows still build immediately; this spreads their first glyph
    /// rasterization across the preceding display ticks without delaying text.
    private func prewarmEntryContent(focus: Int, origin: Double, offsets: [Double], now: Double, scale: Double) {
        let top = -configuration.overscan
        let bottom = bounds.height + configuration.overscan
        let candidate = groups.indices.lazy.filter { index in
            let group = self.groups[index]
            let needsMain = group.main.words.isEmpty && !group.layout.main.words.isEmpty
            let needsBackground = group.background.map { $0.words.isEmpty && !$0.layout.words.isEmpty } ?? false
            guard needsMain || needsBackground else { return false }
            let target = origin + offsets[index]
            guard target <= bottom, target + group.layout.expandedHeight >= top else { return false }
            let current = group.y.value(now)
            return current > bottom || current + group.layout.expandedHeight < top
        }.min { abs($0 - focus) < abs($1 - focus) }
        guard let index = candidate else { return }
        groups[index].main.ensureContent(cache: cache, scale: scale, config: configuration, now: now)
        groups[index].background?.ensureContent(cache: cache, scale: scale, config: configuration, now: now)
    }

    private func prepareGroupShells(now: Double, scale: Double) {
        groups.forEach { $0.teardown() }
        groups.removeAll(keepingCapacity: true)
        let size = max(10, configuration.fontSize)
        let emptyLine = LineTextLayout(
            words: [], sublines: [], height: size * 1.2,
            width: 0, fontSize: size, isDynamic: false
        )
        let shell = GroupTextLayout(
            main: emptyLine, background: nil, padding: size * 0.4,
            gap: size * 0.3, width: max(1, bounds.width)
        )
        for index in prepared.indices {
            let group = GroupLayers(
                index: index, layout: shell, initialY: bounds.height * 2,
                cache: cache, scale: scale, config: configuration, now: now
            )
            groups.append(group)
            content.insertSublayer(group.root, below: dots)
        }
    }

    private func beginIncrementalReflow(focus: Int) {
        pendingReflowIndices = prepared.indices.sorted {
            let lhs = abs($0 - focus), rhs = abs($1 - focus)
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        pendingReflowCursor = 0
        reflowInProgress = !pendingReflowIndices.isEmpty
    }

    @discardableResult
    private func processIncrementalReflow(now: Double, scale: Double, initial: Bool = false) -> Bool {
        guard reflowInProgress, let document else { return false }
        cache.budget = configuration.cacheBudgetBytes
        let started = CACurrentMediaTime()
        var processed = 0
        while pendingReflowCursor < pendingReflowIndices.count {
            if processed >= (initial ? reflowBatchLimit * 2 : reflowBatchLimit) { break }
            if processed > 0 && CACurrentMediaTime() - started >= reflowFrameBudget * (initial ? 2 : 1) { break }
            let index = pendingReflowIndices[pendingReflowCursor]
            pendingReflowCursor += 1
            reflowGroup(at: index, now: now, scale: scale, document: document)
            processed += 1
        }
        if pendingReflowCursor >= pendingReflowIndices.count {
            pendingReflowIndices.removeAll(keepingCapacity: true)
            pendingReflowCursor = 0
            reflowInProgress = false
        }
        return processed > 0
    }

    private func reflowGroup(at index: Int, now: Double, scale: Double, document: LyricsDocument) {
        guard prepared.indices.contains(index) else { return }
        let dynamic = usesVisualWordTiming(prepared[index].main, document: document)
            || prepared[index].background.map { usesVisualWordTiming($0, document: document) } == true
        let layout = layoutEngine.group(
            prepared[index],
            width: max(1, bounds.width),
            config: configuration,
            dynamic: dynamic,
            hasDuet: document.hasDuet
        )
        if index < groups.count {
            groups[index].reflow(layout, cache: cache, scale: scale, config: configuration, now: now)
        } else {
            let group = GroupLayers(
                index: index,
                layout: layout,
                initialY: bounds.height * 2,
                cache: cache,
                scale: scale,
                config: configuration,
                now: now
            )
            groups.append(group)
            content.insertSublayer(group.root, below: dots)
        }
    }

    private func setDotsHidden(_ hidden: Bool) {
        guard dotsHidden != hidden else { return }
        dotsHidden = hidden
        dots.isHidden = hidden
        dotLayers.forEach { $0.isHidden = hidden }
    }
    private func updateDots(
        _ snapshot: LyricsTimelineSnapshot,
        media: Double,
        now: Double,
        frames: [LyricsGroupFrame],
        leadingXs: [Double],
        introMarkerY: Double?
    ) -> LyricsInterludeFrame? {
        guard !frames.isEmpty else {
            setDotsHidden(true)
            return nil
        }
        guard let gap = snapshot.interlude else {
            // Once playback has actually left the previous gap, forget its
            // progress so seeking back into that gap gets a correct entrance.
            // A hidden marker caused by scrolling or a cover-blur layer keeps
            // the identity intact and therefore cannot trigger a duplicate
            // entrance on the next visible frame.
            if let identity = gapIdentity, !identity.range.contains(media) {
                gapIdentity = nil
                gapLastMedia = -Double.infinity
            }
            setDotsHidden(true)
            return nil
        }
        guard configuration.effectiveRenderLayer != .highlight,
              !interaction.dotsHidden(now)
        else {
            setDotsHidden(true)
            return nil
        }
        if gap != gapIdentity {
            gapIdentity = gap
            // The entrance clock is the authored gap start for both profiles.
            // Using the first observed media sample (the old upstream path)
            // restarts the fade when playback updates arrive late.
            gapEntrance = gap.range.start
            gapLastMedia = max(gap.range.start, media)
        }
        // The host media clock may briefly move backwards when a presentation
        // callback races the display link. Do not rewind the marker's own
        // elapsed time; AMLL advances InterludeDots by positive deltas and
        // therefore keeps an in-flight entrance from replaying.
        let dotsMedia = max(media, gapLastMedia)
        gapLastMedia = dotsMedia
        let sample = interludeSample(
            elapsed: dotsMedia-gapEntrance,
            duration: gap.range.end-gapEntrance,
            profile: configuration.profile
        )
        let dotScale = configuration.interludeDotScale.isFinite
            ? min(4,max(0.25,configuration.interludeDotScale))
            : 1
        let size = max(1,configuration.fontSize*0.3*dotScale)
        let step = size*1.7
        setDotsHidden(false)
        // Entrance and exit are a single global fade. Per-dot progress is
        // represented by the inactive-to-active color below, so all surfaces
        // retain an actual inactive state instead of forcing three bright dots.
        dots.opacity = Float(Curves.clamp(sample.opacity))

        let nextIndex = min(frames.count-1,max(0,gap.anchor+1))
        let leadingX = leadingXs.indices.contains(nextIndex)
            ? leadingXs[nextIndex]
            : (bounds.width <= 500 ? 20.0 : configuration.fontSize)
        let nextLineIsDuet = prepared.indices.contains(nextIndex)
            && prepared[nextIndex].main.isDuet
        let dotWidth = size + step*2
        let dotHeight = interludeMarkerHeight
        // Align the marker with the next singing line: left-edge for a main
        // line and right-edge for a duet line. Keep that edge pinned while the
        // centered layer breathes so the marker does not drift across the row.
        let peakScale = 0.7*1.05
        let pad = bounds.width <= 500 ? 20.0 : configuration.fontSize
        let alignmentEdgeX = nextLineIsDuet ? bounds.width-pad : leadingX
        let dotX = nextLineIsDuet
            ? alignmentEdgeX-dotWidth*(1+peakScale)/2
            : alignmentEdgeX+dotWidth*(peakScale-1)/2

        let nextTop = frames[nextIndex].y
        let previousBottom: Double
        if gap.anchor >= 0, frames.indices.contains(gap.anchor) {
            previousBottom = frames[gap.anchor].y + frames[gap.anchor].height
        } else {
            previousBottom = nextTop - interludeSlotHeight
        }
        // The marker is attached to the preceding row's bottom edge with a
        // fixed margin. Intro gaps use the virtual active anchor calculated
        // above; normal gaps use the same slot contract between real rows.
        let centerY = gap.anchor == -1 && introMarkerY != nil
            ? introMarkerY!
            : previousBottom + interludeMarkerMargin + dotHeight/2
        dots.bounds = CGRect(x:0,y:0,width:dotWidth,height:dotHeight)
        dots.position = CGPoint(x:dotX+dotWidth/2,y:centerY)
        dots.transform = CATransform3DMakeScale(sample.scale,sample.scale,1)
        for i in 0..<3 {
            dotLayers[i].frame = CGRect(
                x: Double(i)*step,
                y: (dotHeight-size)/2,
                width: size,
                height: size
            )
            dotLayers[i].cornerRadius = size/2
            // AMLL's walk starts at 0.25. Normalize that baseline to the
            // configured inactive color, then blend toward the exact active
            // main-lyric color as each dot walks in.
            let walk = sample.walk.indices.contains(i) ? sample.walk[i] : 0
            let progress = Curves.clamp((walk-0.25)/0.75)
            dotLayers[i].backgroundColor = interpolateLyricsColor(
                configuration.palette.mainInactive,
                configuration.palette.mainActive,
                progress
            ).cgColor
        }
        return LyricsInterludeFrame(
            anchor: gap.anchor,
            range: gap.range,
            x: dotX,
            y: centerY,
            width: dotWidth,
            height: dotHeight,
            scale: sample.scale,
            opacity: sample.opacity,
            walk: sample.walk
        )
    }

    public func groupIndex(at point: CGPoint) -> Int? {
        let now = previousHost ?? CACurrentMediaTime()
        if let group = groups.first(where: { group in
            guard group.opacity.value(now) > 0.01 else { return false }
            let reveal = group.reveal.value(now)
            let height = group.layout.collapsedHeight
                + (group.layout.expandedHeight - group.layout.collapsedHeight) * reveal
            let y = group.y.value(now)
            return point.y >= y && point.y < y + height
        }) {
            return group.index
        }
        return lastFrame?.groups.first {
            $0.opacity > 0.01 && point.y >= $0.y && point.y < $0.y + $0.height
        }?.index
    }
    private func lyricViewportContains(_ point: CGPoint) -> Bool {
        guard !isPointerInteractionSuppressed,
              bounds.contains(point)
        else { return false }
        // SwiftUI's fullscreen mask/offset can make AppKit's `visibleRect`
        // describe only a lower slice of this layer-backed view. The visual
        // effect is row-gated by `pointerRegionContains`; using `bounds` here
        // keeps the complete lyric column hittable while still rejecting
        // points outside the hosted window and covered mini-player.
        return true
    }
    private func pointerRegionContains(_ point: CGPoint) -> Bool {
        guard lyricViewportContains(point) else { return false }
        // The NSView is intentionally taller than the masked fullscreen
        // viewport. Only a rendered lyric row is a hover surface; whitespace,
        // overbleed and the area below the embedded window must stay inert.
        return groupIndex(at: point) != nil
    }
    public func seekTime(forGroup index: Int) -> Double? {
        guard prepared.indices.contains(index) else { return nil }
        return max(0,prepared[index].source.main.range.start+configuration.timing.seekOffset)
    }
    public func scroll(by delta: Double, hostTime: Double = CACurrentMediaTime()) {
        guard delta.isFinite else { return }
        setPointerInside(true,hostTime:hostTime)
        let oldOffset = interaction.offset
        interaction.scroll(delta,now:hostTime,timeline:timeline.snapshot)
        clearUntil = hostTime+configuration.motion.pointerExitDelay
        interaction.offset = max(scrollBoundary.min,min(scrollBoundary.max,interaction.offset))
        let translation = oldOffset-interaction.offset
        for group in groups { group.y.translate(translation) }
        wake()
    }
    public func setPointerInside(_ inside: Bool, hostTime: Double = CACurrentMediaTime()) {
        let nextInside = inside && !isPointerInteractionSuppressed
        hoverInside = nextInside
        if !nextInside {
            clearUntil = hostTime+configuration.motion.pointerExitDelay
            hoveredIndex = nil
            interaction.pointerExited(now: hostTime)
        }
        wake()
    }
    public func setPointerInteractionSuppressed(_ suppressed: Bool, hostTime: Double = CACurrentMediaTime()) {
        guard isPointerInteractionSuppressed != suppressed else {
            if suppressed { setPointerInside(false, hostTime: hostTime) }
            return
        }
        isPointerInteractionSuppressed = suppressed
        if suppressed {
            setPointerInside(false, hostTime: hostTime)
        } else {
            // The overlay may disappear while the mouse is already over a
            // lyric. Reconcile from the authoritative screen position instead
            // of waiting for a new mouse-moved event.
            reconcilePointerTracking(hostTime: hostTime)
        }
    }
    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Same gate as AppKit's hit test: the whole lyric column scrolls, while
        // row-level highlighting stays gated by `pointerRegionContains`.
        lyricViewportContains(point)
    }
    /// UIKit has no global pointer location to query; hover gestures deliver
    /// the authoritative pointer state instead.
    private func reconcilePointerTracking(hostTime: Double = CACurrentMediaTime()) {}

    // MARK: Touch and pointer input

    fileprivate func installTouchInteraction() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(tap); addGestureRecognizer(pan); addGestureRecognizer(hover)
        contextMenuDelegate.view = self
        addInteraction(UIContextMenuInteraction(delegate: contextMenuDelegate))
    }
    /// A tap on a row seeks to it, like a click on macOS.
    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: self)
        guard pointerRegionContains(point),
              let i = groupIndex(at: point),
              let time = seekTime(forGroup: i)
        else { return }
        stopFling()
        interaction.resume(); onSeek?(time); wake()
    }
    /// Dragging browses the lyrics the way a scroll wheel does on macOS; a
    /// release with speed continues with UIScrollView's normal deceleration.
    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let now = CACurrentMediaTime()
        switch recognizer.state {
        case .began:
            stopFling(exitPointer: false)
            panTranslation = 0
            setPointerInside(true, hostTime: now)
        case .changed:
            let translation = recognizer.translation(in: self).y
            scroll(by: -(translation - panTranslation), hostTime: now)
            panTranslation = translation
        case .ended, .cancelled, .failed:
            let velocity = -recognizer.velocity(in: self).y
            if recognizer.state == .ended, abs(velocity) > 60 {
                flingVelocity = velocity; flingLastHost = now; wake()
            } else {
                setPointerInside(false, hostTime: now)
            }
        default: break
        }
    }
    /// iPad pointer hover mirrors the AppKit tracking area.
    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        let now = CACurrentMediaTime()
        switch recognizer.state {
        case .began, .changed:
            let point = recognizer.location(in: self)
            if pointerRegionContains(point) {
                if !hoverInside { setPointerInside(true, hostTime: now) }
                hoveredIndex = groupIndex(at: point)
            } else if hoverInside {
                setPointerInside(false, hostTime: now)
            }
        default:
            if hoverInside { setPointerInside(false, hostTime: now) }
        }
    }
    /// Advance an in-flight fling by one display frame.
    fileprivate func advanceFling(_ now: Double) {
        guard flingVelocity != 0, let last = flingLastHost else { return }
        let dt = min(0.05, max(0, now - last))
        flingLastHost = now
        let before = interaction.offset
        scroll(by: flingVelocity * dt, hostTime: now)
        // UIScrollView.DecelerationRate.normal: 0.998 per millisecond.
        flingVelocity *= pow(0.998, dt * 1000)
        if abs(flingVelocity) < 20 || (dt > 0 && abs(interaction.offset - before) < 0.01) {
            stopFling()
        }
    }
    private func stopFling(exitPointer: Bool = true) {
        guard flingVelocity != 0 else { return }
        flingVelocity = 0; flingLastHost = nil
        if exitPointer { setPointerInside(false) }
    }
    fileprivate func copyableText(at point: CGPoint) -> String? {
        guard pointerRegionContains(point), let i = groupIndex(at: point), prepared.indices.contains(i) else { return nil }
        return prepared[i].source.main.text
    }
    public func snapshotImage(scale: Double = 2) -> CGImage? {
        layoutIfNeeded()
        CATransaction.flush()
        let w = max(1,Int(bounds.width*scale)), h = max(1,Int(bounds.height*scale))
        guard let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let pixelBounds = CGRect(x:0,y:0,width:w,height:h)
        let backdrop = configuration.backdropColor ?? LyricsColor(0.055,0.075,0.12)
        context.setFillColor(backdrop.cgColor); context.fill(pixelBounds)
        // A row still waiting for its bake is drawn sharp by CALayer.render(in:);
        // blur it here so the export matches what the row will settle into.
        let visible = groups.filter { !$0.root.isHidden }
        let dotsHidden = dots.isHidden, bottomHidden = bottom.isHidden
        // The backdrop is already filled above. Left on `content`, it would make
        // every per-row capture opaque and the last one would cover the rows.
        let contentBackground = content.backgroundColor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer {
            visible.forEach { $0.root.isHidden = false }; dots.isHidden = dotsHidden; bottom.isHidden = bottomHidden
            content.backgroundColor = contentBackground
            CATransaction.commit()
        }
        groups.forEach { $0.root.isHidden = true }; dots.isHidden = true; bottom.isHidden = true
        content.backgroundColor = nil
        func capture() -> CGImage? {
            guard let bitmap = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.scaleBy(x:scale,y:scale); bitmap.translateBy(x:0,y:bounds.height); bitmap.scaleBy(x:1,y:-1)
            hostLayer.render(in:bitmap); return bitmap.makeImage()
        }
        for group in visible {
            group.root.isHidden = false
            if let image = capture() {
                let radius = group.isBlurBaked ? 0 : group.blur.value(previousHost ?? 0)*scale
                let filtered = radius>0.01 ? GroupLayers.gaussianApproximation(image,sigma:radius) : image
                if let filtered { context.draw(filtered,in:pixelBounds) }
            }
            group.root.isHidden = true
        }
        dots.isHidden = dotsHidden; bottom.isHidden = bottomHidden
        if let image = capture() { context.draw(image,in:pixelBounds) }
        return context.makeImage()
    }
}
