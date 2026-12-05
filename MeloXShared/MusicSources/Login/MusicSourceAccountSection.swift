import SwiftUI

struct MusicSourceAccountSection: View {
    let package: MusicSourcePackage
    @State private var signedIn: Bool?
    @State private var method: MusicSourceLoginMethod?
    @State private var signingOut = false
    @State private var message: String?

    var body: some View {
        Section("ui.sources.login.account") {
            if MusicSourceLibrary.shared.disabled.contains(package.id) {
                Text("ui.sources.login.disabled").foregroundStyle(.secondary)
            } else {
                if let signedIn {
                    LabeledContent("ui.sources.login.status") {
                        Text(signedIn ? "ui.sources.login.signed_in" : "ui.sources.login.signed_out")
                    }
                }
                if signedIn == true {
                    Button("ui.settings.account.logout", role: .destructive) {
                        signingOut = true
                        Task {
                            defer { signingOut = false }
                            do {
                                try await MusicSourceLogin(package: package).signOut()
                                signedIn = false
                                message = nil
                            } catch { message = error.localizedDescription }
                        }
                    }
                    .disabled(signingOut)
                } else {
                    ForEach(package.loginMethods) { item in
                        Button(item.title) { method = item }
                    }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
        }
        .task(id: try? MusicSourceLibrary.shared.revision(for: package)) {
            guard !MusicSourceLibrary.shared.disabled.contains(package.id) else { return }
            do {
                signedIn = try await MusicSourceLogin(package: package).signedIn()
                message = nil
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
        .sheet(item: $method) { selected in
            MusicSourceSignInView(package: package, method: selected) {
                signedIn = true
                message = nil
                method = nil
            }
        }
    }
}

private extension MusicSourceLoginMethod {
    var title: LocalizedStringKey {
        switch self {
        case .appQR, .qr: "ui.sources.login.qr"
        case .web: "ui.sources.login.web"
        case .wechat: "ui.sources.login.wechat"
        }
    }
}

private struct MusicSourceSignInView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let package: MusicSourcePackage
    let method: MusicSourceLoginMethod
    let signedIn: () -> Void
    @State private var image: CGImage?
    @State private var scanned = false
    @State private var web: MusicSourceWebLogin?
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            VStack {
                if let errorMessage {
                    ContentUnavailableView {
                        Label("ui.sources.login.failed", systemImage: "exclamationmark.circle")
                    } description: { Text(errorMessage) } actions: {
                        Button("ui.sources.login.retry") { attempt += 1 }
                    }
                } else if let web {
                    Text(verbatim: web.currentHost).font(.caption)
                    MusicSourceLoginBrowser(browser: web.browser)
                    if let message = web.message { Text(message).font(.callout) }
                } else if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 230, maxHeight: 230).padding(20).background(.white)
                        .accessibilityLabel(Text("ui.sources.login.qr"))
                    Text(scanned ? "ui.sources.login.confirm" : method == .appQR ? "ui.sources.login.scan_qq" : "ui.sources.login.scan")
                        .multilineTextAlignment(.center).padding()
                } else {
                    ProgressView("ui.sources.login.connecting")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(package.manifest.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ui.common.cancel") { dismiss() } }
                if let web {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("ui.common.done") { Task { await web.confirm() } }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
        .task(id: attempt) { await authorize() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dismiss() }
        }
    }

    private func authorize() async {
        errorMessage = nil
        image = nil
        scanned = false
        do {
            let login = try await MusicSourceLogin(package: package)
            try await login.signIn(method) { url, confirmed in
                if image == nil { image = try MusicSourceQRCode.render(url) }
                scanned = confirmed
            } effect: { type, input in
                try login.checkRevision()
                switch (method, type) {
                case (.appQR, "sdk.call"):
                    guard input["name"] as? String == "qqmusic.qrLogin", let args = input["arguments"] as? [String: Any],
                          let id = args["qrcodeId"] as? String, let encoded = args["imageBase64"] as? String else {
                        throw MusicSourceError("PERMISSION_DENIED")
                    }
                    let qr = try MusicSourceQRCode.verifiedQQImage(encoded)
                    return try await QQMusicAuthorization.authorize(id: id) {
                        try login.checkRevision()
                        image = qr
                    } scanned: { scanned = true }
                case (.web, "web.auth"), (.wechat, "web.auth"):
                    let page = try MusicSourceWebLogin(parameters: input, manifest: package.manifest)
                    web = page
                    defer { web = nil }
                    return try await page.wait()
                default: throw MusicSourceError("PERMISSION_DENIED")
                }
            }
            signedIn()
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}
