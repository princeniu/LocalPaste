import Foundation
import SwiftData
import Combine

struct ExcludedApplication: Codable, Hashable, Identifiable {
    let bundleIdentifier: String
    let name: String

    var id: String { bundleIdentifier }
}

@MainActor
final class ClipboardStore: ObservableObject {
    static let historyLimitKey = "historyLimit"
    static let pausedKey = "monitorPaused"
    static let excludedApplicationsKey = "excludedApplications"
    static let excludedApplicationsDefaultsVersionKey = "excludedApplicationsDefaultsVersion"
    static let maximumCategoryNameLength = 1_000
    static let storageLimitKey = "storageLimitMB"

    private let modelContext: ModelContext
    var hasPendingChanges: Bool { modelContext.hasChanges }
    private let defaults: UserDefaults
    private let allowsSave: Bool
    private let summaryCache: ClipboardSummaryCache
    private var summaries: [UUID: ClipboardContentSummary] = [:]
    private(set) var summaryCacheHits = 0
    private var deletedEntry: DeletedEntrySnapshot?
    private var undoExpiryTask: Task<Void, Never>?
    static let deletionUndoInterval: TimeInterval = 10
    @Published private(set) var undoDeadline: Date?

    private struct DeletedEntrySnapshot {
        let id: UUID
        let createdAt: Date
        let sourceBundleIdentifier: String
        let sourceName: String
        let title: String
        let contentTypeRaw: String
        let isFavorite: Bool
        let payloadData: Data
        let categoryIDsData: Data

        init(_ entry: ClipboardEntry) {
            id = entry.id; createdAt = entry.createdAt
            sourceBundleIdentifier = entry.sourceBundleIdentifier; sourceName = entry.sourceName
            title = entry.title; contentTypeRaw = entry.contentTypeRaw; isFavorite = entry.isFavorite
            payloadData = entry.payloadData; categoryIDsData = entry.categoryIDsData
        }

        func restore(validCategoryIDs: Set<String>) -> ClipboardEntry {
            let entry = ClipboardEntry(id: id, createdAt: createdAt, sourceBundleIdentifier: sourceBundleIdentifier,
                sourceName: sourceName, title: title, contentTypeRaw: contentTypeRaw, isFavorite: isFavorite,
                payloadData: payloadData, categoryIDsData: categoryIDsData)
            let categoryIDs = entry.categoryIDs
            let retained = categoryIDs.filter(validCategoryIDs.contains)
            if retained != categoryIDs { entry.categoryIDs = retained }
            return entry
        }
    }

    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var categories: [ClipCategory] = []
    @Published private(set) var revision = 0
    @Published private(set) var storedPayloadBytes = 0
    @Published var lastErrorMessage: String?
    @Published var storageLimitMB: Int {
        didSet {
            let bounded = ClipboardStoragePolicy.bounded(storageLimitMB, in: ClipboardStoragePolicy.limitRangeMB)
            if storageLimitMB != bounded { storageLimitMB = bounded }
            defaults.set(bounded, forKey: Self.storageLimitKey)
        }
    }
    @Published var isPaused: Bool {
        didSet { defaults.set(isPaused, forKey: Self.pausedKey) }
    }
    @Published private(set) var historyLimit: Int
    @Published var excludedApplications: [ExcludedApplication] {
        didSet { saveExcludedApplications() }
    }

    init(modelContainer: ModelContainer, defaults: UserDefaults = .standard) {
        self.modelContext = ModelContext(modelContainer)
        self.modelContext.autosaveEnabled = false
        self.allowsSave = modelContainer.configurations.allSatisfy(\.allowsSave)
        let configuration = modelContainer.configurations.first
        let cacheURL = configuration.flatMap { configuration in
            !configuration.isStoredInMemoryOnly && configuration.allowsSave
                ? configuration.url.appendingPathExtension("summary-v1.json") : nil
        }
        self.summaryCache = ClipboardSummaryCache(url: cacheURL)
        self.defaults = defaults
        let configuredStorage = defaults.object(forKey: Self.storageLimitKey) as? Int ?? ClipboardStoragePolicy.defaultLimitMB
        self.storageLimitMB = ClipboardStoragePolicy.bounded(configuredStorage, in: ClipboardStoragePolicy.limitRangeMB)
        self.isPaused = defaults.bool(forKey: Self.pausedKey)
        let configuredLimit = defaults.object(forKey: Self.historyLimitKey) as? Int ?? ClipboardStoragePolicy.defaultHistoryLimit
        self.historyLimit = ClipboardStoragePolicy.bounded(configuredLimit, in: ClipboardStoragePolicy.historyRange)
        self.excludedApplications = Self.loadExcludedApplications(from: defaults)
        refresh()
    }

    @discardableResult
    private func refresh() -> Bool {
        do {
            let entryDescriptor = FetchDescriptor<ClipboardEntry>(sortBy: [SortDescriptor(\ClipboardEntry.createdAt, order: .reverse)])
            let categoryDescriptor = FetchDescriptor<ClipCategory>(sortBy: [SortDescriptor(\ClipCategory.createdAt, order: .forward)])
            let fetchedEntries = try modelContext.fetch(entryDescriptor)
            let fetchedCategories = try modelContext.fetch(categoryDescriptor)
            let ids = Set(fetchedEntries.map(\.id))
            summaries = summaries.filter { ids.contains($0.key) }
            for entry in fetchedEntries where summaries[entry.id] == nil {
                if let cached = summaryCache.summary(for: entry) {
                    summaries[entry.id] = cached
                    summaryCacheHits += 1
                    continue
                }
                let bytes = entry.payloadData
                let payload = try? JSONDecoder().decode(StoredPasteboardPayload.self, from: bytes)
                let plainText = payload.flatMap { PayloadText.plainText(from: $0) }
                let text = plainText ?? payload?.displayText ?? "无法读取内容"
                summaries[entry.id] = ClipboardContentSummary(text: text, plainText: plainText,
                    searchText: [entry.title, entry.sourceName, text].joined(separator: " ").lowercased(), payloadBytes: bytes.count)
            }
            storedPayloadBytes = summaries.values.reduce(0) { $0 + $1.payloadBytes }
            summaryCache.save(entries: fetchedEntries, summaries: summaries)
            entries = fetchedEntries
            categories = fetchedCategories
            revision += 1
            return true
        } catch {
            lastErrorMessage = "读取本地历史失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func addEntry(
        payload: StoredPasteboardPayload,
        sourceBundleIdentifier: String,
        sourceName: String,
        title: String
    ) -> ClipboardEntry? {
        guard !payload.items.isEmpty else { return nil }
        do {
            let encoded = try JSONEncoder().encode(payload)
            try ClipboardStoragePolicy.validateCapture(bytes: encoded.count)
            try validateAdditionalCapacity(bytes: encoded.count)
            let entry = ClipboardEntry(
                sourceBundleIdentifier: sourceBundleIdentifier,
                sourceName: sourceName,
                title: title,
                contentTypeRaw: payload.contentType,
                payloadData: encoded
            )
            try commit({ context in
                context.insert(entry)
                for expired in overflowEntries(in: entries + [entry], limit: historyLimit) { context.delete(expired) }
            }, afterSave: { lastErrorMessage = nil })
            return entry
        } catch {
            lastErrorMessage = "保存剪贴板历史失败：\(error.localizedDescription)"
            return nil
        }
    }

    func toggleFavorite(_ entry: ClipboardEntry) {
        saveAndRefresh { context in
            entry.isFavorite.toggle()
            for expired in overflowEntries(in: entries, limit: historyLimit) { context.delete(expired) }
        }
    }

    @discardableResult
    func addCategory(named name: String) -> ClipCategory? {
        guard let cleaned = validatedCategoryName(name) else { return nil }
        let category = ClipCategory(name: cleaned)
        return saveAndRefresh { $0.insert(category) } ? category : nil
    }

    @discardableResult
    func renameCategory(_ category: ClipCategory, to name: String) -> Bool {
        guard let cleaned = validatedCategoryName(name, excluding: category.id) else { return false }
        return saveAndRefresh { _ in category.name = cleaned }
    }

    private func validatedCategoryName(_ name: String, excluding id: UUID? = nil) -> String? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            lastErrorMessage = "分类名称不能为空。"
            return nil
        }
        guard cleaned.count <= Self.maximumCategoryNameLength || categories.contains(where: { $0.id == id && $0.name == cleaned }) else {
            lastErrorMessage = "分类名称不能超过 \(Self.maximumCategoryNameLength) 个字符。"
            return nil
        }
        guard !categories.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) else {
            lastErrorMessage = "已有同名分类。"
            return nil
        }
        lastErrorMessage = nil
        return cleaned
    }

    func deleteCategory(_ category: ClipCategory) {
        let categoryID = category.id.uuidString
        saveAndRefresh { context in
            for entry in entries where entry.categoryIDs.contains(categoryID) {
                entry.categoryIDs = entry.categoryIDs.filter { $0 != categoryID }
            }
            context.delete(category)
        }
    }

    func assign(_ entry: ClipboardEntry, to category: ClipCategory) {
        var ids = entry.categoryIDs
        let id = category.id.uuidString
        if !ids.contains(id) { ids.append(id) }
        saveAndRefresh { _ in entry.categoryIDs = ids }
    }

    func remove(_ entry: ClipboardEntry, from category: ClipCategory) {
        let id = category.id.uuidString
        saveAndRefresh { _ in entry.categoryIDs = entry.categoryIDs.filter { $0 != id } }
    }

    func delete(_ entry: ClipboardEntry) {
        saveAndRefresh { $0.delete(entry) }
    }

    @discardableResult
    func deleteWithUndo(_ entry: ClipboardEntry, at date: Date = Date()) -> Bool {
        guard entries.contains(where: { $0.id == entry.id }) else { return false }
        let snapshot = DeletedEntrySnapshot(entry)
        guard saveAndRefresh({ $0.delete(entry) }) else { return false }
        lastErrorMessage = nil
        discardDeletionUndo()
        deletedEntry = snapshot
        let deadline = date.addingTimeInterval(Self.deletionUndoInterval)
        undoDeadline = deadline
        undoExpiryTask = Task { @MainActor [weak self] in
            let delay = max(0, deadline.timeIntervalSinceNow)
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            self?.discardDeletionUndo()
        }
        return true
    }

    func canUndoDeletion(at date: Date = Date()) -> Bool {
        deletedEntry != nil && undoDeadline.map { date < $0 } == true
    }

    @discardableResult
    func undoDeletion(at date: Date = Date()) -> ClipboardEntry? {
        guard canUndoDeletion(at: date), let snapshot = deletedEntry else {
            discardDeletionUndo()
            return nil
        }
        if let existing = entries.first(where: { $0.id == snapshot.id }) {
            discardDeletionUndo()
            return existing
        }
        do {
            try validateAdditionalCapacity(bytes: snapshot.payloadData.count)
            guard snapshot.isFavorite || entries.filter({ !$0.isFavorite }).count < historyLimit else {
                throw NSError(domain: "LocalPaste", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "历史条数已满，请提高保留条数后再撤销。"])
            }
            let entry = snapshot.restore(validCategoryIDs: Set(categories.map { $0.id.uuidString }))
            try commit({ $0.insert(entry) }, afterSave: { lastErrorMessage = nil })
            discardDeletionUndo()
            return entry
        } catch {
            lastErrorMessage = "撤销删除失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func discardDeletionUndo() {
        undoExpiryTask?.cancel()
        undoExpiryTask = nil
        deletedEntry = nil
        undoDeadline = nil
    }

    func clearHistory(preservingFavorites: Bool = true) {
        let saved = saveAndRefresh { context in
            for entry in entries where !preservingFavorites || !entry.isFavorite { context.delete(entry) }
        }
        if saved { discardDeletionUndo() }
    }

    func addExcludedApplication(bundleIdentifier: String, name: String) {
        guard !bundleIdentifier.isEmpty else { return }
        guard !excludedApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        excludedApplications.append(ExcludedApplication(bundleIdentifier: bundleIdentifier, name: name))
    }

    func removeExcludedApplication(_ app: ExcludedApplication) {
        excludedApplications.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
    }

    func isExcluded(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return excludedApplications.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    func validateAdditionalCapacity(bytes: Int) throws {
        guard bytes > 0 else { return }
        try ClipboardStoragePolicy.validateTotal(existingBytes: storedPayloadBytes,
            addingBytes: bytes, limitMB: storageLimitMB)
    }

    func flushSummaryCache() { summaryCache.waitForPendingWrites() }

    func canPastePlainText(for entry: ClipboardEntry) -> Bool { summaries[entry.id]?.plainText != nil }

    func displayText(for entry: ClipboardEntry) -> String {
        summaries[entry.id]?.text ?? "无法读取内容"
    }

    func searchText(for entry: ClipboardEntry) -> String {
        summaries[entry.id]?.searchText ?? ""
    }

    func setHistoryLimit(_ proposedLimit: Int) {
        let limit = ClipboardStoragePolicy.bounded(proposedLimit, in: ClipboardStoragePolicy.historyRange)
        let publish = {
            self.historyLimit = limit
            self.defaults.set(limit, forKey: Self.historyLimitKey)
        }
        let overflow = overflowEntries(in: entries, limit: limit)
        if overflow.isEmpty {
            publish()
            return
        }
        do {
            try commit({ context in
                for expired in overflow { context.delete(expired) }
            }, afterSave: publish)
        } catch {
            lastErrorMessage = "保存本地设置失败：\(error.localizedDescription)"
        }
    }

    private func overflowEntries(in candidates: [ClipboardEntry], limit: Int) -> [ClipboardEntry] {
        let ordinary = candidates.filter { !$0.isFavorite }
        let overflow = ordinary.count - limit
        guard overflow > 0 else { return [] }
        return Array(ordinary.sorted { $0.createdAt < $1.createdAt }.prefix(overflow))
    }

    @discardableResult
    private func saveAndRefresh(_ changes: (ModelContext) throws -> Void) -> Bool {
        do {
            return try commit(changes)
        } catch {
            lastErrorMessage = "保存本地设置失败：\(error.localizedDescription)"
            return false
        }
    }

    /// A single writer for history edits and backup import. Publish preferences only after a durable save.
    @discardableResult
    func commit(_ changes: (ModelContext) throws -> Void, afterSave: () -> Void = {}) throws -> Bool {
        do {
            try changes(modelContext)
            // Some SwiftData runtimes log a read-only save failure without throwing it.
            guard allowsSave else { throw CocoaError(.fileWriteNoPermission) }
            try modelContext.save()
            guard !modelContext.hasChanges else {
                throw NSError(domain: "LocalPaste", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "更改尚未写入本地数据库。"])
            }
        } catch {
            modelContext.rollback()
            refresh()
            throw error
        }
        afterSave()
        return refresh()
    }

    private func saveExcludedApplications() {
        do {
            defaults.set(try JSONEncoder().encode(excludedApplications), forKey: Self.excludedApplicationsKey)
        } catch {
            lastErrorMessage = "保存排除应用失败：\(error.localizedDescription)"
        }
    }

    private static func loadExcludedApplications(from defaults: UserDefaults) -> [ExcludedApplication] {
        let oldPasswordID = "com.agilebits.onepassword7"
        let currentPasswordID = "com.1password.1password"
        if let data = defaults.data(forKey: Self.excludedApplicationsKey),
           var apps = try? JSONDecoder().decode([ExcludedApplication].self, from: data) {
            if defaults.integer(forKey: Self.excludedApplicationsDefaultsVersionKey) < 1 {
                if apps.contains(where: { $0.bundleIdentifier == oldPasswordID }),
                   !apps.contains(where: { $0.bundleIdentifier == currentPasswordID }) {
                    apps.append(ExcludedApplication(bundleIdentifier: currentPasswordID, name: "1Password"))
                    if let migrated = try? JSONEncoder().encode(apps) {
                        defaults.set(migrated, forKey: Self.excludedApplicationsKey)
                    }
                }
                // Only migrate once, so a later manual removal remains respected.
                defaults.set(1, forKey: Self.excludedApplicationsDefaultsVersionKey)
            }
            return apps
        }
        defaults.set(1, forKey: Self.excludedApplicationsDefaultsVersionKey)
        return [
            ExcludedApplication(bundleIdentifier: oldPasswordID, name: "1Password 7"),
            ExcludedApplication(bundleIdentifier: currentPasswordID, name: "1Password"),
            ExcludedApplication(bundleIdentifier: "com.bitwarden.desktop", name: "Bitwarden"),
            ExcludedApplication(bundleIdentifier: "com.lastpass.LastPass", name: "LastPass")
        ]
    }
}
