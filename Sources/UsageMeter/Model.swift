import AppKit
import Observation

// Claude Code refetches usage at most once a minute per account; polling faster only returns its cache.
let pollInterval: TimeInterval = 60
let tickInterval: TimeInterval = 10

struct Meter: Identifiable {
    let id: String
    let provider: Provider
    var home: String?
    var reading: Reading?
    var error: String?
    var refreshing = false
    var lastAttempt: Date?

    var launch: String {
        guard provider == .claude || provider == .codex else { return provider.tool }
        let variable = provider == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"
        guard let home else { return "env -u \(variable) \(provider.tool)" }
        let plain = short(home).wholeMatch(of: #/[\w~\/.@%+,:\-]+/#) != nil
        let folder = plain ? short(home) : "'" + home.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "\(variable)=\(folder) \(provider.tool)"
    }

    func visibleLimits(at now: Date, expanded: Bool) -> [Limit] {
        let limits = reading?.limits ?? []
        if expanded { return limits }
        if provider == .claude {
            let session = limits.first { $0.label == "5-hour" }
            let model = limits.filter(\.scoped).max { $0.used(at: now) < $1.used(at: now) }
            let week = limits.first { $0.label == "Week" }
            return (session == nil ? [week, model] : [session, week]).compactMap { $0 }
        }
        return limits.filter { !$0.scoped || $0.used(at: now) >= 70 }
    }

    func headline(at now: Date) -> Limit? {
        let usage = reading?.limits.filter { !$0.scoped } ?? []
        if provider == .codex, let week = usage.first(where: { $0.label == "Week" }) { return week }
        return usage.max { $0.used(at: now) < $1.used(at: now) }
    }

    func hidingEmails() -> Meter {
        var meter = self
        meter.home = home.map(hideEmails(in:))
        meter.error = error.map(hideEmails(in:))
        if var reading {
            reading.subtitle = hideEmails(in: reading.subtitle)
            reading.limits = reading.limits.map {
                Limit(label: hideEmails(in: $0.label), percent: $0.percent, resetsAt: $0.resetsAt, scoped: $0.scoped)
            }
            reading.details = reading.details.map { (hideEmails(in: $0.0), hideEmails(in: $0.1)) }
            meter.reading = reading
        }
        return meter
    }

    func report(at now: Date) -> [String] {
        guard let reading else { return ["\(id)  \(error ?? "no answer")"] }
        let start = "\(id)  \(reading.subtitle)"
        if reading.limits.isEmpty { return ["\(start)  no limits reported"] }
        return reading.limits.map { limit in
            let reset = limit.resetsAt.map { $0 > now ? "  resets in \(countdown(to: $0, from: now))" : "  reset" } ?? ""
            return "\(start)  \(limit.label)  \(Int(limit.used(at: now).rounded()))%\(reset)"
        }
    }
}

func hideEmails(in text: String) -> String {
    text.replacing(#/[\p{L}\p{N}._%+'\-]+@[\p{L}\p{N}.\-]+/#, with: "(email hidden)")
}

// FileHandle.bytes reads all files one after another, so one hanging tool would stall every account.
func chunks(of file: FileHandle) -> AsyncStream<Data> {
    AsyncStream { stream in
        stream.onTermination = { _ in file.readabilityHandler = nil }
        file.readabilityHandler = {
            let data = $0.availableData
            if data.isEmpty { stream.finish() } else { stream.yield(data) }
        }
    }
}

@MainActor @Observable
final class Model {
    let demo: Bool
    let problem: String?
    private(set) var meters: [Meter]
    var now = Date()
    private(set) var glyph = NSImage()
    private var displayedUsage: [Double?] = []

    init(demo: Bool = false) {
        self.demo = demo
        (meters, problem) = demo ? (demoMeters(), nil) : loadAccounts()
        updateGlyph()
    }

    func start() {
        let timer = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tick()
    }

    func tick(force: Bool = false) {
        now = Date()
        for i in meters.indices {
            let meter = meters[i]
            let last = meter.reading?.fetchedAt ?? meter.lastAttempt ?? .distantPast
            let waited = meter.lastAttempt.map { now.timeIntervalSince($0) >= pollInterval - 5 } ?? true
            if force || (now.timeIntervalSince(last) >= pollInterval && waited) {
                if demo { meters[i] = demoMeters()[i] } else { refresh(i) }
            }
        }
        updateGlyph()
    }

    private func refresh(_ i: Int) {
        let meter = meters[i]
        guard !meter.refreshing else { return }
        let attempt = now
        meters[i].refreshing = true
        meters[i].lastAttempt = attempt
        Task {
            let result: Result<Reading, Error>
            do {
                result = try await fetch(meter, index: i, attempt: attempt)
            } catch {
                // A failed launch must remain eligible for retry on the next tick.
                meters[i].lastAttempt = meter.lastAttempt
                meters[i].refreshing = false
                meters[i].error = error.localizedDescription
                return
            }
            guard meters[i].refreshing, meters[i].lastAttempt == attempt else { return }
            meters[i].refreshing = false
            switch result {
            case .success(let reading):
                meters[i].reading = reading
                meters[i].error = nil
                updateGlyph()
            case .failure(let error):
                meters[i].error = error.localizedDescription
            }
        }
    }

    private nonisolated func fetch(_ meter: Meter, index i: Int, attempt: Date) async throws -> Result<Reading, Error> {
        let folders = searchPath()
        guard let path = tool(meter.provider.tool, in: folders) else {
            throw Failure(message: "\(meter.provider.tool) not found")
        }
        // Without this check the tools would create a mistyped folder.
        if let folder = meter.home, !isFolder(folder) { throw Failure(message: "\(short(folder)) not found") }
        var env = ProcessInfo.processInfo.environment
        // Tools installed with npm need the node that sits beside them.
        env["PATH"] = ([(path as NSString).deletingLastPathComponent] + folders).joined(separator: ":")
        var arguments = ["usage", "--json"]
        var input: String?
        var done: ((String) -> Bool)?
        switch meter.provider {
        case .claude:
            arguments = ["-p", "/usage", "--setting-sources", "project", "--no-session-persistence", "--output-format", "json"]
            env["CLAUDE_CONFIG_DIR"] = meter.home
        case .codex:
            // The app server drops in-flight requests when stdin closes, so stop it once both answers are in.
            arguments = ["app-server"]
            env["CODEX_HOME"] = meter.home
            input = codexRequests
            done = {
                let responses = codexResponses($0)
                return responses[2] != nil && responses[3] != nil
            }
        case .antigravity, .grok:
            break
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let stdout = Pipe()
        let stderr = Pipe()
        let stdin = Pipe()
        process.standardOutput = stdout
        process.standardInput = stdin
        process.standardError = input == nil ? stderr : FileHandle.nullDevice
        defer {
            for pipe in [stdout, stderr, stdin] {
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
            }
        }
        try process.run()
        let writer = stdin.fileHandleForWriting
        if let input {
            // A tool that stops early must not take the app down with it.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? writer.write(contentsOf: Data(input.utf8))
        } else {
            try? writer.close()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            if process.isRunning { process.terminate() }
            guard let self, self.meters[i].refreshing, self.meters[i].lastAttempt == attempt else { return }
            self.meters[i].refreshing = false
            self.meters[i].error = "Usage check timed out"
        }

        var output = ""
        var received = Data()
        for await chunk in chunks(of: stdout.fileHandleForReading) {
            received += chunk
            output = String(decoding: received, as: UTF8.self)
            if done?(output) == true {
                process.terminate()
                break
            }
        }
        // Grok and Antigravity explain a failed check on stderr.
        if output.isEmpty, input == nil {
            for await chunk in chunks(of: stderr.fileHandleForReading) { received += chunk }
            output = String(decoding: received, as: UTF8.self)
        }
        return Result {
            switch meter.provider {
            case .claude:
                let file = (meter.home ?? home) + "/.claude.json"
                return try readClaude(output, config: FileManager.default.contents(atPath: file))
            case .codex: return try readCodex(output)
            case .antigravity: return try readAntigravity(output)
            case .grok: return try readGrok(output)
            }
        }
    }

    private func updateGlyph() {
        let usage = meters.isEmpty ? [nil] : meters.map { $0.headline(at: now)?.used(at: now) }
        guard displayedUsage != usage else { return }
        displayedUsage = usage
        var tracks: [NSRect] = []
        var x: CGFloat = 0
        for i in usage.indices {
            if i > 0 { x += meters[i - 1].provider == meters[i].provider ? 1 : 2 }
            tracks.append(NSRect(x: x, y: 2, width: 2, height: 14))
            x += 2
        }
        let image = NSImage(size: NSSize(width: x, height: 18), flipped: false) { _ in
            for (track, used) in zip(tracks, usage) {
                NSColor.black.withAlphaComponent(0.24).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1).fill()
                guard let used else { continue }
                var fill = track
                fill.size.height = max(2, track.height * min(used, 100) / 100)
                NSColor.black.setFill()
                NSBezierPath(roundedRect: fill, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        glyph = image
    }
}

func countdown(to date: Date?, from now: Date) -> String {
    guard let date else { return "" }
    let seconds = Int(date.timeIntervalSince(now))
    if seconds <= 0 { return "reset" }
    let (d, h, m) = (seconds / 86400, seconds % 86400 / 3600, seconds % 3600 / 60)
    return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(String(format: "%02d", m))m" : "\(max(m, 1))m"
}

func ago(_ date: Date?, from now: Date) -> String {
    guard let date else { return "never" }
    let seconds = max(0, Int(now.timeIntervalSince(date)))
    return seconds < 60 ? "\(seconds)s ago" : seconds < 3600 ? "\(seconds / 60)m ago" : "\(seconds / 3600)h ago"
}
