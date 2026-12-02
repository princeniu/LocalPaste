import SwiftUI

@main
struct LocalPasteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { appDelegate.settingsView }
        .commands {
            CommandGroup(after: .appSettings) {
                Button("打开历史") { appDelegate.showHistory() }
            }
        }
    }
}
