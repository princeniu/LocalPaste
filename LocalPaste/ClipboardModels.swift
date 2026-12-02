import Foundation
import SwiftData

@Model
final class ClipboardEntry {
    var id: UUID
    var createdAt: Date
    var sourceBundleIdentifier: String
    var sourceName: String
    var title: String
    var contentTypeRaw: String
    var isFavorite: Bool
    @Attribute(.externalStorage) var payloadData: Data
    var categoryIDsData: Data

    init(
        id: UUID = UUID(),
        createdAt: Date = .now,
        sourceBundleIdentifier: String = "",
        sourceName: String = "未知应用",
        title: String,
        contentTypeRaw: String,
        isFavorite: Bool = false,
        payloadData: Data,
        categoryIDsData: Data = Data()
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.sourceName = sourceName
        self.title = title
        self.contentTypeRaw = contentTypeRaw
        self.isFavorite = isFavorite
        self.payloadData = payloadData
        self.categoryIDsData = categoryIDsData
    }

    var contentType: ClipboardContentType {
        ClipboardContentType(rawValue: contentTypeRaw) ?? .mixed
    }

    var payload: StoredPasteboardPayload? {
        try? JSONDecoder().decode(StoredPasteboardPayload.self, from: payloadData)
    }

    /// Pasting always reads the authoritative payload, even when a browsing index exists.
    var plainTextForPaste: String? {
        payload.flatMap { PayloadText.plainText(from: $0) }
    }

    var categoryIDs: [String] {
        get { (try? decodedCategoryIDs()) ?? [] }
        set { categoryIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    func decodedCategoryIDs() throws -> [String] {
        categoryIDsData.isEmpty ? [] : try JSONDecoder().decode([String].self, from: categoryIDsData)
    }
}

@Model
final class ClipCategory {
    var id: UUID
    var name: String
    var createdAt: Date

    init(id: UUID = UUID(), name: String, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}
