import Foundation
import WebKit

/// Each evaluation runs in a disposable worker with no DOM, host bindings, or network access.
@MainActor
final class MusicSourceRuntime: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var loading: CheckedContinuation<Void, Error>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            webView.loadHTMLString("""
                <!doctype html><meta http-equiv="Content-Security-Policy"
                content="default-src 'none'; worker-src blob:; connect-src 'none'; script-src 'none'">
                """, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(MusicSourceError("PLUGIN"))) }

    private func finish(_ result: Result<Void, Error>) {
        loading?.resume(with: result)
        loading = nil
    }

    func evaluate(script: String, method: String, arguments: [Any]) async throws -> [String: Any] {
        let runner = """
            self.onmessage = function(event) {
                try {
                    const value = sourcePlugin[event.data.method](...event.data.args);
                    self.postMessage(JSON.stringify(value));
                } catch (_) { self.postMessage('{"error":"PLUGIN"}'); }
            };
            """
        let output = try await webView.callAsyncJavaScript("""
            const url = URL.createObjectURL(new Blob([source, "\\n", runner], {type: 'text/javascript'}));
            const worker = new Worker(url);
            try {
                return await new Promise((resolve, reject) => {
                    const timer = setTimeout(() => reject(Error('TIMEOUT')), 4000);
                    worker.onmessage = event => { clearTimeout(timer); resolve(event.data); };
                    worker.onerror = () => { clearTimeout(timer); reject(Error('PLUGIN')); };
                    worker.postMessage({method, args});
                });
            } finally { worker.terminate(); URL.revokeObjectURL(url); }
            """, arguments: ["source": script, "runner": runner, "method": method, "args": arguments],
            in: nil, contentWorld: .defaultClient)
        guard let string = output as? String, string.utf8.count <= 4_194_304,
              let object = try JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any] else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        return object
    }
}
