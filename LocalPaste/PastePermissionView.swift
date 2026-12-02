import AppKit
import SwiftUI

struct PastePermissionView: View {
    let allowsRequests: Bool

    var body: some View {
        // System Settings can change the grant while this view stays visible.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            if PastePermission.isGranted() {
                Label("已允许自动粘贴", systemImage: "checkmark.circle.fill")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("此副本需要辅助功能权限", systemImage: "hand.raised")
                        Spacer()
                        Button("前往授权") { PastePermission.request() }
                            .disabled(!allowsRequests)
                    }
                    let app = Bundle.main.bundleURL
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([app])
                    } label: {
                        Label(app.path, systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("在访达中显示当前运行的应用：\(app.path)")
                }
            }
        }
    }
}
