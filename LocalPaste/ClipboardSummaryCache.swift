import Foundation

struct ClipboardContentSummary: Codable, Sendable {
    let text: String
    let plainText: String?
    let searchText: String
    let payloadBytes: Int
}

/// Rebuildable metadata beside the database. Payloads remain in SwiftData.
/// Entry payloads are immutable; IDs and their descriptive metadata identify a summary.
@MainActor
final class ClipboardSummaryCache {
    private struct Record: Codable, Sendable {
        let id: UUID
        let createdAt: Date
        let title: String
        let sourceName: String
        let contentType: String
        let summary: ClipboardContentSummary

        func matches(_ entry: ClipboardEntry) -> Bool {
            id == entry.id && createdAt == entry.createdAt && title == entry.title
                && sourceName == entry.sourceName && contentType == entry.contentTypeRaw
        }
    }
    private struct Archive: Codable, Sendable {
        let version: Int
        let records: [Record]
    }
    private struct Envelope: Codable {
        let data: Data
        let sha256: String
    }

    nonisolated static let maximumBytes = 16 * 1_024 * 1_024
    private let url: URL?
    private let writer = DispatchQueue(label: "com.clipmori.summary-cache", qos: .utility)
    private var records: [UUID: Record] = [:]

    private var summaries: [UUID: ClipboardContentSummary] = [:]
    private(set) var diskHits = 0

    init(storeURL: URL?) {
        self.url = storeURL?.appendingPathExtension("summary-v1.json")
        guard let url,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= Self.maximumBytes,
              let data = try? Data(contentsOf: url), data.count <= Self.maximumBytes,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.sha256 == ContentDigest.sha256(envelope.data),
              let archive = try? JSONDecoder().decode(Archive.self, from: envelope.data), archive.version == 1 else { return }
        for record in archive.records where record.summary.payloadBytes >= 0 {
            records[record.id] = record
        }
    }

    subscript(id: UUID) -> ClipboardContentSummary? { summaries[id] }

    /// Reconcile the full in-memory index and the bounded disk cache with one committed snapshot.
    @discardableResult
    func update(for entries: [ClipboardEntry]) -> Int {
        let ids = Set(entries.map(\.id))
        summaries = summaries.filter { ids.contains($0.key) }
        for entry in entries where summaries[entry.id] == nil {
            if let cached = records[entry.id], cached.matches(entry) {
                summaries[entry.id] = cached.summary
                diskHits += 1
                continue
            }
            let bytes = entry.payloadData
            let payload = try? StoredPasteboardPayload.decode(bytes)
            let plainText = payload.flatMap { PayloadText.plainText(from: $0) }
            let text = plainText ?? payload?.displayText ?? "无法读取内容"
            summaries[entry.id] = ClipboardContentSummary(text: text, plainText: plainText,
                searchText: [entry.title, entry.sourceName, text].joined(separator: " ").lowercased(), payloadBytes: bytes.count)
        }
        saveDiskIndex(for: entries)
        return summaries.values.reduce(0) { $0 + $1.payloadBytes }
    }

    private func saveDiskIndex(for entries: [ClipboardEntry]) {
        guard let url else { return }
        if entries.isEmpty {
            records.removeAll()
            writer.async { try? FileManager.default.removeItem(at: url) }
            return
        }
        var remaining = Self.maximumBytes / 2 - 1_024
        var updated: [UUID: Record] = [:]
        var changed = false
        for entry in entries {
            guard let summary = summaries[entry.id] else { continue }
            // JSON can escape a byte into six bytes. Bound the on-disk index before encoding.
            let textBytes = summary.text.utf8.count + (summary.plainText?.utf8.count ?? 0)
                + summary.searchText.utf8.count + entry.title.utf8.count + entry.sourceName.utf8.count
            let estimate = textBytes * 6 + 1_024
            guard estimate <= remaining else { continue }
            remaining -= estimate
            if let old = records[entry.id], old.matches(entry) {
                updated[entry.id] = old
            } else {
                updated[entry.id] = Record(id: entry.id, createdAt: entry.createdAt, title: entry.title,
                    sourceName: entry.sourceName, contentType: entry.contentTypeRaw, summary: summary)
                changed = true
            }
        }
        changed = changed || Set(updated.keys) != Set(records.keys)
        records = updated
        guard changed else { return }
        let archive = Archive(version: 1, records: Array(updated.values))
        writer.async {
            guard let payload = try? JSONEncoder().encode(archive),
                  let data = try? JSONEncoder().encode(Envelope(data: payload, sha256: ContentDigest.sha256(payload))),
                  data.count <= Self.maximumBytes else { return }
            // This optional file can always be rebuilt from the database.
            try? PrivateFile.write(data, to: url)
        }
    }

    /// Used when verifying durable cache behavior without waiting on a timer.
    func waitForPendingWrites() { writer.sync {} }
}
