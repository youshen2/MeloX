import CoreFoundation
import Foundation
import UniformTypeIdentifiers

nonisolated struct LocalLyricsDocument: Codable {
    enum Format: String, Codable, CaseIterable {
        case ttml, lrc, txt
    }

    let format: Format?
    let text: String

    static var contentTypes: [UTType] {
        Format.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }
    }

    init(contentsOf url: URL) throws {
        guard let format = Format(rawValue: url.pathExtension.lowercased()) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let maximumSize = 4 * 1024 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumSize + 1) ?? Data()
        guard data.count <= maximumSize else { throw CocoaError(.fileReadTooLarge) }

        let hasUTF16BOM = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        guard let text = String(data: data, encoding: hasUTF16BOM ? .utf16 : .utf8)
                ?? String(data: data, encoding: gb18030) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        self.format = format
        self.text = text
    }

    init(embedded: String) {
        format = nil
        text = embedded
    }

    @MainActor
    func resolve() throws -> ResolvedLyrics {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        guard !content.isEmpty else { throw LyricSourceError.noLyrics }
        let isTTML = format == .ttml || (format == nil && content.hasPrefix("<"))
        let lines = isTTML ? TTMLLyricParser.parse(content) : LyricParser.parse(yrc: "", lrc: LocalLibraryLRC.applyingOffset(to: content))
        if !lines.isEmpty {
            return ResolvedLyrics(source: .local, quality: .localSynchronized, lines: lines, isPureMusic: false)
        }
        let plainText = LocalLibraryLRC.plainText(content)
        guard !isTTML, !plainText.isEmpty else { throw LyricSourceError.noLyrics }
        return ResolvedLyrics(source: .local, quality: .fallback, lines: [], isPureMusic: false, plainText: plainText)
    }
}
