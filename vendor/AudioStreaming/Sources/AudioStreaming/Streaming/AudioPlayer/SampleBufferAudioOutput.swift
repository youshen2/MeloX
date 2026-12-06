import AVFoundation
import CoreMedia

/// A presentation timeline shared by the players that participate in a transition.
public final class SampleBufferAudioSession {
    private static let overlapLead = CMTime(value: 3, timescale: 10)
    let queue = DispatchQueue(label: "AudioStreaming.sample-buffer", qos: .userInitiated)
    let clock = AVSampleBufferRenderSynchronizer()
    private let queueKey = DispatchSpecificKey<Bool>()
    private var playing = Set<ObjectIdentifier>()

    public init() {
        queue.setSpecific(key: queueKey, value: true)
        clock.delaysRateChangeUntilHasSufficientMediaData = false
    }

    func sync<T>(_ action: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return try action() }
        return try queue.sync(execute: action)
    }

    fileprivate var nextStartTime: CMTime {
        let now = max(.zero, clock.currentTime())
        // A deck joining a running clock needs time to feed its own output pipeline.
        return playing.isEmpty ? now : now + Self.overlapLead
    }

    fileprivate func startPlaying(_ output: SampleBufferAudioOutput, at start: CMTime) {
        if playing.isEmpty {
            // PCM has already been enqueued, so anchor directly at its first timestamp.
            clock.setRate(1, time: start)
        } else if clock.rate == 0 {
            clock.rate = 1
        }
        playing.insert(ObjectIdentifier(output))
    }

    fileprivate func stopPlaying(_ output: SampleBufferAudioOutput) {
        if playing.remove(ObjectIdentifier(output)) != nil, playing.isEmpty {
            clock.rate = 0
        }
    }
}

/// Owns PCM until it has been presented, including across pause and renderer flush.
/// All instance operations are serialized on the session queue.
final class SampleBufferAudioOutput {
    private static let enqueueHorizon = 0.5

    private struct Chunk {
        let bytes: Data
        let frames: Int
        let sourceStart: Double
        let rate: Double
    }

    private struct Scheduled {
        let chunk: Chunk
        let start: CMTime
    }

    private let session: SampleBufferAudioSession
    private let renderer = AVSampleBufferAudioRenderer()
    private let format: AVAudioFormat
    private let sampleRate: Int32
    private let bytesPerFrame: Int
    private let notificationCenter = NotificationCenter.default
    private var observers: [NSObjectProtocol] = []
    private var pending: [Chunk] = []
    private var scheduled: [Scheduled] = []
    private var lastPosition = 0.0
    private var presenting = false
    private var hasEnqueuedAudio = false

    var volume: Float {
        get { renderer.volume }
        set { renderer.volume = newValue }
    }
    var error: Error? { renderer.error }
    var position: Double {
        let now = session.clock.currentTime()
        if let active = scheduled.first(where: { end(of: $0) > now }) {
            return active.chunk.sourceStart + max(0, (now - active.start).seconds) * active.chunk.rate
        }
        return scheduled.last.map { sourceEnd(of: $0.chunk) } ?? lastPosition
    }
    var isEmpty: Bool { pending.isEmpty && scheduled.isEmpty }
    var canAcceptAudio: Bool {
        let pendingSeconds = pending.reduce(0.0) { $0 + Double($1.frames) / Double(sampleRate) }
        let scheduledSeconds = scheduled.last.map {
            max(0, (end(of: $0) - session.clock.currentTime()).seconds)
        } ?? 0
        return pendingSeconds + scheduledSeconds < Self.enqueueHorizon
    }

    init(session: SampleBufferAudioSession, format: AVAudioFormat) {
        self.session = session
        sampleRate = Int32(format.sampleRate.rounded())
        bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        if format.channelLayout == nil, [1, 2].contains(format.channelCount),
           let layout = AVAudioChannelLayout(
               layoutTag: format.channelCount == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
           ) {
            self.format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate,
                interleaved: true, channelLayout: layout
            )
        } else {
            self.format = format
        }
        session.sync { session.clock.addRenderer(renderer) }
        observers = [
            .AVSampleBufferAudioRendererWasFlushedAutomatically,
            .AVSampleBufferAudioRendererOutputConfigurationDidChange
        ].map { name in
            notificationCenter.addObserver(forName: name, object: renderer, queue: nil) { [weak self] note in
                let time = (note.userInfo?[AVSampleBufferAudioRendererFlushTimeKey] as? NSValue)?.timeValue
                session.queue.async { [weak self] in self?.recoverFlushedAudio(at: time) }
            }
        }
    }

    deinit {
        for observer in observers { notificationCenter.removeObserver(observer) }
        session.sync {
            flushRenderer()
            session.clock.removeRenderer(renderer, at: .invalid)
        }
    }

    func setSpatializationFormats(_ formats: AVAudioSpatializationFormats) {
        guard renderer.allowedAudioSpatializationFormats != formats else { return }
        renderer.allowedAudioSpatializationFormats = formats
        recoverFlushedAudio(at: nil)
    }

    func setPresenting(_ enabled: Bool) {
        guard presenting != enabled else { return }
        presenting = enabled
        if !enabled { recoverFlushedAudio(at: nil) }
    }

    func reset(to position: Double) {
        presenting = false
        flushRenderer()
        pending.removeAll(keepingCapacity: true)
        scheduled.removeAll(keepingCapacity: true)
        lastPosition = position
    }

    func append(_ buffer: AVAudioPCMBuffer, sourceStart: Double, rate: Double) {
        guard buffer.frameLength > 0, let bytes = buffer.audioBufferList.pointee.mBuffers.mData else { return }
        pending.append(Chunk(
            bytes: Data(bytes: bytes, count: Int(buffer.frameLength) * bytesPerFrame),
            frames: Int(buffer.frameLength), sourceStart: sourceStart, rate: rate
        ))
    }

    func enqueue() throws {
        retirePresentedAudio(at: session.clock.currentTime())
        guard presenting else { return }
        if let error { throw error }
        // The clock can pass the end of our schedule while the renderer still holds late buffers.
        if scheduled.isEmpty, !pending.isEmpty, hasEnqueuedAudio { flushRenderer() }
        while renderer.isReadyForMoreMediaData, let chunk = pending.first {
            let start = scheduled.last.map { end(of: $0) } ?? session.nextStartTime
            let schedule = Scheduled(chunk: chunk, start: start)
            renderer.enqueue(try sampleBuffer(for: schedule))
            hasEnqueuedAudio = true
            scheduled.append(schedule)
            pending.removeFirst()
        }
        if let error { throw error }
        if let first = scheduled.first { session.startPlaying(self, at: first.start) }
    }

    private func recoverFlushedAudio(at time: CMTime?) {
        guard let first = scheduled.first else {
            flushRenderer()
            return
        }
        let now = session.clock.currentTime()
        let cutoff = time.flatMap { $0.isNumeric && $0 >= first.start && $0 <= now ? $0 : nil } ?? now
        retirePresentedAudio(at: cutoff)
        flushRenderer()
        var replay: [Chunk] = []
        for item in scheduled {
            let offset = CMTimeConvertScale(
                max(cutoff - item.start, .zero), timescale: sampleRate, method: .roundTowardZero
            ).value
            let drop = min(Int(offset), item.chunk.frames)
            guard drop > 0 else { replay.append(item.chunk); continue }
            let position = item.chunk.sourceStart + Double(drop) / Double(sampleRate) * item.chunk.rate
            lastPosition = position
            if drop < item.chunk.frames {
                replay.append(Chunk(
                    bytes: Data(item.chunk.bytes.dropFirst(drop * bytesPerFrame)),
                    frames: item.chunk.frames - drop, sourceStart: position, rate: item.chunk.rate
                ))
            }
        }
        scheduled.removeAll(keepingCapacity: true)
        pending.insert(contentsOf: replay, at: 0)
    }

    private func flushRenderer() {
        session.stopPlaying(self)
        guard hasEnqueuedAudio else { return }
        renderer.flush()
        hasEnqueuedAudio = false
    }

    private func retirePresentedAudio(at time: CMTime) {
        while let first = scheduled.first, end(of: first) <= time {
            lastPosition = sourceEnd(of: first.chunk)
            scheduled.removeFirst()
        }
    }

    private func end(of item: Scheduled) -> CMTime {
        item.start + CMTime(value: Int64(item.chunk.frames), timescale: sampleRate)
    }

    private func sourceEnd(of chunk: Chunk) -> Double {
        chunk.sourceStart + Double(chunk.frames) / Double(sampleRate) * chunk.rate
    }

    private func sampleBuffer(for item: Scheduled) throws -> CMSampleBuffer {
        let bytes = item.chunk.bytes
        var block: CMBlockBuffer?
        try check(CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes.count, flags: 0, blockBufferOut: &block
        ))
        guard let block else { throw AudioSystemError.engineFailure }
        try bytes.withUnsafeBytes { data in
            try check(CMBlockBufferReplaceDataBytes(
                with: data.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count
            ))
        }
        var sample: CMSampleBuffer?
        try check(CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format.formatDescription,
            sampleCount: item.chunk.frames, presentationTimeStamp: item.start,
            packetDescriptions: nil, sampleBufferOut: &sample
        ))
        guard let sample else { throw AudioSystemError.engineFailure }
        return sample
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
