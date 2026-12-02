import Foundation
import AppKit
import Combine

@MainActor
final class ClipboardMonitor {
    private let capture: CapturePreferences
    private let store: ClipboardStore
    private let pasteboard: NSPasteboard
    private let frontmostApplication: () -> NSRunningApplication?
    private var pauseObservation: AnyCancellable?
    private var timer: Timer?
    private var lastChangeCount: Int?
    private var ignoredChangeCountUpperBound: Int?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var sourcePID: pid_t?

    init(store: ClipboardStore, capture: CapturePreferences, pasteboard: NSPasteboard = .general,
         frontmostApplication: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }) {
        self.capture = capture
        self.store = store
        self.pasteboard = pasteboard
        self.frontmostApplication = frontmostApplication
        // This publisher delivers synchronously, before another poll can accept paused content.
        pauseObservation = capture.$isPaused.removeDuplicates().sink { [weak self] _ in
            self?.resetBaseline()
        }
    }

    private func resetBaseline() {
        lastChangeCount = pasteboard.changeCount
        sourcePID = frontmostApplication()?.processIdentifier
        ignoredChangeCountUpperBound = nil
    }

    func start() {
        guard timer == nil else { return }
        resetBaseline()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Changes spanning an app transition have ambiguous provenance: discard them.
                    self?.resetBaseline()
                }
            }
            workspaceObservers.append(observer)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
    }

    func suppressChangeCount(upTo changeCount: Int) {
        if let current = ignoredChangeCountUpperBound {
            ignoredChangeCountUpperBound = max(current, changeCount)
        } else {
            ignoredChangeCountUpperBound = changeCount
        }
    }

    func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        if let ignoredChangeCountUpperBound {
            if changeCount <= ignoredChangeCountUpperBound {
                if changeCount == ignoredChangeCountUpperBound {
                    self.ignoredChangeCountUpperBound = nil
                }
                return
            }
            self.ignoredChangeCountUpperBound = nil
        }
        guard !capture.isPaused else { return }
        let source = frontmostApplication()
        guard source?.processIdentifier == sourcePID else {
            sourcePID = source?.processIdentifier
            return
        }
        let bundleIdentifier = source?.bundleIdentifier ?? ""
        guard !capture.isExcluded(bundleIdentifier: source?.bundleIdentifier) else { return }
        let payload: StoredPasteboardPayload
        do {
            guard let captured = try PasteboardCodec.read(from: pasteboard) else { return }
            payload = captured
        } catch {
            store.lastErrorMessage = error.localizedDescription
            return
        }
        guard pasteboard.changeCount == changeCount,
              frontmostApplication()?.processIdentifier == source?.processIdentifier else { return }

        let sourceName = source?.localizedName ?? "未知应用"
        store.addEntry(
            payload: payload,
            sourceBundleIdentifier: bundleIdentifier,
            sourceName: sourceName,
            title: payload.historyTitle
        )
    }
}
