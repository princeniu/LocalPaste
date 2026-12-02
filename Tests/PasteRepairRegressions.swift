import AppKit

@MainActor func testPasteRepairs() throws {
    let store = try makeStore()
    let board = namedBoard()
    defer { board.releaseGlobally() }
    let entry = add(store, "selected fixture")
    let target = NSRunningApplication.current
    let targetPID = target.processIdentifier
    let ownPID = targetPID + 10_000
    let otherPID = targetPID + 20_000
    var frontmost: pid_t? = targetPID
    var terminated = false
    var trusted = true
    var callbacks: [() -> Void] = []
    var activations = 0, sent = 0
    var feedback = ""
    var automaticPasteSteps: [String] = []
    var clipboardAtPanelDismissal: String?
    let dismissPanel = {
        clipboardAtPanelDismissal = board.string(forType: .string)
        automaticPasteSteps.append("dismiss panel")
    }
    var environment = PasteCoordinator.Environment()
    environment.pasteboard = board
    environment.frontmostPID = { frontmost }
    environment.currentApplicationPID = { ownPID }
    environment.isTerminated = { _ in terminated }
    environment.canPostEvents = { trusted }
    environment.activate = { application in
        activations += 1
        automaticPasteSteps.append("activate target")
        frontmost = application.processIdentifier
    }
    environment.schedule = { callbacks.append($0) }
    environment.sendCommandV = {
        sent += 1
        automaticPasteSteps.append("send shortcut")
        return true
    }
    let coordinator = PasteCoordinator(environment: environment)

    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target,
                      prepareForAutomaticPaste: dismissPanel) { feedback = $0 }
    try check(callbacks.count == 1 && activations == 1 && board.string(forType: .string) == "selected fixture",
              "current destination accepts the selected clip")
    try check(clipboardAtPanelDismissal == "selected fixture" && automaticPasteSteps == ["dismiss panel", "activate target"],
              "dismiss the history panel after copying and before activating the target")
    callbacks.removeFirst()()
    try check(sent == 1 && !coordinator.isPasting && automaticPasteSteps.last == "send shortcut",
              "send the shortcut once after the panel dismisses and the target activates")

    write(board, text: "keep before app switch")
    let beforeSwitch = board.changeCount
    frontmost = otherPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == beforeSwitch && activations == 1 && callbacks.isEmpty && feedback.contains("当前应用已改变"),
              "changed destination is rejected without replacing the clipboard or activating the old app")

    frontmost = nil
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == beforeSwitch && callbacks.isEmpty && feedback.contains("无法确认"),
              "unknown foreground preserves the clipboard and sends nothing")

    terminated = true
    frontmost = targetPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == beforeSwitch && activations == 1 && feedback.contains("已退出"),
              "terminated destination preserves the clipboard")
    terminated = false

    frontmost = ownPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(activations == 2 && callbacks.count == 1 && frontmost == targetPID,
              "returning from the app's own menu can reactivate the remembered destination")
    callbacks.removeFirst()()
    try check(sent == 2, "returning from the app's own menu pastes into the remembered destination")

    frontmost = nil
    automaticPasteSteps.removeAll()
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: nil,
                      prepareForAutomaticPaste: dismissPanel) { feedback = $0 }
    try check(board.string(forType: .string) == "selected fixture" && activations == 2 && callbacks.isEmpty && feedback.contains("按 ⌘V"),
              "missing destination safely degrades to manual copy without activation or a key")

    trusted = false
    frontmost = targetPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target,
                      prepareForAutomaticPaste: dismissPanel) { feedback = $0 }
    try check(board.string(forType: .string) == "selected fixture" && callbacks.isEmpty && feedback.contains("需要辅助功能"),
              "untrusted valid destination retains the manual-copy fallback")
    try check(automaticPasteSteps.isEmpty, "manual-copy fallbacks leave the panel available for feedback")
    write(board, text: "keep before untrusted stale request")
    let beforeUntrusted = board.changeCount
    frontmost = otherPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == beforeUntrusted,
              "stale untrusted request does not replace the clipboard or request permission")
    trusted = true
    frontmost = targetPID
    coordinator.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(callbacks.count == 1, "the next paste sees newly granted event access in the same running app")
    callbacks.removeFirst()()
    try check(sent == 3, "granting access resumes automatic paste without relaunching")
    let afterGrant = board.changeCount

    let emptyHTML = StoredPasteboardPayload(
        items: [.init(representations: [.init(uti: "public.html", data: Data("<img src='missing.png'>".utf8), stringValue: nil, filePath: nil)])],
        plainText: "", displayText: "HTML", contentType: "html", filePaths: [])
    let emptyEntry = store.addEntry(payload: emptyHTML, sourceBundleIdentifier: "synthetic.test", sourceName: "人工样例", title: "image only HTML")!
    frontmost = targetPID
    coordinator.paste(entry: emptyEntry, plainTextOnly: true, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == afterGrant && callbacks.isEmpty && feedback.contains("没有可提取的文字"),
              "empty derived text cannot erase the clipboard through plain paste")

    let whitespaceEntry = add(store, "  \n")
    coordinator.paste(entry: whitespaceEntry, plainTextOnly: true, targetApplication: target) { feedback = $0 }
    try check(board.string(forType: .string) == "  \n" && callbacks.count == 1,
              "explicit whitespace text remains a valid plain paste")
    callbacks.removeFirst()()

    var foregroundReads = 0
    environment.frontmostPID = {
        foregroundReads += 1
        return foregroundReads == 1 ? targetPID : otherPID
    }
    let switching = PasteCoordinator(environment: environment)
    write(board, text: "keep during clipboard snapshot")
    let beforeSnapshot = board.changeCount
    let activationsBeforeSnapshot = activations
    switching.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.changeCount == beforeSnapshot && activations == activationsBeforeSnapshot && callbacks.isEmpty,
              "destination change during preparation is rejected before clipboard replacement")

    foregroundReads = 0
    environment.frontmostPID = {
        foregroundReads += 1
        if foregroundReads == 2 { write(board, text: "new copy during preparation") }
        return targetPID
    }
    let copying = PasteCoordinator(environment: environment)
    copying.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    try check(board.string(forType: .string) == "new copy during preparation" && callbacks.isEmpty && feedback.contains("取消"),
              "a new copy during preparation is preserved instead of overwritten")

    environment.frontmostPID = { frontmost }
    frontmost = targetPID
    let delayed = PasteCoordinator(environment: environment)
    delayed.paste(entry: entry, plainTextOnly: false, targetApplication: target) { feedback = $0 }
    frontmost = otherPID
    let sentBeforeSwitch = sent
    callbacks.removeFirst()()
    try check(sent == sentBeforeSwitch && !delayed.isPasting && feedback.contains("按 ⌘V"),
              "destination change after copy prevents the queued paste key")
}
