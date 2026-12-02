import Foundation

struct StoredPasteboardRepresentation: Codable {
    let uti: String
    let data: Data?
    let stringValue: String?
    let filePath: String?

    var format: PasteboardFormat? { PasteboardFormat(rawValue: uti) }
}

struct StoredPasteboardItem: Codable {
    let representations: [StoredPasteboardRepresentation]
}

struct StoredPasteboardPayload: Codable {
    let items: [StoredPasteboardItem]
    let plainText: String
    let displayText: String
    let contentType: String
    let filePaths: [String]

    static func decode(_ data: Data) throws -> Self {
        try JSONDecoder().decode(Self.self, from: data)
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }
}

enum ClipboardContentType: String {
    case text
    case html
    case richText
    case image
    case fileReference
    case mixed

    var label: String {
        switch self {
        case .text: return "文本"
        case .html: return "网页"
        case .richText: return "富文本"
        case .image: return "图片"
        case .fileReference: return "文件"
        case .mixed: return "混合内容"
        }
    }

    var symbolName: String {
        switch self {
        case .text: return "doc.plaintext"
        case .html: return "doc.richtext"
        case .richText: return "textformat"
        case .image: return "photo"
        case .fileReference: return "doc"
        case .mixed: return "square.stack.3d.up"
        }
    }
}

/// Capture order is part of the format contract. Stored UTI strings remain open-ended.
enum PasteboardFormat: String, CaseIterable {
    case utf8 = "public.utf8-plain-text"
    case plain = "public.plain-text"
    case text = "public.text"
    case html = "public.html"
    case rtf = "public.rtf"
    case rtfd = "com.apple.flat-rtfd"
    case png = "public.png"
    case tiff = "public.tiff"
    case fileURL = "public.file-url"
    case url = "public.url"

    var contentType: ClipboardContentType {
        switch self {
        case .utf8, .plain, .text, .url: return .text
        case .html: return .html
        case .rtf, .rtfd: return .richText
        case .png, .tiff: return .image
        case .fileURL: return .fileReference
        }
    }

    static let plainTextFormats = allCases.filter { $0.contentType == .text }
}

extension StoredPasteboardPayload {
    var historyTitle: String {
        if !filePaths.isEmpty {
            let names = filePaths.prefix(2).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
            let suffix = filePaths.count > 2 ? " 等 \(filePaths.count) 个文件" : ""
            return String(names.prefix(80)) + (names.count > 80 ? "…" : "") + suffix
        }
        let firstLine = displayText
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? contentType
        let cleaned = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= 80 { return cleaned }
        return String(cleaned.prefix(80)) + "…"
    }
}
