import AppKit

@MainActor
enum PasteboardCodec {
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    static func read(from pasteboard: NSPasteboard) throws -> StoredPasteboardPayload? {
        let allTypes = Set(pasteboard.types ?? [])
        guard !allTypes.contains(Self.concealedType), !allTypes.contains(Self.transientType) else {
            return nil
        }
        guard let pasteboardItems = pasteboard.pasteboardItems, !pasteboardItems.isEmpty else {
            return nil
        }

        var storedItems: [StoredPasteboardItem] = []
        var plainTextParts: [String] = []
        var filePaths: [String] = []
        var hasImage = false
        var hasHTML = false
        var hasRichText = false
        var capturedBytes = 0

        for item in pasteboardItems {
            var representations: [StoredPasteboardRepresentation] = []
            var itemPlainText: String?
            for format in PasteboardFormat.allCases {
                let type = NSPasteboard.PasteboardType(format.rawValue)
                guard item.types.contains(type) else { continue }
                let stringValue = item.string(forType: type)
                var data = item.data(forType: type)
                if data == nil, let stringValue {
                    data = stringValue.data(using: .utf8)
                }
                let filePath = format == .fileURL ? readFilePath(from: item, type: type) : nil
                guard data != nil || stringValue != nil || filePath != nil else { continue }
                capturedBytes += (data?.count ?? 0) + (stringValue?.utf8.count ?? 0)
                try ClipboardStoragePolicy.validateCapture(bytes: capturedBytes)
                representations.append(
                    StoredPasteboardRepresentation(
                        uti: format.rawValue,
                        data: data,
                        stringValue: stringValue,
                        filePath: filePath
                    )
                )
                if let stringValue, format.contentType == .text {
                    itemPlainText = itemPlainText ?? stringValue
                }
                if let filePath { filePaths.append(filePath) }
                hasImage = hasImage || format.contentType == .image
                hasHTML = hasHTML || format == .html
                hasRichText = hasRichText || format.contentType == .richText
            }
            if !representations.isEmpty {
                storedItems.append(StoredPasteboardItem(representations: representations))
                if itemPlainText == nil {
                    itemPlainText = PayloadText.plainText(from: representations)
                }
                if let itemPlainText {
                    plainTextParts.append(itemPlainText)
                }
            }
        }

        guard !storedItems.isEmpty else { return nil }
        let plainText = plainTextParts.joined(separator: "\n")
        let contentType: ClipboardContentType
        if !filePaths.isEmpty {
            contentType = .fileReference
        } else if hasImage && (hasHTML || hasRichText || !plainText.isEmpty) {
            contentType = .mixed
        } else if hasImage {
            contentType = .image
        } else if hasHTML {
            contentType = .html
        } else if hasRichText {
            contentType = .richText
        } else {
            contentType = .text
        }

        let displayText: String
        if !plainText.isEmpty {
            displayText = plainText
        } else if !filePaths.isEmpty {
            displayText = filePaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
        } else if hasImage {
            displayText = "图片"
        } else {
            displayText = contentType.label
        }

        return StoredPasteboardPayload(
            items: storedItems,
            plainText: plainText,
            displayText: displayText,
            contentType: contentType.rawValue,
            filePaths: filePaths
        )
    }

    private static func readFilePath(from item: NSPasteboardItem, type: NSPasteboard.PasteboardType) -> String? {
        if let value = item.propertyList(forType: type) as? String {
            return filePath(from: value)
        }
        if let values = item.propertyList(forType: type) as? [String], let first = values.first {
            return filePath(from: first)
        }
        if let value = item.string(forType: type) {
            return filePath(from: value)
        }
        if let data = item.data(forType: type), let value = String(data: data, encoding: .utf8) {
            return filePath(from: value)
        }
        return nil
    }

    private static func filePath(from value: String) -> String? {
        if let url = URL(string: value), url.isFileURL {
            return url.path
        }
        if value.hasPrefix("/") { return value }
        return nil
    }

    static func restore(_ storedItem: StoredPasteboardItem) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for representation in storedItem.representations {
            let type = NSPasteboard.PasteboardType(representation.uti)
            if let data = representation.data {
                item.setData(data, forType: type)
            } else if let stringValue = representation.stringValue {
                item.setString(stringValue, forType: type)
            } else if representation.format == .fileURL, let filePath = representation.filePath {
                item.setString(URL(fileURLWithPath: filePath).absoluteString, forType: type)
            }
        }
        return item
    }
}
