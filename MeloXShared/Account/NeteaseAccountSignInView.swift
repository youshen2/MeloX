import SwiftUI
import WebKit

struct NeteaseAccountSignInView: View {
    @Environment(\.dismiss) private var dismiss
    let saveAccount: (String) async -> Void
    @State private var method = Method.qr
    @State private var website = false
    @State private var finishing = false
    @State private var acceptedTerms = false

    private enum Method { case qr, sms }

    var body: some View {
        VStack(spacing: 0) {
            if website {
                NeteaseWebSignInView(sms: false, onSignIn: finish)
            } else {
                Picker("ui.netease.login.method", selection: $method) {
                    Text("ui.netease.login.qr").tag(Method.qr)
                    Text("ui.netease.login.sms").tag(Method.sms)
                }
                .pickerStyle(.segmented)
                .padding()
                switch method {
                case .qr: NeteaseQRSignInView(onSignIn: finish)
                case .sms:
                    if acceptedTerms {
                        NeteaseWebSignInView(sms: true, onSignIn: finish)
                    } else {
                        VStack(spacing: 16) {
                            Text("ui.netease.login.terms")
                                .multilineTextAlignment(.center)
                            Button("ui.netease.login.agree") { acceptedTerms = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            Button(website ? "ui.netease.login.back" : "ui.netease.login.website") { website.toggle() }
                .padding()
        }
        .disabled(finishing)
        .overlay { if finishing { ProgressView() } }
        .navigationTitle("ui.account.login_netease")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("ui.common.cancel", role: .cancel) { dismiss() }
            }
        }
    }

    private func finish(_ cookie: String) async {
        guard !finishing, !Task.isCancelled else { return }
        finishing = true
        await saveAccount(cookie)
        dismiss()
    }
}

// Clear cookies left by versions which opened the login website in the default WebKit store.
@MainActor
enum NeteaseWebCookieStore {
    static func clear() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() {
            let host = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if host == "163.com" || host.hasSuffix(".163.com") { await store.deleteCookie(cookie) }
        }
    }
}
