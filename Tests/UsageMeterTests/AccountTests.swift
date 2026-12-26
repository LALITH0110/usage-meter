import Foundation
import Testing

@testable import UsageMeter

/// A temporary home folder that is removed again after the test.
final class TemporaryHome {
    let path = NSTemporaryDirectory() + "usage-meter-test-" + UUID().uuidString

    init(folders: [String] = [], files: [String] = []) throws {
        for folder in [""] + folders {
            try FileManager.default.createDirectory(atPath: "\(path)/\(folder)", withIntermediateDirectories: true)
        }
        for file in files { try write("", to: file) }
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    func write(_ text: String, to file: String, mode: Int = 0o755) throws {
        let url = URL(fileURLWithPath: "\(path)/\(file)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
}

@Suite struct FindingAccounts {
    @Test func foldersInNaturalOrder() throws {
        let home = try TemporaryHome(
            folders: [".claude", ".codex", ".claude-empty", ".codex-empty"],
            files: [
                ".claude-10/.claude.json", ".claude-2/.claude.json", ".claude-work/.claude.json", ".claude.json",
                ".codex-b/config.toml", ".codex-a/auth.json", "claude-visible/.claude.json",
            ])
        let meters = findAccounts(home: home.path, installed: { _ in true })
        #expect(
            meters.map(\.id) == [
                "claude", "claude-2", "claude-10", "claude-work", "codex", "codex-a", "codex-b", "antigravity", "grok",
            ])
        #expect(meters[0].home == nil)
        #expect(meters[1].home == "\(home.path)/.claude-2")
        #expect(meters[4].home == nil)
    }

    @Test func onlyInstalledTools() throws {
        let home = try TemporaryHome(folders: [".claude", ".codex"])
        #expect(findAccounts(home: home.path, installed: { $0 == .codex }).map(\.id) == ["codex"])
        #expect(findAccounts(home: home.path, installed: { _ in false }).isEmpty)
    }

    @Test func noNormalFolder() throws {
        let home = try TemporaryHome(files: [".claude-work/.claude.json"])
        #expect(findAccounts(home: home.path, installed: { $0 == .claude }).map(\.id) == ["claude-work"])
    }

    @Test func aLinkIsNotAnotherAccount() throws {
        let home = try TemporaryHome(folders: [".claude"], files: [".claude/.claude.json", ".claude-work/.claude.json"])
        for (link, folder) in [(".claude-a", ".claude"), (".claude-z", ".claude-work")] {
            try FileManager.default.createSymbolicLink(atPath: "\(home.path)/\(link)", withDestinationPath: "\(home.path)/\(folder)")
        }
        #expect(findAccounts(home: home.path, installed: { $0 == .claude }).map(\.id) == ["claude", "claude-work"])
    }

    @Test func otherCharactersInNames() throws {
        let home = try TemporaryHome(files: [".claude-a b/.claude.json", ".claude-a.b/.claude.json"])
        #expect(findAccounts(home: home.path, installed: { $0 == .claude }).map(\.id) == ["claude-a-b", "claude-a-b-2"])
    }
}

@Suite struct AccountsFile {
    func problem(_ text: String) -> String? {
        do {
            _ = try readAccounts(Data(text.utf8), home: "/home/me")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @Test func good() throws {
        let text = """
            {"accounts": [
              {"name": "work", "tool": "claude", "folder": "~/.claude-work/"},
              {"name": "grok", "tool": "grok", "folder": "ignored"},
              {"name": "personal", "tool": "claude"},
              {"name": "same", "tool": "claude", "folder": "~/.claude"},
              {"name": "codex_2", "tool": "codex", "folder": "/opt/codex"}
            ]}
            """
        let meters = try readAccounts(Data(text.utf8), home: "/home/me")
        #expect(meters.map(\.id) == ["work", "grok", "personal", "same", "codex_2"])
        #expect(meters.map(\.provider) == [.claude, .grok, .claude, .claude, .codex])
        #expect(meters.map(\.home) == ["/home/me/.claude-work", nil, nil, nil, "/opt/codex"])
    }

    @Test func unknownToolIsSkipped() throws {
        let text = #"{"accounts": [{"name": "a", "tool": "other"}, {"name": "a", "tool": "grok"}]}"#
        #expect(try readAccounts(Data(text.utf8)).map(\.provider) == [.grok])
    }

    @Test func wrong() {
        #expect(problem("{") == "not valid JSON")
        #expect(problem("[]") == "it needs an \"accounts\" list")
        #expect(problem(#"{"accounts": [{"name": "a"}]}"#) == "account 1 has no tool")
        #expect(
            problem(#"{"accounts": [{"name": "a", "tool": "claude", "folder": "b"}]}"#)
                == "the folder of a must start with ~/ or /")
        #expect(
            problem(#"{"accounts": [{"name": "a", "tool": "grok"}, {"name": "a", "tool": "codex"}]}"#)
                == "the name a is used twice")
    }

    @Test(arguments: ["", "-a", "_a", "a b", "é", "a\\n", String(repeating: "a", count: 49)])
    func wrongName(name: String) {
        #expect(
            problem(#"{"accounts": [{"name": "\#(name)", "tool": "grok"}]}"#)
                == "account 1 needs a name of 1 to 48 letters, digits, _ or -")
    }

    @Test func longestName() {
        #expect(problem(#"{"accounts": [{"name": "\#(String(repeating: "a", count: 48))", "tool": "grok"}]}"#) == nil)
    }

    @Test func place() {
        #expect(accountsFile(home: "/home/me", config: nil) == "/home/me/.config/agent-accounts.json")
        #expect(accountsFile(home: "/home/me", config: "") == "/home/me/.config/agent-accounts.json")
        #expect(accountsFile(home: "/home/me", config: "/etc/me") == "/etc/me/agent-accounts.json")
    }

    @Test func fallsBackToTheAutomaticList() throws {
        let home = try TemporaryHome(folders: [".claude"])
        func load() -> (meters: [Meter], problem: String?) {
            loadAccounts(home: home.path, file: "\(home.path)/accounts.json", installed: { $0 == .claude })
        }
        #expect(load().meters.map(\.id) == ["claude"])
        #expect(load().problem == nil)

        try home.write("nope", to: "accounts.json")
        #expect(load().meters.map(\.id) == ["claude"])
        #expect(load().problem == "agent-accounts.json ignored: not valid JSON")

        try home.write("{}", to: "accounts.json", mode: 0o000)
        #expect(load().meters.map(\.id) == ["claude"])
        #expect(load().problem == "agent-accounts.json ignored: it can't be read")

        try FileManager.default.removeItem(atPath: "\(home.path)/accounts.json")
        try home.write(#"{"accounts": [{"name": "mine", "tool": "claude"}]}"#, to: "accounts.json")
        #expect(load().meters.map(\.id) == ["mine"])
        #expect(load().problem == nil)
    }
}

@Suite struct FindingCommands {
    @Test func searchPathHasExistingFoldersOnce() throws {
        let home = try TemporaryHome(folders: [
            "tools", ".local/bin", ".nvm/versions/node/v9.1.0/bin", ".nvm/versions/node/v22.3.0/bin", ".nvm/versions/node/v18.0.0/bin",
        ])
        let folders = searchPath(home: home.path, inherited: "\(home.path)/tools:\(home.path)/missing:relative::/usr/bin")
        #expect(
            folders.filter { $0.hasPrefix(home.path) }.map { $0.dropFirst(home.path.count + 1) } == [
                "tools", ".local/bin", ".nvm/versions/node/v22.3.0/bin", ".nvm/versions/node/v18.0.0/bin",
                ".nvm/versions/node/v9.1.0/bin",
            ])
        #expect(folders.filter { $0 == "/usr/bin" }.count == 1)
        #expect(folders.contains("/bin"))
        #expect(!folders.contains("relative"))
    }

    @Test func firstExecutableWins() throws {
        let home = try TemporaryHome(folders: ["a/claude"])
        try home.write("", to: "b/claude", mode: 0o644)
        try home.write("", to: "c/claude")
        try home.write("", to: "d/claude")
        let folders = ["a", "b", "c", "d"].map { "\(home.path)/\($0)" }
        #expect(tool("claude", in: folders) == "\(home.path)/c/claude")
        #expect(tool("codex", in: folders) == nil)
    }
}
