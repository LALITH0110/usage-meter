import SwiftUI

let helpText = """
    usage: UsageMeter [option]

      (no option)             show the meter in the menu bar
      --demo                  show made-up accounts and run no tools
      --snapshot FILE         draw the panel with made-up accounts into a PNG
      --snapshot FILE --dark  the same in dark mode
      --print                 check the real accounts once and print their limits
      --help                  show this text
    """

let noAccounts = """
    No accounts found. Install Claude Code, Codex, Antigravity or Grok and sign in, \
    or list your accounts in \(short(accountsFile())). Then open Usage Meter again.
    """

enum Command: Equatable {
    case app, demo, print, help
    case snapshot(String, dark: Bool)

    init?(_ arguments: [String]) {
        switch arguments {
        case []: self = .app
        case ["--demo"]: self = .demo
        case ["--print"]: self = .print
        case ["--help"], ["-h"]: self = .help
        default:
            let rest = arguments.filter { $0 != "--dark" }
            guard rest.count == 2, rest[0] == "--snapshot", !rest[1].hasPrefix("-") else { return nil }
            self = .snapshot(rest[1], dark: rest != arguments)
        }
    }
}

/// Whether this process may show the menu bar icon. If not, the right copy is running or on its way.
@MainActor func ownsTheIcon() -> Bool {
    guard let id = Bundle.main.bundleIdentifier else {
        complain("Build the app with ./build.sh and open that")
        return false
    }
    // macOS 26 files an icon under the app that started the program. Started from a terminal, it would count
    // as the terminal's icon, and stay hidden from then on if the terminal may not show one.
    if getppid() != 1 {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [Bundle.main.bundlePath, "--args"] + CommandLine.arguments.dropFirst()
        try? open.run()
        open.waitUntilExit()
        return false
    }
    // Two copies would fight over one icon, and macOS would remove both.
    if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) { return false }
    // An icon that was dragged off the menu bar comes back when the app is opened again.
    for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("NSStatusItem Visible") {
        UserDefaults.standard.removeObject(forKey: key)
    }
    return true
}

func complain(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

@main
enum Main {
    @MainActor static func main() {
        switch Command(Array(CommandLine.arguments.dropFirst())) {
        case .app, .demo:
            if ownsTheIcon() { UsageMeterApp.main() }
        case .print:
            printLimits()
        case .help:
            print(helpText)
        case .snapshot(let file, let dark):
            do {
                try snapshot(to: file, dark: dark)
            } catch {
                complain("could not write \(file): \(error.localizedDescription)")
                exit(1)
            }
        case nil:
            complain(helpText)
            exit(2)
        }
    }
}

struct UsageMeterApp: App {
    @State private var model: Model

    init() {
        let model = Model(demo: CommandLine.arguments.contains("--demo"))
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
        } label: {
            Image(nsImage: model.glyph).accessibilityLabel("Usage Meter")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor func printLimits() {
    let model = Model()
    if let problem = model.problem { complain(problem) }
    if model.meters.isEmpty { print(noAccounts) }
    model.tick(force: true)
    while model.meters.contains(where: \.refreshing) { RunLoop.main.run(until: Date() + 0.05) }
    for line in model.meters.flatMap({ $0.report(at: Date()) }) { print(line) }
}
