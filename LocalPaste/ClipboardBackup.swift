import Foundation

enum BackupError: LocalizedError {
    case invalid, unsupportedVersion, tooLarge, tooManyEntries, historyChanged
    var errorDescription: String? {
        switch self {
        case .invalid: return "备份已损坏或格式不正确，未导入任何内容。"
        case .unsupportedVersion: return "此备份来自更新的版本，请先更新拾贴。"
        case .tooLarge: return "备份超过 \(ClipboardBackup.maximumMB) MB，暂时无法处理。"
        case .tooManyEntries:
            let limit = ClipboardStoragePolicy.historyRange.upperBound.formatted(.number.locale(Locale(identifier: "en_US")))
            return "合并后普通历史将超过 \(limit) 条。请先将需要长期保留的本机记录加入收藏，再重试。"
        case .historyChanged: return "历史已更新，请确认新的导入预览。"
        }
    }
}

struct ClipboardBackup: Sendable {
    struct Category: Codable, Sendable {
        let id: UUID
        let name: String
        let createdAt: Date
    }
    struct Entry: Codable, Sendable {
        let id: UUID
        let createdAt: Date
        let sourceBundleIdentifier: String
        let sourceName: String
        let title: String
        let contentTypeRaw: String
        let isFavorite: Bool
        let payloadData: Data
        let categoryIDs: [UUID]
    }

    let createdAt: Date
    let categories: [Category]
    let entries: [Entry]
    private(set) var isValidated = false

    static let fileExtension = "clipmori"
    static let maximumMB = 256
    static let maximumBytes = maximumMB * 1_024 * 1_024

    /// Only the v1 file carries the checksum. A snapshot holds the original bytes.
    private struct FileEntry: Codable {
        let value: Entry
        let checksum: String

        private enum CodingKeys: String, CodingKey { case payloadSHA256 }

        init(_ value: Entry) {
            self.value = value
            checksum = ContentDigest.sha256(value.payloadData)
        }

        init(from decoder: Decoder) throws {
            value = try Entry(from: decoder)
            checksum = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .payloadSHA256)
        }

        func encode(to encoder: Encoder) throws {
            try value.encode(to: encoder)
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(checksum, forKey: .payloadSHA256)
        }
    }

    private struct Document: Codable {
        static let identifier = "com.clipmori.backup"
        static let currentVersion = 1
        let format: String
        let version: Int
        let createdAt: Date
        let categories: [Category]
        let entries: [FileEntry]
    }

    init(categories: [Category], entries: [Entry], createdAt: Date = .now) {
        self.createdAt = createdAt
        self.categories = categories
        self.entries = entries
    }

    func encoded() throws -> Data {
        try validateContents()
        let document = Document(format: Document.identifier, version: Document.currentVersion,
            createdAt: createdAt, categories: categories, entries: entries.map(FileEntry.init))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(document)
        guard data.count <= Self.maximumBytes else { throw BackupError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> ClipboardBackup {
        guard data.count <= maximumBytes else { throw BackupError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let document: Document
        do { document = try decoder.decode(Document.self, from: data) }
        catch { throw BackupError.invalid }
        guard document.format == Document.identifier else { throw BackupError.invalid }
        guard document.version == Document.currentVersion else { throw BackupError.unsupportedVersion }
        var archive = ClipboardBackup(categories: document.categories, entries: document.entries.map(\.value),
            createdAt: document.createdAt)
        try archive.validateContents { document.entries[$0].checksum }
        archive.isValidated = true
        return archive
    }

    static func read(from url: URL) throws -> ClipboardBackup {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(1_024 * 1_024, maximumBytes - data.count + 1)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= maximumBytes else { throw BackupError.tooLarge }
        }
        return try decode(data)
    }

    func write(to url: URL) throws {
        try PrivateFile.write(encoded(), to: url)
    }

    private func validateContents(checksumAt: ((Int) -> String)? = nil) throws {
        guard validDate(createdAt), entries.count <= 50_000, categories.count <= 5_000,
              Set(entries.map(\.id)).count == entries.count,
              Set(categories.map(\.id)).count == categories.count else { throw BackupError.invalid }
        let categoryIDs = Set(categories.map(\.id))
        var bytes = 0
        for category in categories {
            bytes += category.name.utf8.count
            guard bytes <= Self.maximumBytes else { throw BackupError.tooLarge }
            guard validDate(category.createdAt), !category.name.isEmpty,
                  category.name == category.name.trimmingCharacters(in: .whitespacesAndNewlines) else { throw BackupError.invalid }
        }
        // Older stores accepted long names and file titles. Preserve them without truncation;
        // the complete archive size limit still bounds metadata and payloads together.
        for (index, entry) in entries.enumerated() {
            bytes += entry.payloadData.count + entry.title.utf8.count
            guard bytes <= Self.maximumBytes else { throw BackupError.tooLarge }
            if let checksumAt, ContentDigest.sha256(entry.payloadData) != checksumAt(index) { throw BackupError.invalid }
            guard validDate(entry.createdAt),
                  entry.sourceName.count <= 1_024, entry.sourceBundleIdentifier.count <= 1_024,
                  ClipboardContentType(rawValue: entry.contentTypeRaw) != nil,
                  Set(entry.categoryIDs).isSubset(of: categoryIDs),
                  Set(entry.categoryIDs).count == entry.categoryIDs.count,
                  let payload = try? JSONDecoder().decode(StoredPasteboardPayload.self, from: entry.payloadData),
                  payload.contentType == entry.contentTypeRaw, !payload.items.isEmpty,
                  payload.items.allSatisfy({ !$0.representations.isEmpty && $0.representations.allSatisfy({ !$0.uti.isEmpty && $0.uti.count <= 512 }) })
            else { throw BackupError.invalid }
        }
    }

    private func validDate(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite && date >= .distantPast && date <= .distantFuture
    }
}
