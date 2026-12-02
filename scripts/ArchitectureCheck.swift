import Foundation
import SwiftParser
import SwiftSyntax

// Use the parser bundled with Xcode. Comments and string contents do not introduce type dependencies.
struct Source {
    let url: URL
    let module: String
    let identifiers: Set<String>
    let declarations: Set<String>

    init(_ url: URL) throws {
        self.url = url
        let tree = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        guard !tree.hasError else { fail("Cannot parse \(url.lastPathComponent)") }
        let stem = url.deletingPathExtension().lastPathComponent
        module = String(stem.prefix { $0 != "+" })
        identifiers = Set(tree.tokens(viewMode: .sourceAccurate).compactMap { token in
            if case let .identifier(name) = token.tokenKind { return name }
            return nil
        })
        declarations = Self.declarations(in: tree.statements)
    }

    private static func declarations(in items: CodeBlockItemListSyntax) -> Set<String> {
        var result = Set<String>()
        for item in items {
            switch item.item.kind {
            case .actorDecl, .classDecl, .enumDecl, .protocolDecl, .structDecl, .typeAliasDecl:
                if let decl = item.item.asProtocol(NamedDeclSyntax.self) { result.insert(decl.name.text) }
            case .ifConfigDecl:
                for clause in item.item.cast(IfConfigDeclSyntax.self).clauses {
                    if let block = clause.elements?.as(CodeBlockItemListSyntax.self) {
                        result.formUnion(declarations(in: block))
                    }
                }
            default: break
            }
        }
        return result
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
guard !paths.isEmpty else { fail("No production Swift sources in \(root.path)") }
let sources = try paths.sorted().map { try Source(root.appendingPathComponent($0)) }
var owners: [String: String] = [:]
var identifiers: [String: Set<String>] = [:]
for source in sources {
    identifiers[source.module, default: []].formUnion(source.identifiers)
    for name in source.declarations {
        if let owner = owners[name], owner != source.module {
            fail("Ambiguous top-level type \(name) in \(owner) and \(source.module)")
        }
        owners[name] = source.module
    }
}
let graph = identifiers.mapValues { names in Set(names.compactMap { owners[$0] }) }
var checked = Set<String>()
func visit(_ module: String, path: [String]) {
    if path.contains(module) { fail("Dependency cycle: " + (path + [module]).joined(separator: " -> ")) }
    guard checked.insert(module).inserted else { return }
    for dependency in graph[module, default: []].subtracting([module]).sorted() {
        visit(dependency, path: path + [module])
    }
}
for module in graph.keys.sorted() { visit(module, path: []) }

let boundaries: [String: Set<String>] = [
    "SwiftData": ["ClipboardStore", "ClipboardPersistence", "ClipboardModels"],
    "ModelContext": ["ClipboardStore", "ClipboardPersistence"],
    "modelContext": ["ClipboardStore", "ClipboardPersistence"],
    "mainContext": ["ClipboardStore", "ClipboardPersistence"],
    "commitHistoryChanges": ["ClipboardStore"],
    "AXIsProcessTrusted": ["PastePermission"],
    "AXIsProcessTrustedWithOptions": ["PastePermission"],
    "CGPreflightPostEventAccess": ["PastePermission"],
    "CGRequestPostEventAccess": ["PastePermission"],
    "RegisterEventHotKey": ["GlobalShortcutManager"],
    "SMAppService": ["LoginItemManager"]
]
for (module, names) in identifiers {
    for (api, allowed) in boundaries where names.contains(api) && !allowed.contains(module) {
        fail("\(module) uses \(api) outside its owner: \(allowed.sorted().joined(separator: ", "))")
    }
}

func dependencies(of module: String) -> Set<String> {
    var visited = Set<String>()
    var pending = [module]
    while let next = pending.popLast() {
        if visited.insert(next).inserted { pending.append(contentsOf: graph[next, default: []]) }
    }
    return visited
}
for root in ["ClipboardStore", "ClipboardBackup", "ClipboardMonitor", "PasteCoordinator", "HistoryViewModel"] {
    guard graph[root] != nil else { fail("Unknown architecture root: \(root)") }
    for module in dependencies(of: root) where identifiers[module, default: []].contains("SwiftUI") {
        fail("\(root) depends on the SwiftUI implementation in \(module)")
    }
}
if dependencies(of: "PasteCoordinator").contains("ClipboardStore") {
    fail("Pasting must be possible from an entry without the history store")
}

// Compile each unit with only its declared dependency closure. This also checks member
// lookup, inferred types, cross-file functions and extensions which tokens alone can miss.
if CommandLine.arguments.contains("--compile") {
    guard let sdk = ProcessInfo.processInfo.environment["SDKROOT"] else { fail("Missing macOS SDK") }
    for module in graph.keys.sorted() {
        let closure = dependencies(of: module)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck", "-parse-as-library", "-module-name", "LocalPaste",
            "-I", sdk + "/usr/include/libxml2"] + sources.filter { closure.contains($0.module) }.map { $0.url.path }
        try compiler.run()
        compiler.waitUntilExit()
        if compiler.terminationStatus != 0 { fail("\(module) cannot compile within its declared dependencies") }
    }
}

if CommandLine.arguments.contains("--graph") {
    print("flowchart TD")
    for module in graph.keys.sorted() {
        print("    \(module)")
        for target in graph[module, default: []].subtracting([module]).sorted() { print("    \(module) --> \(target)") }
    }
} else {
    print("Architecture checks passed for \(sources.count) Swift files in \(graph.count) logical modules")
}
