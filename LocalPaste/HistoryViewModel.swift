import Combine
import Foundation

enum HistoryFilter: Equatable {
    case all, favorites, category(UUID)

    func includes(_ entry: ClipboardEntry) -> Bool {
        switch self {
        case .all: return true
        case .favorites: return entry.isFavorite
        case .category(let id): return entry.categoryIDs.contains(id.uuidString)
        }
    }
}

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published var query = "" { didSet { refreshEntries() } }
    @Published var filter: HistoryFilter = .all { didSet { refreshEntries() } }
    @Published private(set) var selectedID: UUID?
    @Published var focusedCardID: UUID?
    @Published var previewEntryID: UUID?
    @Published var statusMessage: String?
    @Published private(set) var scrollToStartRequest = 0
    @Published private(set) var scrollToSelectionRequest = 0
    @Published private(set) var searchFocusRequest = 0
    @Published private(set) var visibleEntries: [ClipboardEntry] = []
    private var storeObservation: AnyCancellable?
    private var lastDismissedAt: Date?
    static let browsingRetentionInterval: TimeInterval = 5 * 60

    let previews = CardPreviewCache()
    let store: ClipboardStore

    init(store: ClipboardStore) {
        self.store = store
        storeObservation = store.$revision.sink { [weak self] _ in
            guard let self else { return }
            if previews.cachedCount > 0 {
                previews.retainEntries(withIDs: Set(self.store.entries.map(\.id)))
            }
            refreshEntries()
        }
    }

    private func refreshEntries() {
        if case .category(let id) = filter, !store.categories.contains(where: { $0.id == id }) {
            filter = .all
            return
        }
        let normalizedQuery = searchTerm.lowercased()
        visibleEntries = store.entries.filter { entry in
            guard filter.includes(entry) else { return false }
            guard !normalizedQuery.isEmpty else { return true }
            return store.searchText(for: entry).contains(normalizedQuery)
        }
        ensureSelection()
    }

    var selectedEntry: ClipboardEntry? {
        guard let selectedID else { return visibleEntries.first }
        return visibleEntries.first(where: { $0.id == selectedID }) ?? visibleEntries.first
    }

    func ensureSelection() {
        if let id = previewEntryID, !store.entries.contains(where: { $0.id == id }) { previewEntryID = nil }
        if let selectedID, visibleEntries.contains(where: { $0.id == selectedID }) { return }
        revealSelection(visibleEntries.first?.id)
    }

    func cardFocusChanged(to id: UUID?) {
        focusedCardID = id
        if let id { selectedID = id }
    }

    func select(_ entry: ClipboardEntry) {
        selectedID = entry.id
    }

    private func revealSelection(_ id: UUID?) {
        selectedID = id
        if id != nil { scrollToSelectionRequest += 1 }
    }

    func recordDismissal(at date: Date = Date()) {
        lastDismissedAt = date
    }

    func prepareForPresentation(at date: Date = Date()) {
        defer { lastDismissedAt = nil }
        guard let lastDismissedAt,
              date.timeIntervalSince(lastDismissedAt) >= Self.browsingRetentionInterval else {
            ensureSelection()
            return
        }
        selectedID = visibleEntries.first?.id
        focusedCardID = nil
        previewEntryID = nil
        // Mouse scrolling does not change selection. Request a scroll even when
        // the first card was already selected before the panel was dismissed.
        scrollToStartRequest += 1
    }

    func moveSelection(by offset: Int) {
        let items = visibleEntries
        guard !items.isEmpty else { return }
        guard let currentID = selectedEntry?.id,
              let currentIndex = items.firstIndex(where: { $0.id == currentID }) else {
            revealSelection(items.first?.id)
            return
        }
        let newIndex = max(0, min(currentIndex + offset, items.count - 1))
        revealSelection(items[newIndex].id)
    }

    func selectBoundary(first: Bool) {
        if first {
            selectedID = visibleEntries.first?.id
            scrollToStartRequest += 1
        } else {
            revealSelection(visibleEntries.last?.id)
        }
    }

    func returnToLatest() {
        query = ""
        filter = .all
        focusedCardID = nil
        previewEntryID = nil
        selectBoundary(first: true)
    }

    func focusSearch() { searchFocusRequest += 1 }

    func undoDeletion() {
        guard let entry = store.undoDeletion() else { return }
        if visibleEntries.contains(where: { $0.id == entry.id }) { revealSelection(entry.id) }
        statusMessage = "已恢复"
    }

    func showPreviewForSelection() {
        previewEntryID = selectedEntry?.id
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasSearch: Bool { !searchTerm.isEmpty }

    func emptyTitle(isPaused: Bool) -> String {
        if hasSearch { return "没有匹配条目" }
        if filter == .favorites { return "还没有收藏" }
        if case .category = filter { return "分类里还没有内容" }
        return isPaused ? "已暂停记录" : "复制的内容，会留在这里"
    }

    func emptyHint(isPaused: Bool) -> String {
        if hasSearch { return "试试更短的关键词。" }
        if filter == .favorites { return "右键收藏，留住常用内容。" }
        if case .category = filter { return "右键点击历史卡片，加入这个分类。" }
        return isPaused ? "继续记录后，新复制的内容才会保存。" : "文字、图片和文件，随时找回。"
    }
}
