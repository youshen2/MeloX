import UIKit

// Run with the MobileMelismaKit sources in a Mac Catalyst app host.
@main
final class MobileLyricBlurChecks: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Task { @MainActor in await checkLineTransition() }
        return true
    }

    @MainActor private func checkLineTransition() async {
        let view = LyricsView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.automaticDisplayUpdates = false
        view.configuration.timing.enabled = false
        view.configuration.preserveCompletedHighlight = false
        let groups = ["First line", "Second line"].enumerated().map { index, text in
            let start = Double(index * 2)
            let range = LyricRange(start, start + 2)
            return LyricGroup(main: LyricLine(id: String(index), range: range,
                words: [LyricWord(id: "0", text: text, range: range)],
                translations: [LyricTextLayer(language: "zh-Hans", text: "翻译")]))
        }
        let document = LyricsDocument(groups: groups, title: "", duration: 4, diagnostics: [], timingMode: .line)
        let start = CACurrentMediaTime()
        view.install(document: document, time: 1, playing: false, hostTime: start)
        _ = view.synchronize(time: 1, playing: true, hostTime: start)
        view.render(at: start + 0.9)

        // Keep media time inside the handoff while the asynchronous bitmap is
        // produced. Advancing the clock would mask a wait for the 2.4s exit.
        let handoff = start + 1.05
        let deadline = CACurrentMediaTime() + 3
        repeat {
            view.render(at: handoff)
            if view.blurBakedGroupIndices.contains(0) { break }
            try? await Task.sleep(for: .milliseconds(10))
        } while CACurrentMediaTime() < deadline
        precondition(view.blurBakedGroupIndices == [0], "Only the previous row should display a blurred bitmap")

        _ = view.synchronize(time: 1, playing: false, seek: true, hostTime: handoff)
        let back = view.render(at: handoff)
        precondition(back.groups[0].active && !view.blurBakedGroupIndices.contains(0))
        view.releaseRenderingResources()
        print("Mobile lyric blur handoff and backward seek passed")
        exit(0)
    }
}
