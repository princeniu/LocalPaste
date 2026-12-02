import AppKit

@main
struct RenderCover {
    @MainActor static func main() throws {
        try PortfolioFixture.render { fixture, directory in
            try PortfolioFixture.write(fixture.history, size: NSSize(width: 1080, height: 344),
                settling: 1, to: directory.appendingPathComponent("clipmori-real-ui.png"))
        }
        print("Rendered actual HistoryView with in-memory sample data")
    }
}
