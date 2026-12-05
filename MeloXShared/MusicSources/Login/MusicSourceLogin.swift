import Foundation

enum MusicSourceLoginMethod: String, Identifiable {
    case appQR = "appQrLogin"
    case qr = "startQrLogin"
    case web = "webLogin"
    case wechat = "wechatWebLogin"

    var id: Self { self }
}

extension MusicSourcePackage {
    var loginMethods: [MusicSourceLoginMethod] {
        guard manifest.capabilities.contains("feature.invoke"), manifest.permissions.storage == true,
              let actions = manifest.features?["login"] else { return [] }
        let effects = manifest.permissions.effects ?? []
        var methods: [MusicSourceLoginMethod] = []
        if actions.contains("appQrLogin"), manifest.permissions.nativeSdks?.contains("qqmusic.qrLogin") == true,
           effects.contains("sdk.call"), manifest.providerId == "qqmusic", MusicSourceLibrary.shared.builtInDigests.contains(digest) {
            methods.append(.appQR)
        } else if ["startQrLogin", "pollQrLogin", "cancelQrLogin"].allSatisfy(actions.contains) {
            methods.append(.qr)
        }
        if effects.contains("web.auth") {
            methods += [.web, .wechat].filter { actions.contains($0.rawValue) }
        }
        return methods
    }
}

/// A challenge can update its private working storage. Only a verified account transition is published.
@MainActor
final class MusicSourceLogin {
    let package: MusicSourcePackage
    private let revision: UUID?
    private var session: MusicSourceConfiguration.Session
    private let operation: MusicSourceOperation

    init(package: MusicSourcePackage) async throws {
        self.package = package
        revision = try MusicSourceLibrary.shared.revision(for: package)
        session = try MusicSourceConfiguration.session(for: package)
        operation = try await MusicSourceOperation(package: package)
    }

    func checkRevision() throws {
        try Task.checkCancellation()
        guard try MusicSourceLibrary.shared.revision(for: package) == revision else { throw CancellationError() }
    }

    func signedIn() async throws -> Bool {
        guard package.manifest.features?["login"]?.contains("sessionState") == true else { return session.authenticated }
        let value = try await call("sessionState", readOnly: true) as? [String: Any]
        return try Self.boolean(value?["authenticated"])
    }

    func signOut() async throws {
        if package.manifest.features?["login"]?.contains("logout") == true {
            let response = try await call("logout")
            guard try Self.boolean(response) else { throw MusicSourceError("INVALID_RESPONSE") }
        } else {
            clearLocalSession()
        }
        try commit(authenticated: false)
    }

    func signIn(_ method: MusicSourceLoginMethod, presentQR: (URL, Bool) throws -> Void,
                effect: @escaping MusicSourceOperation.EffectHandler) async throws {
        guard package.loginMethods.contains(method) else { throw MusicSourceError("UNSUPPORTED") }
        let response = try await call(method.rawValue, effect: effect)
        if method == .qr {
            guard let challenge = response as? [String: Any], let ticket = challenge["ticket"] as? String,
                  !ticket.isEmpty, ticket.utf8.count <= 4096 else { throw MusicSourceError("INVALID_RESPONSE") }
            do {
                guard let raw = challenge["url"] as? String, let url = URL(string: raw), package.manifest.allows(url) else {
                    throw MusicSourceError("PERMISSION_DENIED")
                }
                try presentQR(url, false)
                let deadline = ContinuousClock.now + .seconds(120)
                while ContinuousClock.now < deadline {
                    try await Task.sleep(for: .seconds(2))
                    guard let poll = try await call("pollQrLogin", ["ticket": ticket]) as? [String: Any] else {
                        throw MusicSourceError("INVALID_RESPONSE")
                    }
                    let authenticated = try Self.boolean(poll["authenticated"])
                    switch (poll["state"] as? String, authenticated) {
                    case ("authenticated", true): try commit(authenticated: true); return
                    case ("pending", false): continue
                    case ("scanned", false): try presentQR(url, true)
                    case ("expired", false): throw MusicSourceError("AUTH_EXPIRED")
                    default: throw MusicSourceError("INVALID_RESPONSE")
                    }
                }
                throw MusicSourceError("TIMEOUT")
            } catch {
                // Cancel in a fresh task so dismissing the sheet can still revoke this ticket.
                Task { _ = try? await self.call("cancelQrLogin", ["ticket": ticket]) }
                throw error
            }
        }
        guard let result = response as? [String: Any], try Self.boolean(result["authenticated"]) else {
            throw MusicSourceError("AUTH_REQUIRED")
        }
        try commit(authenticated: true)
    }

    private func call(_ action: String, _ inputs: [String: Any] = [:], readOnly: Bool = false,
                      effect: MusicSourceOperation.EffectHandler? = nil) async throws -> Any {
        try checkRevision()
        let reply = try await operation.execute("feature.invoke", parameters: [
            "feature": "login", "action": action, "parameters": inputs
        ], storage: session.storage, readOnly: readOnly, validate: checkRevision, effect: effect)
        try checkRevision()
        if !readOnly, let replacement = reply["storage"] {
            guard let values = replacement as? [String: String], values.count <= 64,
                  try JSONEncoder().encode(values).count <= 65_536 else { throw MusicSourceError("INVALID_RESPONSE") }
            session.storage = values
        } else if action == "logout" {
            clearLocalSession()
        }
        return reply["result"] ?? reply
    }

    private func clearLocalSession() {
        let keys = package.manifest.sessionKeys ?? Array(session.storage.keys)
        for key in keys { session.storage[key] = "" }
    }

    private func commit(authenticated: Bool) throws {
        try checkRevision()
        session.authenticated = authenticated
        try MusicSourceLibrary.shared.saveSession(session, for: package, revision: revision)
    }

    private static func boolean(_ value: Any?) throws -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        return number.boolValue
    }
}
