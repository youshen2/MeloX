import SwiftUI

struct DesktopProjectLicensesView: View {
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label(
                        "ui.legal.pv_tool.noncommercial.title",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.headline)
                    .foregroundStyle(.orange)

                    Text("ui.legal.pv_tool.noncommercial.message")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                NavigationLink("ui.legal.pv_tool.view_license") {
                    DesktopLegalDocumentView(document: .pvTool)
                }
            } header: {
                Text("ui.legal.section.important")
            } footer: {
                Text("ui.legal.pv_tool.gpl_notice")
            }

            Section("ui.legal.section.licenses") {
                licenseLink(
                    title: "MeloX",
                    license: L10n.string("ui.legal.license.gnu_gpl_v3"),
                    document: .melox
                )
                licenseLink(
                    title: "YesPlayMusic",
                    license: L10n.string("ui.legal.license.mit"),
                    document: .yesPlayMusic
                )
                licenseLink(
                    title: L10n.string("ui.legal.netease_audio_fingerprint"),
                    license: L10n.string("ui.legal.license.mit"),
                    document: .neteaseAPI
                )
                licenseLink(
                    title: "PV Tool",
                    license: L10n.string("ui.legal.license.noncommercial"),
                    document: .pvTool
                )
                licenseLink(
                    title: "Source Han Serif CN",
                    license: L10n.string("ui.legal.license.sil_ofl"),
                    document: .sourceHanSerif
                )
                licenseLink(
                    title: "TagLibSwift / TagLib / utfcpp",
                    license: "MIT / LGPL 2.1 / BSL 1.0",
                    document: .tagLib
                )
                licenseLink(
                    title: "BeatNet",
                    license: L10n.string("ui.legal.license.cc_by"),
                    document: .beatNet
                )
            }

            Section {
                projectLink(
                    name: "jayfunc/BetterLyrics",
                    contribution: L10n.string("ui.legal.reference.better_lyrics"),
                    url: URL(string: "https://github.com/jayfunc/BetterLyrics")!
                )
                projectLink(
                    name: "WXRIW/Lyricify-Lyrics-Helper",
                    contribution: L10n.string("ui.legal.reference.lyricify"),
                    url: URL(string: "https://github.com/WXRIW/Lyricify-Lyrics-Helper")!
                )
                projectLink(
                    name: "qier222/YesPlayMusic",
                    contribution: L10n.string("ui.legal.reference.yesplaymusic"),
                    url: URL(string: "https://github.com/qier222/YesPlayMusic")!
                )
                projectLink(
                    name: "neteasecloudmusicapienhanced/api-enhanced",
                    contribution: L10n.string("ui.legal.reference.netease_api"),
                    url: URL(string: "https://github.com/neteasecloudmusicapienhanced/api-enhanced")!
                )
                projectLink(
                    name: "DanteAlighieri13210914/pv-tool",
                    contribution: L10n.string("ui.legal.reference.pv_tool"),
                    url: URL(string: "https://github.com/DanteAlighieri13210914/pv-tool")!
                )
                projectLink(
                    name: "mjhydri/BeatNet",
                    contribution: L10n.string("ui.legal.reference.beatnet"),
                    url: URL(string: "https://github.com/mjhydri/BeatNet")!
                )
            } header: {
                Text("ui.legal.section.references")
            } footer: {
                Text("ui.legal.references.footer")
            }

            Section("ui.legal.section.disclaimer") {
                Text("ui.legal.unofficial_disclaimer")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("ui.legal.projects_licenses.title")
    }

    private func licenseLink(
        title: String,
        license: String,
        document: DesktopLegalDocument
    ) -> some View {
        NavigationLink {
            DesktopLegalDocumentView(document: document)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(license)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func projectLink(
        name: String,
        contribution: String,
        url: URL
    ) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .foregroundStyle(.primary)
                    Text(contribution)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
    }
}

enum DesktopLegalDocument: String, Identifiable {
    case melox
    case yesPlayMusic
    case neteaseAPI
    case pvTool
    case sourceHanSerif
    case beatNet
    case tagLib

    var id: String { rawValue }

    var title: String {
        switch self {
        case .melox: L10n.string("ui.legal.document.melox.title")
        case .yesPlayMusic: L10n.string("ui.legal.document.yesplaymusic.title")
        case .neteaseAPI: L10n.string("ui.legal.document.netease_api.title")
        case .pvTool: L10n.string("ui.legal.document.pv_tool.title")
        case .sourceHanSerif: L10n.string("ui.legal.document.source_han_serif.title")
        case .tagLib: "TagLibSwift / TagLib / utfcpp"
        case .beatNet: L10n.string("ui.legal.document.beatnet.title")
        }
    }

    var text: String {
        switch self {
        case .melox:
            L10n.string("ui.legal.document.melox.fallback")
        case .yesPlayMusic:
            L10n.string("ui.legal.document.yesplaymusic.fallback")
        case .neteaseAPI:
            Self.neteaseAPIText
        case .pvTool:
            Self.pvToolText
        case .sourceHanSerif:
            Self.bundledText(
                named: "SourceHanSerif-LICENSE",
                extension: "txt",
                subdirectories: ["Fonts", "Resources/Fonts"]
            )
                ?? L10n.string("ui.legal.document.source_han_serif.fallback")
        case .tagLib:
            Self.bundledText(named: "TagLibSwift-LICENSE", extension: "txt", subdirectories: ["Resources"]) ?? title
        case .beatNet:
            Self.bundledText(
                named: "BeatNet-NOTICE",
                extension: "md",
                subdirectories: ["Models/BeatNet", "Resources/Models/BeatNet"]
            )
                ?? L10n.string("ui.legal.document.beatnet.fallback")
        }
    }

    var sourceURL: URL? {
        switch self {
        case .melox:
            URL(string: "https://github.com/youshen2/MeloX/blob/master/LICENSE")
        case .yesPlayMusic:
            URL(string: "https://github.com/qier222/YesPlayMusic/blob/main/LICENSE")
        case .neteaseAPI:
            URL(string: "https://github.com/neteasecloudmusicapienhanced/api-enhanced")
        case .pvTool:
            URL(string: "https://github.com/DanteAlighieri13210914/pv-tool")
        case .sourceHanSerif:
            URL(string: "https://openfontlicense.org/open-font-license-official-text/")
        case .tagLib:
            URL(string: "https://github.com/jeonghi/TagLibSwift")
        case .beatNet:
            URL(string: "https://github.com/mjhydri/BeatNet")
        }
    }

    private static var pvToolText: String {
        let documents = [
            (L10n.string("ui.legal.document.pv_tool.noncommercial_heading"), "PVTool-LICENSE", "txt"),
            (L10n.string("ui.legal.document.notice_heading"), "PVTool-NOTICE", "txt"),
            (L10n.string("ui.legal.document.commercial_heading"), "PVTool-COMMERCIAL", "md"),
        ]

        let contents = documents.compactMap { title, name, fileExtension in
            bundledText(
                named: name,
                extension: fileExtension,
                subdirectories: ["PVTool", "Resources/PVTool"]
            ).map {
                "\(title)\n\n\($0)"
            }
        }
        guard !contents.isEmpty else {
            return L10n.string("ui.legal.document.pv_tool.fallback")
        }
        return contents.joined(separator: "\n\n──────────\n\n")
    }

    private static var neteaseAPIText: String {
        let documents = [
            (
                L10n.string("ui.legal.document.audio_fingerprint_notice_heading"),
                "NeteaseAudioFingerprint-NOTICE",
                "txt"
            ),
            (
                L10n.string("ui.legal.license.mit"),
                "NeteaseAPI-LICENSE",
                "txt"
            ),
        ]

        let contents = documents.compactMap { title, name, fileExtension in
            bundledText(
                named: name,
                extension: fileExtension,
                subdirectories: [
                    "AudioFingerprint",
                    "Resources/AudioFingerprint",
                ]
            ).map {
                "\(title)\n\n\($0)"
            }
        }
        guard !contents.isEmpty else {
            return L10n.string("ui.legal.document.netease_api.fallback")
        }
        return contents.joined(separator: "\n\n──────────\n\n")
    }

    private static func bundledText(
        named name: String,
        extension fileExtension: String,
        subdirectories: [String] = []
    ) -> String? {
        let candidateURLs = [
            Bundle.main.url(
                forResource: name,
                withExtension: fileExtension
            ),
        ] + subdirectories.map { subdirectory in
            Bundle.main.url(
                forResource: name,
                withExtension: fileExtension,
                subdirectory: subdirectory
            )
        }

        guard let url = candidateURLs.compactMap({ $0 }).first else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

struct DesktopLegalDocumentView: View {
    let document: DesktopLegalDocument

    var body: some View {
        ScrollView {
            Text(document.text)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(24)
        }
        .navigationTitle(document.title)
        .toolbar {
            if let sourceURL = document.sourceURL {
                ToolbarItem(placement: .primaryAction) {
                    Link(destination: sourceURL) {
                        Label("ui.legal.view_source", systemImage: "arrow.up.right")
                    }
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        DesktopProjectLicensesView()
    }
    .frame(width: 680, height: 680)
}
