import SwiftUI
import WebKit

/// SMS stays in NetEase's own URS control, including its verification challenges and one-time code.
@MainActor
@Observable
final class NeteaseWebSignIn: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let browser: WKWebView
    private let sms: Bool
    private(set) var ready = false
    private var confirmedAt: Date?
    private(set) var failure: String?

    init(sms: Bool) {
        self.sms = sms
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        if sms {
            configuration.userContentController.addUserScript(.init(source: Self.smsScript, injectionTime: .atDocumentEnd,
                                                                    forMainFrameOnly: true))
        }
        browser = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        browser.navigationDelegate = self
    }

    func signIn() async throws -> String {
        let controller = browser.configuration.userContentController
        if sms { controller.add(self, name: "neteaseSignIn") }
        defer {
            controller.removeScriptMessageHandler(forName: "neteaseSignIn")
            browser.stopLoading()
        }
        let url = sms ? NeteaseLoginSession.origin : URL(string: "https://music.163.com/#/login")!
        browser.load(URLRequest(url: url))
        let verifier = NeteaseLoginSession()
        let start = Date.now
        while !Task.isCancelled {
            if let failure { throw NeteaseLoginSession.LoginError.service(failure) }
            if !ready, Date.now.timeIntervalSince(start) > 35 { throw URLError(.timedOut) }
            if !sms || confirmedAt != nil {
                let cookies = await browser.configuration.websiteDataStore.httpCookieStore.allCookies()
                if let candidate = NeteaseLoginSession.cookieHeader(from: cookies) {
                    let cookie = try await verifier.verifiedCookie(candidate)
                    try Task.checkCancellation()
                    return cookie
                }
                if let confirmedAt, Date.now.timeIntervalSince(confirmedAt) > 5 {
                    throw NeteaseLoginSession.LoginError.noSession
                }
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw CancellationError()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !sms { ready = true }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { failure = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = L10n.string("ui.netease.login.use_web")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard sms, message.frameInfo.isMainFrame, origin.protocol == "https", origin.host == "music.163.com" else { return }
        switch message.body as? String {
        case "ready": ready = true
        case "confirmed": confirmedAt = .now
        case "closed": failure = L10n.string("ui.netease.login.closed")
        case "unavailable": failure = L10n.string("ui.netease.login.use_web")
        default: break
        }
    }

    // The main site's bootstrap discovers the current CtWebLogin bundle. Use its public entry point and
    // let URS own the phone, OTP and any additional challenges. No versioned asset or field selector is needed.
    private static let smsScript = """
    (() => {
        if (location.origin !== 'https://music.163.com') return;
        const notify = state => window.webkit.messageHandlers.neteaseSignIn.postMessage(state);
        const deadline = Date.now() + 25000;
        async function present() {
            if (!window.CtWebLogin?.LoginModal) {
                if (Date.now() < deadline) setTimeout(present, 150);
                else notify('unavailable');
                return;
            }
            try {
                const config = await fetch('/api/w/user/login/type/switch?bizType=', { credentials: 'same-origin' });
                const availability = await config.json();
                if (availability.code !== 200 || !availability.data?.allow) { notify('unavailable'); return; }
                let viewport = document.querySelector('meta[name=viewport]');
                if (!viewport) {
                    viewport = document.createElement('meta');
                    viewport.name = 'viewport';
                    document.head.appendChild(viewport);
                }
                viewport.content = 'width=540';
                // CtWebLogin mounts its dialog and security challenges in portals under body.
                // Hide the existing site chrome only, leaving new portal nodes interactive.
                for (const element of document.body.children) element.style.display = 'none';
                document.documentElement.style.minWidth = '0';
                document.body.style.cssText = 'min-width:0;margin:0;background:white';
                const host = document.createElement('main');
                document.body.appendChild(host);
                let completed = false;
                window.CtWebLogin.LoginModal({
                    parentNode: host, modalType: 'captchaLogin',
                    onSuccess: () => { completed = true; notify('confirmed'); }
                });
                notify('ready');
                const checkClosed = setInterval(() => {
                    if (completed) clearInterval(checkClosed);
                    else if (window.CtWebLogin.getIsVisible?.() === false) {
                        clearInterval(checkClosed);
                        notify('closed');
                    }
                }, 1000);
            } catch (_) { notify('unavailable'); }
        }
        present();
    })();
    """
}

#if os(macOS)
private struct NeteaseLoginBrowser: NSViewRepresentable {
    let browser: WKWebView
    func makeNSView(context: Context) -> WKWebView { browser }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
private struct NeteaseLoginBrowser: UIViewRepresentable {
    let browser: WKWebView
    func makeUIView(context: Context) -> WKWebView { browser }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif

struct NeteaseWebSignInView: View {
    let sms: Bool
    let onSignIn: (String) async -> Void
    @State private var page: NeteaseWebSignIn?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let page, failure == nil {
                NeteaseLoginBrowser(browser: page.browser)
                    .opacity(page.ready ? 1 : 0)
            }
            if let failure {
                VStack(spacing: 12) {
                    Text(verbatim: failure).multilineTextAlignment(.center)
                    Button("ui.netease.login.retry") { attempt += 1 }
                }.padding()
            } else if page?.ready != true {
                ProgressView("ui.netease.login.connecting")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) {
            let page = NeteaseWebSignIn(sms: sms)
            self.page = page
            failure = nil
            do {
                let cookie = try await page.signIn()
                try Task.checkCancellation()
                await onSignIn(cookie)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}
