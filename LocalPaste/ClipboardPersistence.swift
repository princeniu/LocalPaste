import Foundation
import SwiftData
import CoreData
import Darwin

enum ClipboardPersistenceError: LocalizedError {
    case incompatibleLegacyStore
    case incompleteStore
    case unreadablePayload

    var errorDescription: String? {
        switch self {
        case .incompatibleLegacyStore:
            return "旧历史的格式无法识别，已保留原文件。请检查数据来源。"
        case .incompleteStore:
            return "历史目录已存在，但数据库不完整。已保留目录，请检查后重新打开。"
        case .unreadablePayload:
            return "旧历史含有无法读取的内容，迁移未完成，原数据库仍保留。"
        }
    }
}

@MainActor
enum ClipboardPersistence {
    nonisolated static let productionBundleID = "com.prince.LocalPaste"
    private static let filename = "default.store"
    static let schema = Schema([ClipboardEntry.self, ClipCategory.self])

    static func storeURL(applicationSupport: URL, bundleIdentifier: String) -> URL {
        applicationSupport.appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent(filename)
    }

    static func open(applicationSupport: URL = .applicationSupportDirectory,
                     bundleIdentifier: String = Bundle.main.bundleIdentifier ?? productionBundleID,
                     legacyURL: URL? = nil) throws -> ModelContainer {
        let destination = storeURL(applicationSupport: applicationSupport, bundleIdentifier: bundleIdentifier)
        let directory = destination.deletingLastPathComponent()
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) { return try container(at: destination) }
        if files.fileExists(atPath: directory.path) {
            // A previous first launch may have failed before creating the store.
            // rmdir only removes an empty directory, including if its contents change concurrently.
            guard rmdir(directory.path) == 0 else { throw ClipboardPersistenceError.incompleteStore }
        }
        try files.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
        // Alternate builds never inspect the shared legacy location by default.
        let legacy = legacyURL ?? (bundleIdentifier == productionBundleID
            ? applicationSupport.appendingPathComponent(filename) : nil)
        let source = legacy.flatMap { files.fileExists(atPath: $0.path) ? $0 : nil }
        let operation = source == nil ? "create" : "import"
        let staging = applicationSupport.appendingPathComponent(".LocalPaste-\(operation)-\(UUID())", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let stagedURL = staging.appendingPathComponent(filename)
        if let source {
            try copyLegacyStore(from: source, to: stagedURL)
        } else {
            try autoreleasepool { _ = try container(at: stagedURL) }
        }
        // Publish the complete, validated directory (including external storage) without overwriting a destination.
        try files.moveItem(at: staging, to: directory)
        return try container(at: destination)
    }

    private static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
    }

    private static func copyLegacyStore(from source: URL, to stagedURL: URL) throws {
        let files = FileManager.default
        let reference = stagedURL.deletingLastPathComponent().appendingPathComponent("reference", isDirectory: true)
        try files.createDirectory(at: reference, withIntermediateDirectories: false)
        let referenceURL = reference.appendingPathComponent(filename)
        try autoreleasepool { _ = try container(at: referenceURL) }
        let options: [AnyHashable: Any] = [NSReadOnlyPersistentStoreOption: true,
                                         NSMigratePersistentStoresAutomaticallyOption: false]
        let expected = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: referenceURL, options: options)
        let actual = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: source, options: options)
        guard let expectedHashes = expected[NSStoreModelVersionHashesKey] as? NSDictionary,
              let actualHashes = actual[NSStoreModelVersionHashesKey] as? NSDictionary,
              expectedHashes.isEqual(actualHashes) else {
            throw ClipboardPersistenceError.incompatibleLegacyStore
        }
        try files.removeItem(at: reference)
        // Core Data copies SQLite journals and external binary storage using its store-aware API.
        // The shared source is never moved, deleted, or opened for migration.
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
        try coordinator.replacePersistentStore(at: stagedURL, withPersistentStoreFrom: source,
                                               sourceOptions: options, type: .sqlite)
        try autoreleasepool {
            let copy = try container(at: stagedURL)
            let context = ModelContext(copy)
            for entry in try context.fetch(FetchDescriptor<ClipboardEntry>()) {
                guard entry.payload != nil,
                      (try? entry.decodedCategoryIDs()) != nil else {
                    throw ClipboardPersistenceError.unreadablePayload
                }
            }
            _ = try context.fetch(FetchDescriptor<ClipCategory>())
        }
    }
}
