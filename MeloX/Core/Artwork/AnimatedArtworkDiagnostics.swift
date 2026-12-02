#if os(iOS)
import Foundation

@available(iOS 26.0, *)
actor AnimatedArtworkDiagnostics {
    static let shared = AnimatedArtworkDiagnostics()
    private var entries: [String] = []

    func record(_ message: String) {
        entries.append("\(Date().ISO8601Format()) \(message)")
        if entries.count > 200 {
            entries.removeFirst(entries.count - 200)
        }
    }

    func export() throws -> URL {
        let directory = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ArtworkDiagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("MeloX-Artwork-Diagnostics.txt")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let report = [
            "MeloX artwork diagnostics",
            "App: \(version) (\(build))",
            "System: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Low power mode: \(ProcessInfo.processInfo.isLowPowerModeEnabled)",
            "Encoding: 3x4-1440x1920-h264-v2",
            "Events from the current app session (up to 200):",
        ] + entries
        try report.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    nonisolated static func failure(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) (\(error.code))"
    }
}
#endif
