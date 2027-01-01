import Foundation
import Synchronization

nonisolated struct ArtworkByteLimit {
    static let maximum = 50 * 1_024 * 1_024
    private(set) var received = 0

    init(expected: Int64) throws {
        guard expected <= Int64(Self.maximum) else { throw URLError(.dataLengthExceedsMaximum) }
    }

    mutating func accept(_ count: Int) throws {
        guard count >= 0, count <= Self.maximum - received else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        received += count
    }

    static func validate(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
            throw URLError(.zeroByteResource)
        }
        guard size <= maximum else { throw URLError(.dataLengthExceedsMaximum) }
    }
}

nonisolated func artworkFailure(_ error: Error) -> String {
    switch (error as? URLError)?.code {
    case .dataLengthExceedsMaximum: "size limit"
    case .timedOut: "timeout"
    case .badServerResponse: "HTTP response"
    case .zeroByteResource: "empty file"
    default: "unavailable"
    }
}

// 每次下载独占一个串行代理队列。只有取消处理器需要跨线程访问任务。
nonisolated final class ArtworkDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: FileHandle
    private let completion: CheckedContinuation<Void, Error>
    private var limit: ArtworkByteLimit?
    private var failure: Error?

    private init(file: FileHandle, completion: CheckedContinuation<Void, Error>) {
        self.file = file
        self.completion = completion
    }

    // 调用方负责在所有退出路径删除临时源文件。
    static func download(
        _ url: URL, to destination: URL,
        configuration: URLSessionConfiguration = .ephemeral
    ) async throws {
        try Task.checkCancellation()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw URLError(.cannotCreateFile)
        }
        let file = try FileHandle(forWritingTo: destination)
        let current = Mutex<URLSessionDataTask?>(nil)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let delegate = ArtworkDownload(file: file, completion: continuation)
                    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
                    let task = session.dataTask(with: URLRequest(url: url, timeoutInterval: 20))
                    current.withLock { $0 = task }
                    if Task.isCancelled { task.cancel() } else { task.resume() }
                }
            } onCancel: {
                current.withLock { $0 }?.cancel()
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
        try ArtworkByteLimit.validate(destination)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard limit == nil, let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            failure = URLError(.badServerResponse)
            completionHandler(.cancel)
            return
        }
        do {
            limit = try ArtworkByteLimit(expected: response.expectedContentLength)
        } catch {
            failure = error
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard limit != nil else { throw URLError(.badServerResponse) }
            try limit?.accept(data.count)
            try file.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        // 保留主动拒收的原因，避免被 URLSession 随后的 cancelled 覆盖。
        var result = failure ?? error
        do {
            try file.close()
        } catch {
            if result == nil { result = error }
        }
        if let result {
            completion.resume(throwing: result)
        } else {
            completion.resume()
        }
    }
}
