import CoreImage.CIFilterBuiltins
import SwiftUI

struct NeteaseQRSignInView: View {
    let onSignIn: (String) async -> Void
    @State private var image: CGImage?
    @State private var scanned = false
    @State private var message: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 16) {
            if let message {
                Text(verbatim: message)
                    .multilineTextAlignment(.center)
                Button("ui.netease.login.new_qr") { attempt += 1 }
            } else if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 224, maxHeight: 224)
                    .padding(16).background(.white)
                    .accessibilityLabel(Text("ui.netease.login.qr"))
                Text(scanned ? "ui.netease.login.scanned" : "ui.netease.login.scan")
                    .multilineTextAlignment(.center)
            } else {
                ProgressView("ui.watch.qr.generating")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) { await run() }
    }

    private func run() async {
        image = nil
        message = nil
        scanned = false
        let session = NeteaseLoginSession()
        do {
            let qr = try await session.makeQR()
            try Task.checkCancellation()
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(qr.url.absoluteString.utf8)
            guard let output = filter.outputImage,
                  let bitmap = CIContext().createCGImage(output, from: output.extent) else { throw URLError(.cannotDecodeContentData) }
            image = bitmap
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(1))
                let status = try await session.poll(qr)
                try Task.checkCancellation()
                switch status {
                case .waiting: continue
                case .scanned: scanned = true
                case .expired: message = L10n.string("ui.netease.login.expired"); return
                case .signedIn(let cookie): await onSignIn(cookie); return
                }
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}
