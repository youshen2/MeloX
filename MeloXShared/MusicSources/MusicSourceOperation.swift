import Foundation
import Security

private final class MusicSourceRedirectPolicy: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
struct MusicSourceOperation {
    let package: MusicSourcePackage
    private let runtime = MusicSourceRuntime()

    init(package: MusicSourcePackage) async throws {
        self.package = package
        try await runtime.start()
    }

    func run(_ method: String, parameters: [String: Any]) async throws -> [String: Any] {
        let settings = try MusicSourceConfiguration.read(package)
        var context: [String: Any] = ["apiVersion": package.manifest.apiVersion, "config": settings,
                                      "storage": [String: String](), "readOnlyStorage": true]
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration, delegate: MusicSourceRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var function = method
        var arguments: [Any] = [parameters]
        for _ in 0..<16 {
            try Task.checkCancellation()
            var random = [UInt8](repeating: 0, count: 256)
            guard SecRandomCopyBytes(kSecRandomDefault, 256, &random) == errSecSuccess else {
                throw MusicSourceError("PLUGIN")
            }
            context["secureRandomBase64"] = Data(random).base64EncodedString()
            let result = try await runtime.evaluate(script: package.script, method: function, arguments: arguments + [context])
            if let error = result["error"] as? String { throw MusicSourceError(error) }
            if let request = result["request"] as? [String: Any] {
                let response = try await fetch(request, manifest: package.manifest, session: session)
                arguments = [method, response, result["state"] ?? NSNull()]
                function = "onResponse"
            } else {
                let value = result["result"] as? [String: Any] ?? result
                if let error = value["error"] as? String { throw MusicSourceError(error) }
                return value
            }
        }
        throw MusicSourceError("TOO_MANY_REQUESTS")
    }

    private func fetch(_ spec: [String: Any], manifest: MusicSourceManifest, session: URLSession) async throws -> [String: Any] {
        guard let raw = spec["url"] as? String, let url = URL(string: raw), manifest.allows(url) else {
            throw MusicSourceError("PERMISSION_DENIED")
        }
        guard spec["sdk"] == nil else { throw MusicSourceError("UNSUPPORTED") }
        var request = URLRequest(url: url)
        request.httpMethod = spec["method"] as? String ?? "GET"
        if let body = spec["body"] as? String {
            request.httpBody = spec["bodyEncoding"] as? String == "base64" ? Data(base64Encoded: body) : Data(body.utf8)
        }
        for (key, value) in spec["headers"] as? [String: String] ?? [:] where key.lowercased() != "host" {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, data.count <= 8_388_608 else {
                throw MusicSourceError("INVALID_RESPONSE")
            }
            var reply: [String: Any] = ["status": http.statusCode, "headers": http.allHeaderFields,
                                        "setCookies": [String](), "body": ""]
            if spec["responseEncoding"] as? String == "base64" { reply["bodyBase64"] = data.base64EncodedString() }
            else { reply["body"] = String(decoding: data, as: UTF8.self) }
            return reply
        } catch let error as URLError where error.code != .cancelled && spec["errorResponse"] as? Bool == true {
            return ["status": 0, "body": "", "error": error.code == .timedOut ? "TIMEOUT" : "NETWORK"]
        }
    }
}
