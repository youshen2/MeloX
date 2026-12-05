import Foundation
import MQTTNIO
import NIOCore

/// QQ issues a one-time MQTT subscription for each QR. Broker redirects are path segments on the same TLS origin.
enum QQMusicAuthorization {
    private struct Authentication: MQTTAuthenticationHandler {
        nonisolated let authenticationMethod = "pass"
        nonisolated var initialAuthenticationData: Data? { nil }
        nonisolated func processAuthenticationData(_ data: Data?) throws -> Data? { throw URLError(.badServerResponse) }
    }

    static func authorize(id: String, ready: () throws -> Void, scanned: () -> Void) async throws -> [String: Any] {
        guard id.wholeMatch(of: #/[A-Za-z0-9_.-]{1,256}/#) != nil else { throw MusicSourceError("INVALID_RESPONSE") }
        let base = URL(string: "wss://mu.y.qq.com/ws/handshake")!
        let topic = "management.qrcode_login/" + id
        let clientID = String(Int64(Date.now.timeIntervalSince1970 * 1000)) + String(Int.random(in: 1000...9999))
        var url = base
        for _ in 0...3 {
            try Task.checkCancellation()
            var config = MQTTConfiguration(url: url, clientId: clientID, maximumPacketSize: 16_384,
                userProperties: ["tmeAppID": "qqmusic", "business": "management", "hashTag": id,
                                 "clientTag": "management.user", "userID": id], keepAliveInterval: .seconds(45),
                reconnectMode: .none, authenticationHandlerProvider: { Authentication() })
            config.webSockets?.headers = ["Origin": "https://y.qq.com", "Referer": "https://y.qq.com/"]
            let client = MQTTClient(configuration: config)
            defer { _ = client.disconnect() }
            let (events, sink) = AsyncThrowingStream<MQTTMessage, Error>.makeStream(bufferingPolicy: .bufferingOldest(8))
            let messages = client.whenMessage(forTopic: topic) { message in
                if case .dropped = sink.yield(message) { sink.finish(throwing: URLError(.badServerResponse)) }
            }
            let disconnects = client.whenDisconnected { _ in sink.finish(throwing: URLError(.networkConnectionLost)) }
            defer { messages.cancel(); disconnects.cancel(); sink.finish() }
            do { _ = try await client.connect() }
            catch MQTTConnectionError.server(let reason) {
                switch reason.code {
                case .serverMoved(let node?), .useAnotherServer(let node?):
                    guard node.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9.-]{0,251}:[0-9]{1,5}/#) != nil,
                          let port = node.split(separator: ":").last.flatMap({ UInt16($0) }), port > 0 else {
                        throw MusicSourceError("INVALID_RESPONSE")
                    }
                    url = base.appendingPathComponent(node)
                    continue
                default: throw MusicSourceError("UNAVAILABLE")
                }
            }
            try Task.checkCancellation()
            let subscription = try await client.subscribe(to: topic, userProperties: ["authorization": "tmelogin", "pubsub": "unicast"])
            guard subscription.result == .success(.atMostOnce) else { throw MusicSourceError("UNAVAILABLE") }
            try Task.checkCancellation()
            try ready()
            let timeout = Task {
                try await Task.sleep(for: .seconds(120))
                sink.finish(throwing: MusicSourceError("TIMEOUT"))
            }
            defer { timeout.cancel() }
            for try await message in events {
                try Task.checkCancellation()
                switch message.properties.userProperties.first(where: { $0.name == "type" })?.value {
                case "scanned": scanned()
                case "canceled": throw MusicSourceError("CANCELLED")
                case "timeout": throw MusicSourceError("TIMEOUT")
                case "loginFailed": throw MusicSourceError("UNAVAILABLE")
                case "cookies":
                    if let approval = try approval(from: message.payload.string, for: id) { return approval }
                default: continue
                }
            }
            throw CancellationError()
        }
        throw MusicSourceError("UNAVAILABLE")
    }

    private static func approval(from payload: String?, for id: String) throws -> [String: Any]? {
        guard let payload, let event = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        for key in ["qrcodeId", "qrcodeID", "qrCodeId", "qrCodeID"] where event[key] != nil {
            guard event[key] as? String == id else { return nil }
        }
        guard let cookies = event["cookies"] as? [String: [String: Any]],
              let uin = cookies["qqmusic_uin"]?["value"],
              let musicID = (uin as? String) ?? (uin as? NSNumber)?.stringValue,
              musicID.wholeMatch(of: #/[1-9][0-9]{0,19}/#) != nil,
              let token = cookies["qqmusic_key"]?["value"] as? String, (1...4096).contains(token.utf8.count),
              token.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        return ["qrcodeId": id, "musicId": musicID, "token": token]
    }
}
