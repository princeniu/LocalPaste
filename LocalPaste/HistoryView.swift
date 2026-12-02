import Foundation
import SwiftUI
import AppKit

struct HistoryView: View {
    @ObservedObject var viewModel: HistoryViewModel
    @ObservedObject private var store: ClipboardStore
    @ObservedObject var capture: CapturePreferences
    let onPaste: (ClipboardEntry, Bool) -> Void
    let onClose: () -> Void
    let onSettings: () -> Void

    @State private var showCreateCategory = false
    @State private var showClearConfirmation = false
    @State private var showStoreError = false
    @State private var categoryToRename: ClipCategory?
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedEntryID: UUID?

    init(viewModel: HistoryViewModel, capture: CapturePreferences,
         onPaste: @escaping (ClipboardEntry, Bool) -> Void, onClose: @escaping () -> Void,
         onSettings: @escaping () -> Void) {
        self.viewModel = viewModel
        self.store = viewModel.store
        self.capture = capture
        self.onPaste = onPaste
        self.onClose = onClose
        self.onSettings = onSettings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            categoryBar
            content
            footer
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 344)
        .background(.regularMaterial)
        .clipShape(.rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        }
        .onAppear { viewModel.ensureSelection() }
        .onChange(of: viewModel.searchFocusRequest) { _, _ in
            focusedEntryID = nil
            searchFocused = true
        }
        .onChange(of: focusedEntryID) { _, id in
            // A mouse press focuses the card before the button receives mouse-up.
            // Keep it under the pointer until the click completes.
            viewModel.cardFocusChanged(to: id)
        }
        .onChange(of: viewModel.selectedID) { _, id in
            if focusedEntryID != nil {
                focusedEntryID = id
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.previewEntryID != nil },
            set: { isPresented in if !isPresented { viewModel.previewEntryID = nil } }
        )) {
            if let entry = store.entries.first(where: { $0.id == viewModel.previewEntryID }) {
                PreviewView(entry: entry, canPastePlainText: store.canPastePlainText(for: entry), onPaste: { plainText in
                    viewModel.previewEntryID = nil
                    onPaste(entry, plainText)
                })
            }
        }
        .sheet(isPresented: $showCreateCategory) {
            CategoryEditor(title: "新建分类", store: store) { name in
                store.addCategory(named: name) != nil
            }
        }
        .sheet(item: $categoryToRename) { category in
            CategoryEditor(title: "重命名分类", name: category.name, store: store) { name in
                store.renameCategory(category, to: name)
            }
        }
        .alert("操作失败", isPresented: $showStoreError) {
            Button("知道了") { store.lastErrorMessage = nil }
        } message: {
            Text(store.lastErrorMessage ?? "")
        }
        .confirmationDialog("清空历史", isPresented: $showClearConfirmation) {
            Button("清空非收藏条目", role: .destructive) {
                store.clearHistory(preservingFavorites: true)
                viewModel.ensureSelection()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("收藏会保留，原文件不会被删除。")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(nsImage: AppBrand.icon)
                    .resizable().interpolation(.high)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text(AppBrand.name).font(.headline)
            }

            Spacer(minLength: 12)
            searchField
            Button {
                searchFocused = false
                focusedEntryID = nil
                viewModel.returnToLatest()
            } label: { Image(systemName: "arrow.uturn.backward") }
            .buttonStyle(.borderless)
            .frame(width: 24, height: 24)
            .accessibilityLabel("回到最新")
            .help("回到最新，清除搜索和分类")
            Menu {
                Button("清空历史…", role: .destructive) { showClearConfirmation = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("更多操作")
            Button {
                onSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(.borderless)
            .frame(width: 24, height: 24)
            .help("打开设置")
            .accessibilityLabel("设置")
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .frame(width: 24, height: 24)
            .help("关闭面板")
            .accessibilityLabel("关闭面板")
        }
        .frame(height: 34)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索历史", text: $viewModel.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let entry = viewModel.selectedEntry { onPaste(entry, false) }
                }
                .help("搜索内容或来源应用")
            if !viewModel.query.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") {
                    viewModel.query = ""
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 268, height: 30)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(searchFocused ? Color.orange.opacity(0.72) : Color.white.opacity(0.12), lineWidth: 1)
        }
    }

    private var categoryBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(title: "全部", filter: .all)
                    categoryChip(title: "收藏", filter: .favorites, symbol: "heart.fill")
                    ForEach(store.categories) { category in
                        categoryChip(title: category.name, filter: .category(category.id))
                            .contextMenu {
                                Button("重命名") {
                                    categoryToRename = category
                                }
                                Button("删除分类", role: .destructive) {
                                    store.deleteCategory(category)
                                }
                            }
                    }
                    Button("新建分类", systemImage: "plus") {
                        showCreateCategory = true
                    }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.orange)
                    .help("新建分类")
                }
            }
            if capture.isPaused {
                Button { capture.isPaused = false } label: {
                    Label("继续记录", systemImage: "play.circle.fill")
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.orange)
                .help("已暂停，点击继续记录")
                .fixedSize()
            }
        }
        .font(.caption)
        .frame(height: 26)
    }

    private func categoryChip(title: String, filter: HistoryFilter, symbol: String? = nil) -> some View {
        Button {
            viewModel.filter = filter
        } label: {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(viewModel.filter == filter ? Color.orange.opacity(0.18) : Color.white.opacity(0.07))
            .foregroundStyle(viewModel.filter == filter ? .orange : .primary)
            .clipShape(.capsule)
            .overlay {
                Capsule()
                    .stroke(viewModel.filter == filter ? Color.orange.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(viewModel.filter == filter ? "已选中" : "未选中")
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.visibleEntries.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clipboard")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(viewModel.emptyTitle(isPaused: capture.isPaused))
                    .font(.headline)
                Text(viewModel.emptyHint(isPaused: capture.isPaused))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if viewModel.hasSearch {
                    Button("清除搜索") { viewModel.query = "" }
                        .buttonStyle(.bordered)
                } else if capture.isPaused && viewModel.filter == .all {
                    Button("继续记录") { capture.isPaused = false }
                        .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(viewModel.visibleEntries) { entry in
                            HistoryCard(entry: entry, viewModel: viewModel, focusedEntryID: $focusedEntryID,
                                onPaste: onPaste)
                                .id(entry.id)
                        }
                    }
                    .padding(.vertical, 5)
                    .background(HorizontalWheelSupport())
                }
                .onChange(of: viewModel.scrollToSelectionRequest) { _, _ in
                    if let id = viewModel.selectedID {
                        proxy.scrollTo(id, anchor: id == viewModel.visibleEntries.first?.id ? .leading : .center)
                    }
                }
                .onChange(of: viewModel.scrollToStartRequest) { _, _ in
                    focusedEntryID = nil
                    if let id = viewModel.visibleEntries.first?.id { proxy.scrollTo(id, anchor: .leading) }
                }
                .onAppear {
                    if let id = viewModel.selectedID { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .frame(height: 194)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let error = store.lastErrorMessage {
                Button { showStoreError = true } label: {
                    Label("操作未完成 · 查看详情", systemImage: "exclamationmark.triangle")
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .help(error)
                .accessibilityHint("打开完整错误说明")
            } else if store.canUndoDeletion() {
                HStack(spacing: 8) {
                    Text("已删除")
                    Button("撤销") { viewModel.undoDeletion() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.orange)
                        .help("撤销最近一次删除（⌘Z），10 秒内有效")
                }
                .font(.caption)
            } else if let statusMessage = viewModel.statusMessage {
                Label(statusMessage, systemImage: statusMessage == "已粘贴" ? "checkmark.circle" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(statusMessage == "已粘贴" ? .green : .orange)
                    .lineLimit(1)
            } else {
                HStack(spacing: 14) {
                    keyboardHint("↵", action: "粘贴")
                    keyboardHint("空格", action: "预览")
                }
                .help("← → 选择 · Return 粘贴 · ⇧↵ 纯文本 · 空格预览 · ⌘F 搜索 · Home/End 首尾 · Esc 关闭")
            }
            Spacer()
            Text("\(viewModel.visibleEntries.count) 条")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .frame(height: 18)
    }

    private func keyboardHint(_ key: String, action: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
            Text(action).font(.caption)
        }
        .foregroundStyle(.secondary)
    }
}
