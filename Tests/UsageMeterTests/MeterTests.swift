import Foundation
import Testing

@testable import UsageMeter

private let now = Date(timeIntervalSince1970: 1_798_790_400)

private func meter(_ provider: Provider, _ limits: [Limit]) -> Meter {
    Meter(id: "test", provider: provider, reading: Reading(subtitle: "test@example.com", limits: limits))
}

private func limit(_ label: String, _ percent: Double, scoped: Bool = false, resetsAt: Date? = nil) -> Limit {
    Limit(label: label, percent: percent, resetsAt: resetsAt, scoped: scoped)
}

@Suite struct ShownLimits {
    @Test func claudeWithSession() {
        let meter = meter(.claude, [limit("Week", 20), limit("Opus week", 95, scoped: true), limit("5-hour", 10)])
        #expect(meter.visibleLimits(at: now, expanded: false).map(\.label) == ["5-hour", "Week"])
        #expect(meter.visibleLimits(at: now, expanded: true).count == 3)
        #expect(meter.headline(at: now)?.label == "Week")
    }

    @Test func claudeWithoutSession() {
        let limits = [
            limit("Opus week", 30, scoped: true), limit("Sonnet week", 60, scoped: true), limit("Week", 20),
            limit("Haiku week", 90, scoped: true, resetsAt: now - 1),
        ]
        #expect(meter(.claude, limits).visibleLimits(at: now, expanded: false).map(\.label) == ["Week", "Sonnet week"])
        #expect(meter(.claude, [limit("Week", 20)]).visibleLimits(at: now, expanded: false).map(\.label) == ["Week"])
    }

    @Test func codex() {
        let limits = [limit("Week", 20), limit("5-hour", 50), limit("Low 5-hour", 69, scoped: true), limit("High 5-hour", 70, scoped: true)]
        #expect(meter(.codex, limits).visibleLimits(at: now, expanded: false).map(\.label) == ["Week", "5-hour", "High 5-hour"])
        #expect(meter(.codex, limits).headline(at: now)?.label == "Week")
    }

    @Test func aPassedResetCountsAsUnused() {
        #expect(limit("Week", 80, resetsAt: now - 1).used(at: now) == 0)
        #expect(limit("Week", 80, resetsAt: now + 1).used(at: now) == 80)
    }

    @Test func report() {
        let limits = [limit("Week", 20.4, resetsAt: now + 7200), limit("5-hour", 3)]
        #expect(
            meter(.claude, limits).report(at: now) == [
                "test  test@example.com  Week  20%  resets in 2h 00m", "test  test@example.com  5-hour  3%",
            ])
        #expect(Meter(id: "test", provider: .grok, error: "grok not found").report(at: now) == ["test  grok not found"])
    }
}

@Suite struct HidingEmails {
    @Test func everyText() {
        var meter = meter(.claude, [limit("me@example.com week", 1)])
        meter.home = "/home/me/.claude-first.last+tag@mail.example.com"
        meter.error = "no access for some'one@example.com, try again"
        meter.reading?.details = [("Owner me@example.com", "me@example.com")]
        let hidden = meter.hidingEmails()
        #expect(!"\(hidden)".contains("@"))
        #expect(!hidden.launch.contains("example"))
        #expect(hidden.error == "no access for (email hidden), try again")
        #expect(hidden.reading?.limits[0].percent == 1)
    }

    @Test func otherTextStays() {
        #expect(hideEmails(in: "SuperGrok plan · 5 @ 10%") == "SuperGrok plan · 5 @ 10%")
    }
}

@Suite struct LaunchCommand {
    @Test func folders() {
        #expect(Meter(id: "a", provider: .claude).launch == "env -u CLAUDE_CONFIG_DIR claude")
        #expect(Meter(id: "a", provider: .claude, home: "\(home)/.claude-work").launch == "CLAUDE_CONFIG_DIR=~/.claude-work claude")
        #expect(Meter(id: "a", provider: .codex, home: "/a b/it's").launch == #"CODEX_HOME='/a b/it'\''s' codex"#)
        #expect(Meter(id: "a", provider: .antigravity).launch == "agy")
    }
}

@Suite struct Flags {
    @Test func known() {
        #expect(Command([]) == .app)
        #expect(Command(["--demo"]) == .demo)
        #expect(Command(["--print"]) == .print)
        #expect(Command(["--snapshot", "a.png"]) == .snapshot("a.png", dark: false))
        #expect(Command(["--snapshot", "a.png", "--dark"]) == .snapshot("a.png", dark: true))
    }

    @Test(arguments: [["--nope"], ["--dark"], ["--snapshot"], ["--snapshot", "--dark"], ["--print", "--demo"], ["a.png"]])
    func unknown(arguments: [String]) {
        #expect(Command(arguments) == nil)
    }
}

@Test func demoHasOnlyExampleAddresses() {
    let subtitles = demoMeters().compactMap(\.reading?.subtitle)
    #expect(subtitles.filter { $0.contains("@") }.allSatisfy { $0.hasSuffix("@example.com") })
}
