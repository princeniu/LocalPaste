import AppKit
import SwiftUI

@main
struct RenderDemo {
    @MainActor static func main() throws {
        try PortfolioFixture.render { fixture, directory in
            let output = directory.appendingPathComponent("demo-frames", isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let texts = [
                ["随手复制，随时找回。", "浏览之前复制的内容", "输入关键词", "输入关键词", "找到需要的内容", "预览完整内容", "收藏常用内容", "拾贴 · Clipmori"],
                ["Copy now. Find it later.", "Browse earlier clips", "Search your history", "Search your history", "Find the clip you need", "Preview the full content", "Keep favorites close", "Clipmori"]
            ]
            for (language, captions) in zip(["zh", "en"], texts) {
                for (step, title) in captions.enumerated() {
                    let model = fixture.model
                    model.filter = step == 6 ? .favorites : .all
                    switch step {
                    case 2: model.query = "A"
                    case 3: model.query = "App"
                    case 4, 5: model.query = "Apple"
                    default: model.query = ""
                    }
                    model.ensureSelection()
                    guard let selected = model.selectedEntry,
                          !(step == 4 || step == 5) || selected.title == "Apple Design Resources",
                          step != 6 || (model.visibleEntries.count == 1 && selected.isFavorite) else {
                        throw PortfolioRenderError.missingScene(step)
                    }
                    let scene = DemoScene(fixture: fixture, title: title, language: language, step: step,
                        preview: step == 5 ? selected : nil)
                    try PortfolioFixture.write(scene, size: NSSize(width: 960, height: 540), settling: 0.15,
                        to: output.appendingPathComponent(String(format: "%@-%02d.png", language, step)))
                }
            }
        }
        print("Rendered bilingual demo scenes from actual HistoryView and PreviewView")
    }
}

struct DemoScene: View {
 let fixture: PortfolioFixture
 let title: String
 let language: String
 let step: Int
 let preview: ClipboardEntry?
 var body: some View {
  ZStack {
   LinearGradient(colors: [Color(red: 0.99, green: 0.98, blue: 0.96), Color(red: 1, green: 0.9, blue: 0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
   VStack(alignment: .leading, spacing: 0) {
    HStack(spacing: 9) {
     Image(nsImage: AppBrand.icon).resizable().frame(width: 30, height: 30)
     Text("拾贴 · Clipmori").font(.system(size: 18, weight: .semibold))
     Spacer()
     Text("macOS · " + (language == "zh" ? "开源" : "Open source")).font(.system(size: 13)).foregroundStyle(.secondary)
    }
    .padding(.bottom, 14)
    Text(title).font(.system(size: 34, weight: .bold)).foregroundStyle(Color(red: 0.1, green: 0.12, blue: 0.13))
    Text(language == "zh" ? "原生 macOS 剪贴板历史工具" : "A native macOS clipboard history app")
     .font(.system(size: 16)).foregroundStyle(.secondary).padding(.top, 6)
    Spacer(minLength: 10)
    Group {
     if let preview {
      PreviewView(entry: preview).frame(width: 680, height: 420).scaleEffect(0.68).frame(width: 820, height: 286)
     } else {
      fixture.history
       .frame(width: 1080, height: 344).scaleEffect(0.76).frame(width: 820, height: 262)
     }
    }.shadow(color: .black.opacity(0.12), radius: 12, y: 8)
    Spacer(minLength: 10)
    HStack {
     Text(step == 7 ? "github.com/princeniu/LocalPaste" : (language == "zh" ? "真实界面 · 示例数据" : "Actual interface · Sample data"))
     Spacer()
     Text(String(format: "%02d / 08", step + 1))
    }.font(.system(size: 12)).foregroundStyle(.secondary)
   }.padding(.horizontal, 70).padding(.vertical, 28)
  }.frame(width: 960, height: 540).environment(\.colorScheme, .light)
 }
}
