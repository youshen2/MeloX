//
//  Created by Dimitrios Chatzieleftheriou on 26/05/2020.
//  Copyright © 2020 Decimal. All rights reserved.
//

import Foundation

/// Receives a single HTTP body's ordered chunks on the serial network delegate queue.
public protocol AudioStreamRecorder: AnyObject {
    func append(_ data: Data)
    func finish()
}

final class NetworkSessionDelegate: NSObject, URLSessionDataDelegate {
    var makeRecorder: ((HTTPURLResponse) -> AudioStreamRecorder?)?
    private var recorders: [Int: AudioStreamRecorder] = [:]
    weak var taskProvider: StreamTaskProvider?

    func stream(for task: URLSessionTask) -> NetworkDataStream? {
        // URLSession can deliver queued callbacks after its owning client has
        // been released. The weak provider is expected to be nil in that case.
        taskProvider?.dataStream(for: task)
    }

    func urlSession(_: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive data: Data)
    {
        guard let stream = stream(for: dataTask) else {
            return
        }
        recorders[dataTask.taskIdentifier]?.append(data)
        stream.didReceive(data: data,
                          response: dataTask.response as? HTTPURLResponse)
    }

    func urlSession(_: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?)
    {
        if let recorder = recorders.removeValue(forKey: task.taskIdentifier), error == nil {
            recorder.finish()
        }
        guard let stream = stream(for: task) else {
            return
        }
        stream.didComplete(with: error, response: task.response as? HTTPURLResponse)
    }

    func urlSession(_: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void)
    {
        guard let stream = stream(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        if let http = response as? HTTPURLResponse, let makeRecorder {
            recorders[dataTask.taskIdentifier] = makeRecorder(http)
        }
        stream.didReceive(response: response as? HTTPURLResponse)
        completionHandler(.allow)
    }
}
