import SwiftUI

// NSHomeDirectory ignores HOME, but the tools follow it.
let home = ProcessInfo.processInfo.environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()

enum Provider: String, CaseIterable {
    case claude, codex, antigravity, grok

    var name: String { rawValue.capitalized }

    var tool: String { self == .antigravity ? "agy" : rawValue }

    var color: Color {
        switch self {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(red: 0.58, green: 0.52, blue: 1.0)
        case .antigravity: Color(red: 0.30, green: 0.58, blue: 0.98)
        case .grok: Color(white: 0.62)
        }
    }
}

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func isFolder(_ path: String) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
}

func names(in folder: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
}

func short(_ path: String) -> String {
    path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

// Apps opened from the Finder don't get the shell's PATH, so look in the usual install folders too.
func searchPath(home: String = home, inherited: String? = ProcessInfo.processInfo.environment["PATH"]) -> [String] {
    let usual = [
        "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "\(home)/.claude/local",
        "\(home)/.grok/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.asdf/shims",
        "\(home)/.local/share/mise/shims", "\(home)/Library/pnpm", "\(home)/.nix-profile/bin",
        "\(home)/.local/share/fnm/aliases/default/bin", "\(home)/Library/Application Support/fnm/aliases/default/bin",
    ]
    let nvm = "\(home)/.nvm/versions/node"
    let versions = names(in: nvm).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    let all =
        (inherited ?? "").split(separator: ":").map(String.init) + usual + versions.map { "\(nvm)/\($0)/bin" }
        + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    var seen: Set<String> = []
    return all.filter { $0.hasPrefix("/") && isFolder($0) && seen.insert($0).inserted }
}

func tool(_ name: String, in folders: [String] = searchPath()) -> String? {
    folders.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) && !isFolder($0) }
}

func findAccounts(home: String = home, installed: (Provider) -> Bool = { tool($0.tool) != nil }) -> [Meter] {
    var meters: [Meter] = []
    func add(_ provider: Provider, normal: String, marks: [String]) {
        // A link to an account is not another account.
        var seen: Set<String> = []
        func isNew(_ folder: String) -> Bool {
            seen.insert(URL(fileURLWithPath: "\(home)/\(folder)").resolvingSymlinksInPath().path).inserted
        }
        if isFolder("\(home)/\(normal)"), isNew(normal) {
            meters.append(Meter(id: String(normal.dropFirst()), provider: provider, home: nil))
        }
        let others = names(in: home).filter { name in
            name != normal && name.hasPrefix(normal)
                && marks.contains { FileManager.default.fileExists(atPath: "\(home)/\(name)/\($0)") }
        }
        for folder in others.sorted(by: { $0.compare($1, options: .numeric) == .orderedAscending }) where isNew(folder) {
            let name = String(folder.dropFirst()).replacing(#/[^A-Za-z0-9_\-]/#, with: "-")
            var id = name
            var copy = 2
            while meters.contains(where: { $0.id == id }) {
                id = "\(name)-\(copy)"
                copy += 1
            }
            meters.append(Meter(id: id, provider: provider, home: "\(home)/\(folder)"))
        }
    }
    for provider in Provider.allCases where installed(provider) {
        switch provider {
        case .claude: add(.claude, normal: ".claude", marks: [".claude.json"])
        case .codex: add(.codex, normal: ".codex", marks: ["auth.json", "config.toml"])
        case .antigravity, .grok: meters.append(Meter(id: provider.rawValue, provider: provider, home: nil))
        }
    }
    return meters
}

func accountsFile(home: String = home, config: String? = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]) -> String {
    let folder = config.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "\(home)/.config"
    return "\(folder)/agent-accounts.json"
}

func readAccounts(_ data: Data, home: String = home) throws -> [Meter] {
    guard let file = try? JSONSerialization.jsonObject(with: data) else { throw Failure(message: "not valid JSON") }
    guard let entries = (file as? [String: Any])?["accounts"] as? [[String: Any]] else {
        throw Failure(message: "it needs an \"accounts\" list")
    }
    var meters: [Meter] = []
    for (i, entry) in entries.enumerated() {
        guard let tool = entry["tool"] as? String else { throw Failure(message: "account \(i + 1) has no tool") }
        guard let provider = Provider(rawValue: tool) else { continue }
        guard let name = entry["name"] as? String, name.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9_\-]{0,47}/#) != nil else {
            throw Failure(message: "account \(i + 1) needs a name of 1 to 48 letters, digits, _ or -")
        }
        guard !meters.contains(where: { $0.id == name }) else { throw Failure(message: "the name \(name) is used twice") }
        var folder: String?
        if provider == .claude || provider == .codex, let value = entry["folder"] {
            guard let text = value as? String, text.hasPrefix("~/") || text.hasPrefix("/") else {
                throw Failure(message: "the folder of \(name) must start with ~/ or /")
            }
            let path = ((text.hasPrefix("~") ? home + text.dropFirst() : text) as NSString).standardizingPath
            // The normal folder must run without the variable that points to it.
            if path != ("\(home)/.\(tool)" as NSString).standardizingPath { folder = path }
        }
        meters.append(Meter(id: name, provider: provider, home: folder))
    }
    return meters
}

func loadAccounts(
    home: String = home, file: String = accountsFile(), installed: (Provider) -> Bool = { tool($0.tool) != nil }
) -> (meters: [Meter], problem: String?) {
    var problem: String?
    if FileManager.default.fileExists(atPath: file) {
        do {
            guard let data = FileManager.default.contents(atPath: file) else { throw Failure(message: "it can't be read") }
            return (try readAccounts(data, home: home), nil)
        } catch {
            problem = "agent-accounts.json ignored: \(error.localizedDescription)"
        }
    }
    return (findAccounts(home: home, installed: installed), problem)
}
