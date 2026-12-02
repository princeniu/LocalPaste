import Foundation
import SwiftData

struct BackupImportPlan: Identifiable {
    let id = UUID()
    fileprivate weak var store: ClipboardStore?
    let archive: ClipboardBackup
    let revision: Int
    let previousLimit: Int
    let requiredLimit: Int
    let categories: [ClipboardBackup.Category]
    let entries: [ClipboardBackup.Entry]
    let categoryMapping: [UUID: UUID]
    let skippedCount: Int
    var favoriteCount: Int { entries.filter(\.isFavorite).count }
    var fileCount: Int { entries.filter { $0.contentTypeRaw == ClipboardContentType.fileReference.rawValue }.count }
}

extension ClipboardStore {
    func backupSnapshot() throws -> ClipboardBackup {
        try requireCurrentSnapshot()
        let records = try entries.map { entry -> ClipboardBackup.Entry in
            let ids = try entry.decodedCategoryIDs()
            var seenCategoryIDs = Set<UUID>()
            let categoryIDs = try ids.map { value -> UUID in
                guard let id = UUID(uuidString: value) else { throw BackupError.invalid }
                return id
            }.filter { seenCategoryIDs.insert($0).inserted }
            return .init(id: entry.id, createdAt: entry.createdAt,
                         sourceBundleIdentifier: entry.sourceBundleIdentifier, sourceName: entry.sourceName,
                         title: entry.title, contentTypeRaw: entry.contentTypeRaw, isFavorite: entry.isFavorite,
                         payloadData: entry.payloadData, categoryIDs: categoryIDs)
        }
        // Hashing and serialization happen off the main thread, after this value snapshot.
        return ClipboardBackup(categories: categories.map { .init(id: $0.id, name: $0.name, createdAt: $0.createdAt) }, entries: records)
    }

    func planImport(_ backup: ClipboardBackup) throws -> BackupImportPlan {
        try requireCurrentSnapshot()
        guard backup.isValidated else { throw BackupError.invalid }
        var mapping: [UUID: UUID] = [:]
        var additions: [ClipboardBackup.Category] = []
        for category in backup.categories {
            if let match = categories.first(where: { $0.id == category.id }) {
                mapping[category.id] = match.id
            } else if let match = categories.first(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) {
                mapping[category.id] = match.id
            } else if let match = additions.first(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) {
                mapping[category.id] = match.id
            } else {
                mapping[category.id] = category.id
                additions.append(category)
            }
        }
        let existingIDs = Set(entries.map(\.id))
        let newEntries = backup.entries.filter { !existingIDs.contains($0.id) }
        try validateAdditionalCapacity(bytes: newEntries.reduce(0) { $0 + $1.payloadData.count })
        let normalCount = entries.filter { !$0.isFavorite }.count + newEntries.filter { !$0.isFavorite }.count
        guard let requiredLimit = ClipboardStoragePolicy.historyLimitForImport(ordinaryCount: normalCount, currentLimit: historyLimit) else {
            throw BackupError.tooManyEntries
        }
        return BackupImportPlan(store: self, archive: backup, revision: revision, previousLimit: historyLimit,
                                requiredLimit: requiredLimit, categories: additions,
                                entries: newEntries, categoryMapping: mapping,
                                skippedCount: backup.entries.count - newEntries.count)
    }

    func importBackup(_ plan: BackupImportPlan) throws -> BackupImportPlan {
        try requireCurrentSnapshot()
        guard plan.store === self, revision == plan.revision, historyLimit == plan.previousLimit,
              !hasPendingChanges else { throw BackupError.historyChanged }
        try validateAdditionalCapacity(bytes: plan.entries.reduce(0) { $0 + $1.payloadData.count })
        try commitHistoryChanges({ context in
            for category in plan.categories {
                context.insert(ClipCategory(id: category.id, name: category.name, createdAt: category.createdAt))
            }
            for record in plan.entries {
                var seenCategoryIDs = Set<String>()
                let ids = try record.categoryIDs.map { id -> String in
                    guard let mapped = plan.categoryMapping[id] else { throw BackupError.invalid }
                    return mapped.uuidString
                }.filter { seenCategoryIDs.insert($0).inserted }
                let entry = ClipboardEntry(id: record.id, createdAt: record.createdAt,
                    sourceBundleIdentifier: record.sourceBundleIdentifier, sourceName: record.sourceName,
                    title: record.title, contentTypeRaw: record.contentTypeRaw, isFavorite: record.isFavorite,
                    payloadData: record.payloadData)
                entry.categoryIDs = ids
                context.insert(entry)
            }
        }, afterSave: {
            // Imported records are published with sufficient retention.
            if plan.requiredLimit > historyLimit { setHistoryLimit(plan.requiredLimit) }
            lastErrorMessage = nil
        })
        return plan
    }
}
