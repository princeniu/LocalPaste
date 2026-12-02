import SwiftUI

struct HistoryCard: View {
    let entry: ClipboardEntry
    @ObservedObject var viewModel: HistoryViewModel
    @FocusState.Binding var focusedEntryID: UUID?
    let onPaste: (ClipboardEntry, Bool) -> Void

    @State private var isHovered = false
    private var store: ClipboardStore { viewModel.store }

    var body: some View {
        let isSelected = viewModel.selectedID == entry.id
        let isFocused = focusedEntryID == entry.id
        let title = entry.title.isEmpty ? store.displayText(for: entry) : entry.title

        return Button {
            viewModel.select(entry)
            onPaste(entry, false)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: entry.contentType.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                    Text(entry.contentType.label)
                        .font(.caption2.weight(.medium))
                    Spacer(minLength: 4)
                    if entry.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.pink)
                            .accessibilityLabel("已收藏")
                    }
                }
                .foregroundStyle(.secondary)

                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                cardPreview(entry)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Text(entry.sourceName)
                        .lineLimit(1)
                    Circle()
                        .frame(width: 2, height: 2)
                        .foregroundStyle(.tertiary)
                    Text(entry.createdAt, style: .relative)
                        .lineLimit(1)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(13)
            .frame(width: 236, height: 184, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.orange.opacity(0.13) : Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.78 : 0.56))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isFocused ? Color.orange : (isSelected ? Color.orange.opacity(0.78) : (isHovered ? Color.white.opacity(0.34) : Color.white.opacity(0.12))),
                        lineWidth: isFocused ? 2 : (isSelected ? 1.5 : 1)
                    )
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focusedEntryID, equals: entry.id)
        .focusEffectDisabled()
        .onKeyPress(keys: [.return], phases: .down) { press in
            guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            viewModel.select(entry)
            onPaste(entry, press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.space) {
            viewModel.select(entry)
            viewModel.showPreviewForSelection()
            return .handled
        }
        .help("点击粘贴；⇧↵ 纯文本粘贴；Space 预览")
        .onHover { isHovering in
            isHovered = isHovering
        }
        .contextMenu {
            Button("粘贴") { onPaste(entry, false) }
            Button("纯文本粘贴") { onPaste(entry, true) }
                .disabled(!store.canPastePlainText(for: entry))
            Button(entry.isFavorite ? "取消收藏" : "收藏") { store.toggleFavorite(entry) }
            Button("预览") {
                viewModel.select(entry)
                viewModel.previewEntryID = entry.id
            }
            Menu("加入分类") {
                if store.categories.isEmpty {
                    Text("暂无分类")
                } else {
                    ForEach(store.categories) { category in
                        Button(category.name) { store.assign(entry, to: category) }
                    }
                }
            }
            Menu("移出分类") {
                ForEach(store.categories.filter { entry.categoryIDs.contains($0.id.uuidString) }) { category in
                    Button(category.name) { store.remove(entry, from: category) }
                }
            }
            Divider()
            Button("删除", role: .destructive) {
                if store.deleteWithUndo(entry) { viewModel.statusMessage = nil }
                viewModel.ensureSelection()
            }
        }
        .accessibilityLabel("\(title)，\(entry.contentType.label)，来自\(entry.sourceName)")
        .accessibilityValue(isSelected ? "已选中" : "")
        .overlay(alignment: .topTrailing) {
            if isHovered || isFocused {
                HStack(spacing: 2) {
                    Button {
                        viewModel.select(entry)
                        viewModel.showPreviewForSelection()
                    } label: { Image(systemName: "eye").frame(width: 24, height: 24) }
                    .help("预览")
                    .accessibilityLabel("预览此条目")
                    Button { store.toggleFavorite(entry) } label: {
                        Image(systemName: entry.isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(entry.isFavorite ? .pink : .primary)
                            .frame(width: 24, height: 24)
                    }
                    .help(entry.isFavorite ? "取消收藏" : "收藏")
                    .accessibilityLabel(entry.isFavorite ? "取消收藏此条目" : "收藏此条目")
                }
                .font(.system(size: 12))
                .buttonStyle(.plain)
                .padding(.horizontal, 2)
                .background(.regularMaterial, in: Capsule())
                .padding(4)
            }
        }
    }

    @ViewBuilder
    private func cardPreview(_ entry: ClipboardEntry) -> some View {
        switch entry.contentType {
        case .image, .mixed:
            let preview = viewModel.previews.preview(for: entry)
            if let image = preview.thumbnail {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, minHeight: 66, maxHeight: 66, alignment: .leading)
                    .background(Color.black.opacity(0.12))
                    .clipShape(.rect(cornerRadius: 7))
            } else {
                textPreview(preview.isReadable ? store.displayText(for: entry) : "无法读取内容")
            }
        case .fileReference:
            let preview = viewModel.previews.preview(for: entry)
            if preview.isReadable {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(preview.fileNames.enumerated()), id: \.offset) { _, name in
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .foregroundStyle(.secondary)
                            Text(name)
                                .lineLimit(1)
                        }
                    }
                    if preview.fileCount > 2 {
                        Text("+\(preview.fileCount - 2) 个文件")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            } else { textPreview("无法读取内容") }
        default:
            // The store already indexed these strings; decoding the original
            // HTML/RTF/plain-text payload on every hover is unnecessary.
            let text = store.displayText(for: entry)
            let lines = text.components(separatedBy: .newlines)
            let excerpt = lines.first == entry.title ? lines.dropFirst().joined(separator: "\n") : text
            textPreview(excerpt.isEmpty ? "\(text.count) 个字符" : excerpt)
        }
    }

    private func textPreview(_ text: String) -> some View {
        Text(text.isEmpty ? "无内容" : text)
            .font(.callout)
            .foregroundStyle(.primary)
            .lineLimit(3)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
