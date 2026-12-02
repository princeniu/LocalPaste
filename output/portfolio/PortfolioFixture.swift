import AppKit
import SwiftData
import SwiftUI

enum PortfolioRenderError: Error {
    case sampleHistory(String)
    case missingScene(Int)
}

/// Synthetic presentation data for the cover and bilingual scene renderers.
@MainActor
struct PortfolioFixture {
    let model: HistoryViewModel
    let capture: CapturePreferences

    var history: HistoryView {
        HistoryView(viewModel: model, capture: capture, onPaste: { _, _ in }, onClose: {}, onSettings: {})
    }

    static func render(_ scenes: (PortfolioFixture, URL) throws -> Void) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .aqua)
        let iconURL = URL(fileURLWithPath: "LocalPaste/Assets.xcassets/BrandIcon.imageset/brand-icon@2x.png")
        guard let icon = NSImage(contentsOf: iconURL) else { throw CocoaError(.fileReadCorruptFile) }
        icon.setName("BrandIcon")
        let container = try ModelContainer(for: ClipboardPersistence.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let suite = "ClipmoriPortfolio.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipboardStore(modelContainer: container, defaults: defaults)
        let samples = [
            ("A little less friction.", "Small tools. Thoughtful details.\nMake room for the work that matters.", "备忘录"),
            ("周五设计回顾", "检查搜索与键盘操作\n整理界面细节\n记录下一次迭代的想法", "备忘录"),
            ("Apple Design Resources", "https://developer.apple.com/design/resources/", "Safari"),
            ("灵感，随手留下。", "好的想法不必一次写完。\n先复制下来，需要时再找回。", "TextEdit")
        ]
        for (title, body, source) in samples {
            let text = StoredPasteboardRepresentation(uti: PasteboardFormat.utf8.rawValue,
                data: Data(body.utf8), stringValue: body, filePath: nil)
            let payload = StoredPasteboardPayload(items: [.init(representations: [text])],
                plainText: body, displayText: body, contentType: ClipboardContentType.text.rawValue, filePaths: [])
            guard store.addEntry(payload: payload, sourceBundleIdentifier: "portfolio.sample",
                sourceName: source, title: title) != nil else {
                throw PortfolioRenderError.sampleHistory(store.lastErrorMessage ?? title)
            }
        }
        guard store.addCategory(named: "工作") != nil, store.addCategory(named: "灵感") != nil,
              store.entries.count == samples.count, let favorite = store.entries.last,
              favorite.title == samples.first?.0 else {
            throw PortfolioRenderError.sampleHistory(store.lastErrorMessage ?? "seed data")
        }
        store.toggleFavorite(favorite)
        guard favorite.isFavorite else { throw PortfolioRenderError.sampleHistory("favorite") }
        let fixture = PortfolioFixture(model: HistoryViewModel(store: store), capture: CapturePreferences(defaults: defaults))
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "output/portfolio", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try scenes(fixture, output)
    }

    static func write<Content: View>(_ content: Content, size: NSSize, settling: TimeInterval, to url: URL) throws {
        let view = NSHostingView(rootView: content)
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.frame = frame
        view.layoutSubtreeIfNeeded()
        try withExtendedLifetime(window) {
            RunLoop.main.run(until: Date().addingTimeInterval(settling))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: url, options: .atomic)
        }
    }
}
