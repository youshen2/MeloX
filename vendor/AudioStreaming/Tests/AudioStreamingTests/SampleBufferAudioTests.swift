import AVFoundation
import XCTest
@testable import AudioStreaming

final class SampleBufferAudioTests: XCTestCase {
    func testAudioIsQueuedAheadOfThePresentationClock() async throws {
        let session = SampleBufferAudioSession()
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true
        ))
        let output = SampleBufferAudioOutput(session: session, format: format)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 9_600))
        buffer.frameLength = buffer.frameCapacity
        let audio = buffer.mutableAudioBufferList.pointee.mBuffers
        let bytes = try XCTUnwrap(audio.mData)
        bytes.initializeMemory(as: UInt8.self, repeating: 0, count: Int(audio.mDataByteSize))

        try session.sync {
            output.volume = 0
            output.reset(to: 4)
            output.setPresenting(true)
            XCTAssertEqual(session.clock.rate, 0)

            output.append(buffer, sourceStart: 4, rate: 1)
            // A queue shorter than the device's scheduling lead can starve even while decoding.
            XCTAssertTrue(output.canAcceptAudio)
            try output.enqueue()
            XCTAssertEqual(session.clock.rate, 1)
            XCTAssertEqual(output.position, 4, accuracy: 0.01)
            let renderer = try XCTUnwrap(session.clock.renderers.first)
            NotificationCenter.default.post(
                name: .AVSampleBufferAudioRendererWasFlushedAutomatically,
                object: renderer
            )
        }
        let resumedAt = try session.sync {
            XCTAssertEqual(session.clock.rate, 0)
            XCTAssertEqual(output.position, 4, accuracy: 0.01)
            XCTAssertFalse(output.isEmpty)
            let start = max(.zero, session.clock.currentTime())
            try output.enqueue()
            XCTAssertEqual(session.clock.rate, 1)
            return start
        }
        try await until { session.sync { (session.clock.currentTime() - resumedAt).seconds } >= 0.15 }
        XCTAssertGreaterThan(session.sync { output.position }, 4.10)

        // Let the previous schedule expire before the producer supplies more PCM.
        try await until { session.sync { output.position } >= 4.20 }
        try session.sync {
            output.append(buffer, sourceStart: 4.20, rate: 1)
            try output.enqueue()
            XCTAssertEqual(output.position, 4.20, accuracy: 0.01)
            XCTAssertEqual(session.clock.rate, 1)
        }
        try await until { session.sync { output.position } > 4.30 }
    }

    func testPrerollPauseSeekAndPresentTwoDecks() async throws {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "audio", withExtension: "flac", subdirectory: "Fixtures")
        )
        let session = SampleBufferAudioSession()
        let first = AudioPlayer(sampleBufferSession: session)
        let second = AudioPlayer(sampleBufferSession: session)
        let firstObserver = Observer()
        let secondObserver = Observer()
        first.delegate = firstObserver
        second.delegate = secondObserver
        defer {
            first.stop()
            second.stop()
        }
        for player in [first, second] {
            let equalizer = AVAudioUnitEQ(numberOfBands: 1)
            equalizer.bands[0].filterType = .parametric
            equalizer.bands[0].frequency = 1_200
            equalizer.bands[0].gain = -2
            equalizer.bands[0].bypass = false
            player.attach(node: equalizer)
            player.volume = 0
            player.setSpatializationFormats(.monoStereoAndMultichannel)
            player.play(url: url)
        }
        try await until { first.state == .playing && second.state == .playing }
        XCTAssertEqual(first.progress, 0, accuracy: 0.01)
        XCTAssertEqual(second.progress, 0, accuracy: 0.01)
        first.setPresentationEnabled(true)
        try await until { first.progress > 0.15 }
        XCTAssertEqual(second.progress, 0, accuracy: 0.01)

        second.rate = 1.05
        second.setPresentationEnabled(true)
        try await until { second.progress > 0.15 && first.progress > 0.27 }

        first.pause()
        let pausedAt = first.progress
        let secondAtPause = second.progress
        try await until { second.progress > secondAtPause + 0.13 }
        XCTAssertEqual(first.progress, pausedAt, accuracy: 0.025)
        first.resume()
        try await until { first.progress > pausedAt + 0.10 }

        second.stop()
        first.seek(to: 2.1)
        first.seek(to: 3.0)
        try await until { !first.isSeeking && first.progress > 3.10 }
        XCTAssertLessThan(first.progress, 3.45)
        XCTAssertEqual(firstObserver.errors, [])
        XCTAssertEqual(secondObserver.errors, [])

        let duration = first.duration
        XCTAssertGreaterThan(duration, 3.7)
        try await until { firstObserver.didBuffer }
        let endingSeek = duration - 0.5
        first.seek(to: endingSeek)
        try await until { first.state == .playing && !first.isSeeking }
        XCTAssertEqual(first.progress, endingSeek, accuracy: 0.10)
        try await until(timeout: 1.5) { firstObserver.completed.count == 1 }
        XCTAssertEqual(firstObserver.completed[0], duration, accuracy: 0.10)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(firstObserver.completed.count, 1)
        XCTAssertEqual(firstObserver.errors, [])
    }

    private func until(
        timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        guard condition() else {
            XCTFail("Timed out waiting for playback", file: file, line: line)
            throw CancellationError()
        }
    }

    private final class Observer: AudioPlayerDelegate {
        private let lock = NSLock()
        private var positions: [Double] = []
        private var failures: [AudioPlayerError] = []
        private var buffered = false
        var completed: [Double] { lock.withLock { positions } }
        var errors: [AudioPlayerError] { lock.withLock { failures } }
        var didBuffer: Bool { lock.withLock { buffered } }

        func audioPlayerDidStartPlaying(player: AudioPlayer, with entryId: AudioEntryId) {}
        func audioPlayerDidFinishBuffering(player: AudioPlayer, with entryId: AudioEntryId) {
            lock.withLock { buffered = true }
        }
        func audioPlayerStateChanged(player: AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {}
        func audioPlayerDidFinishPlaying(player: AudioPlayer, entryId: AudioEntryId,
                                         stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
            if stopReason == .eof { lock.withLock { positions.append(progress) } }
        }
        func audioPlayerUnexpectedError(player: AudioPlayer, error: AudioPlayerError) {
            lock.withLock { failures.append(error) }
        }
        func audioPlayerDidCancel(player: AudioPlayer, queuedItems: [AudioEntryId]) {}
        func audioPlayerDidReadMetadata(player: AudioPlayer, metadata: [String: String]) {}
    }
}
