import AppKit
import CoreGraphics

enum PastePermission {
    static func isGranted() -> Bool { CGPreflightPostEventAccess() }

    @MainActor
    static func request() {
        guard !isGranted(), !CGRequestPostEventAccess() else { return }
        if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }
}
