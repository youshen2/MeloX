// 在仓库根目录创建 build 后运行（macOS 15+）：
// xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macosx15.0" \
//   MeloX/Core/Artwork/{ArtworkDownload,AnimatedArtworkRequest}.swift \
//   Tests/Playback/AnimatedArtworkChecks.swift -o build/ArtworkChecks
// build/ArtworkChecks
import Foundation

private final class ArtworkProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let scenario = url.lastPathComponent
        let headers = scenario == "declared" ? ["Content-Length": "52428801"] : [:]
        let response = HTTPURLResponse(
            url: url, statusCode: scenario == "status" ? 403 : 200,
            httpVersion: nil, headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        switch scenario {
        case "declared", "status":
            return // 不发送正文或完成事件，必须在响应头阶段拒收。
        case "cancel":
            client?.urlProtocol(self, didLoad: Data([1]))
            return
        case "timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        case "exact", "overflow":
            let chunk = Data(repeating: 1, count: 1_048_576)
            for _ in 0..<50 { client?.urlProtocol(self, didLoad: chunk) }
            if scenario == "overflow" {
                client?.urlProtocol(self, didLoad: Data([2]))
                return // 故意不结束响应，等待接收端主动停止。
            }
        default:
            precondition(scenario == "empty")
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

private actor Attempts {
    private(set) var count = 0
    private var first: CheckedContinuation<URL, Never>?

    func prepare() async throws -> URL {
        count += 1
        if count == 1 {
            return await withCheckedContinuation { first = $0 }
        }
        if count == 2 { throw URLError(.timedOut) }
        return URL(fileURLWithPath: "current.mp4")
    }

    func finishOldRequest() {
        first!.resume(returning: URL(fileURLWithPath: "obsolete.mp4"))
        first = nil
    }
}

@main
struct AnimatedArtworkChecks {
    static func main() async throws {
        precondition(ArtworkByteLimit.maximum == 52_428_800)
        // 直接检查实际交付字节，避免 HTTP 层按虚假的小长度截断正文。
        var limit = try ArtworkByteLimit(expected: 1)
        try limit.accept(52_428_799)
        do {
            try limit.accept(2)
            fatalError("Accepted oversized chunk")
        } catch let error as URLError { precondition(error.code == .dataLengthExceedsMaximum) }
        precondition(limit.received == 52_428_799)

        let marker = "PRIVATE_FIXTURE"
        let nested = NSError(domain: marker, code: 1, userInfo: [NSLocalizedDescriptionKey: marker])
        let failure = URLError(.badServerResponse, userInfo: [
            NSUnderlyingErrorKey: nested, NSURLErrorFailingURLStringErrorKey: marker
        ])
        precondition(artworkFailure(failure) == "HTTP response")
        precondition(artworkFailure(nested) == "unavailable")

        try await checkDownload("exact")
        try await checkDownload("overflow", expected: .dataLengthExceedsMaximum)
        try await checkDownload("declared", expected: .dataLengthExceedsMaximum)
        try await checkDownload("status", expected: .badServerResponse)
        try await checkDownload("empty", expected: .zeroByteResource)
        try await checkDownload("timeout", expected: .timedOut)
        try await checkDownload("cancel")
        await checkRequests()
        print("PASS: artwork downloads, error categories and request lifecycle")
    }

    private static func checkDownload(_ scenario: String, expected: URLError.Code? = nil) async throws {
        let destination = URL(fileURLWithPath: "build/\(UUID()).download.mp4")
        defer { try! FileManager.default.removeItem(at: destination) }
        let transfer = Task {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ArtworkProtocol.self]
            try await ArtworkDownload.download(
                URL(string: "https://artwork.invalid/\(scenario)")!, to: destination, configuration: config
            )
        }
        func size() -> Int? {
            try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
        }
        if scenario == "cancel" {
            let deadline = ContinuousClock.now + .seconds(5)
            while size() != 1 {
                precondition(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            transfer.cancel()
        }
        do {
            try await transfer.value
            precondition(scenario == "exact" && size() == 52_428_800)
        } catch is CancellationError {
            precondition(scenario == "cancel")
        } catch let error as URLError {
            precondition(error.code == expected)
            if scenario == "overflow" { precondition(size() == 52_428_800) }
            if scenario == "declared" { precondition(size() == 0) }
        }
    }

    @MainActor
    private static func checkRequests() async {
        let attempts = Attempts()
        let request = AnimatedArtworkRequest(id: UUID()) { try await attempts.prepare() }
        let old = Task { await request.fileURL() }
        while (await attempts.count) == 0 { await Task.yield() }
        request.suspend()
        let suspended = await request.fileURL()
        precondition(suspended == nil)
        request.resume()
        let failed = await request.fileURL()
        precondition(failed == nil)
        async let a = request.fileURL()
        async let b = request.fileURL()
        let results = await [a, b]
        precondition(results.allSatisfy { $0?.lastPathComponent == "current.mp4" })
        await attempts.finishOldRequest()
        let stale = await old.value
        let cached = await request.fileURL()
        let count = await attempts.count
        precondition(stale == nil && cached == results.first! && count == 3)
        request.cancel()
        let cancelled = await request.fileURL()
        precondition(cancelled == nil)
    }
}
