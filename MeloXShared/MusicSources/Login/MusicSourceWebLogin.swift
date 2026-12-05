import SwiftUI
import WebKit

/// Cookies for this interactive login live in a fresh WebKit store. Only the requested names and hosts can leave it.
@MainActor
@Observable
final class MusicSourceWebLogin: NSObject, WKNavigationDelegate {
    let browser: WKWebView
    private let startURL: URL
    private let hosts: [String]
    private let names: Set<String>
    private let allowEmpty: Bool
    private var completion: CheckedContinuation<[String: Any], Error>?
    private(set) var currentHost: String
    var message: String?

    init(parameters: [String: Any], manifest: MusicSourceManifest) throws {
        guard let raw = parameters["url"] as? String, let url = URL(string: raw), manifest.allows(url),
              let hosts = parameters["cookieHosts"] as? [String], !hosts.isEmpty,
              hosts.allSatisfy({ host in
                  guard let site = URL(string: "https://" + host), site.host == host, !host.contains("*") else { return false }
                  return manifest.allows(site)
              }),
              let names = parameters["cookieNames"] as? [String], !names.isEmpty else {
            throw MusicSourceError("PERMISSION_DENIED")
        }
        startURL = url
        self.hosts = hosts.map { $0.lowercased() }
        self.names = Set(names)
        allowEmpty = parameters["allowEmptyCookies"] as? Bool == true
        currentHost = url.host ?? ""
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        browser = WKWebView(frame: .zero, configuration: config)
        super.init()
        browser.navigationDelegate = self
    }

    func wait() async throws -> [String: Any] {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation {
                completion = $0
                browser.load(URLRequest(url: startURL))
            }
        } onCancel: { Task { @MainActor in self.finish(.failure(CancellationError())) } }
    }

    func confirm() async {
        let all = await browser.configuration.websiteDataStore.httpCookieStore.allCookies()
        var selected: [String: String] = [:]
        for cookie in all where names.contains(cookie.name) {
            let domain = cookie.domain.lowercased()
            guard hosts.contains(where: { host in
                domain.hasPrefix(".") ? (host == String(domain.dropFirst()) || host.hasSuffix(domain)) : host == domain
            }), !cookie.value.isEmpty, cookie.path == "/" else { continue }
            if let existing = selected[cookie.name], existing != cookie.value {
                finish(.failure(MusicSourceError("INVALID_RESPONSE")))
                return
            }
            selected[cookie.name] = cookie.value
        }
        guard allowEmpty || !selected.isEmpty else { message = L10n.string("ui.sources.login.web_pending"); return }
        let header = selected.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: "; ")
        guard header.utf8.count <= 16_384 else { finish(.failure(MusicSourceError("INVALID_RESPONSE"))); return }
        finish(.success(["closed": true, "cookie": header, "cookies": selected]))
    }

    private func finish(_ result: Result<[String: Any], Error>) {
        browser.stopLoading()
        completion?.resume(with: result)
        completion = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return .cancel }
        if action.targetFrame == nil { webView.load(action.request); return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        currentHost = webView.url?.host ?? ""
        message = nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(MusicSourceError("UNAVAILABLE")))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { finish(.failure(error)) }
    }
}

#if os(macOS)
struct MusicSourceLoginBrowser: NSViewRepresentable {
    let browser: WKWebView
    func makeNSView(context: Context) -> WKWebView { browser }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
struct MusicSourceLoginBrowser: UIViewRepresentable {
    let browser: WKWebView
    func makeUIView(context: Context) -> WKWebView { browser }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
