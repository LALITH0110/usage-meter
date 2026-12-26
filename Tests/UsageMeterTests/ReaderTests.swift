import Foundation
import Testing

@testable import UsageMeter

func sample(_ name: String) throws -> String {
    let folder = try #require(Bundle.module.resourceURL).appendingPathComponent("Samples")
    return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
}

func message(_ read: () throws -> Reading) -> String? {
    do {
        _ = try read()
        return nil
    } catch {
        return error.localizedDescription
    }
}

@Suite struct ClaudeReader {
    @Test func normal() throws {
        let reading = try readClaude(sample("claude.json"), config: Data(sample("claude-config.json").utf8))
        #expect(reading.subtitle == "work@example.com")
        #expect(reading.limits.map(\.label) == ["5-hour", "Week", "Opus week"])
        #expect(reading.limits.map(\.percent) == [42, 61, 18])
        #expect(reading.limits.map(\.scoped) == [false, false, true])
        #expect(reading.limits[0].resetsAt == date("2027-01-01T15:00:00Z"))
        #expect(reading.fetchedAt == Date(timeIntervalSince1970: 1_798_790_400))
        #expect(reading.details.map(\.1) == ["On"])
    }

    @Test func failed() throws {
        let config = try Data(sample("claude-config.json").utf8)
        let signedOut = try sample("claude-signed-out.json")
        #expect(message { try readClaude(signedOut, config: config) } == "No plan usage. Run claude and sign in with /login")
        #expect(message { try readClaude(#"{"result":"Not logged in\nmore"}"#, config: config) } == "Not logged in")
        #expect(message { try readClaude("", config: config) } == "usage check failed")
        let normal = try sample("claude.json")
        #expect(message { try readClaude(normal, config: nil) } == "no usage cached")
    }

    @Test func missingFields() throws {
        let reading = try readClaude(sample("claude.json"), config: Data(sample("claude-config-missing.json").utf8))
        #expect(reading.subtitle == "not logged in")
        #expect(reading.limits.map(\.label) == ["Week", "Scoped week"])
        #expect(reading.limits.map(\.percent) == [60.8, 5])
        #expect(reading.limits[0].resetsAt == nil)
        let normal = try sample("claude.json")
        let empty = Data(#"{"cachedUsageUtilization":{"utilization":{}}}"#.utf8)
        #expect(message { try readClaude(normal, config: empty) } == "no limits cached")
    }
}

@Suite struct CodexReader {
    @Test func normal() throws {
        let reading = try readCodex(sample("codex.jsonl"))
        #expect(reading.subtitle == "codex@example.com")
        #expect(reading.limits.map(\.label) == ["Week", "5-hour", "Spark 30-day"])
        #expect(reading.limits.map(\.percent) == [48, 9, 75])
        #expect(reading.limits.map(\.scoped) == [false, false, true])
        #expect(reading.limits[1].resetsAt == Date(timeIntervalSince1970: 1_798_815_600))
        #expect(reading.details.map(\.0) == ["Plan", "Spend cap", "Spend cap resets", "Free resets"])
        #expect(reading.details[0].1 == "Pro Lite")
        #expect(reading.details[1].1 == "80% left")
    }

    @Test func failed() throws {
        let signedOut = try sample("codex-signed-out.jsonl")
        #expect(message { try readCodex(signedOut) } == "codex account authentication required to read rate limits")
        #expect(message { try readCodex("") } == "no rate limits returned")
        // The error answer has its id last, and both answers must be seen for the check to end.
        #expect(Set(codexResponses(signedOut).keys) == [1, 2, 3])
    }

    @Test func missingFields() throws {
        let reading = try readCodex(sample("codex-missing.jsonl"))
        #expect(reading.subtitle == "not logged in")
        #expect(reading.limits.map(\.label) == ["Limit"])
        #expect(reading.limits.map(\.percent) == [12])
        #expect(message { try readCodex(#"{"id":3,"result":{}}"#) } == "no rate limits returned")
    }
}

@Suite struct AntigravityReader {
    @Test func normal() throws {
        let reading = try readAntigravity(sample("antigravity.json"))
        #expect(reading.subtitle == "Gemini · Claude")
        #expect(reading.limits.map(\.label) == ["Gemini 5-hour", "Gemini week", "Claude week"])
        #expect(reading.limits.map(\.percent) == [0, 25, 0])
        #expect(reading.limits[1].resetsAt == date("2027-01-04T09:00:00Z"))
    }

    @Test func failed() throws {
        let signedOut = try sample("antigravity-signed-out.txt")
        #expect(message { try readAntigravity(signedOut) }?.hasPrefix("Error: Please sign in") == true)
        #expect(message { try readAntigravity(#"{"response":"Try again later"}"#) } == "Try again later")
        #expect(message { try readAntigravity("") } == "usage check failed")
    }

    @Test func missingFields() throws {
        let reading = try readAntigravity(sample("antigravity-missing.json"))
        #expect(reading.limits.map(\.label) == ["Other week"])
        #expect(reading.limits.map(\.percent) == [100])
        #expect(message { try readAntigravity(#"{"command":{"data":{"groups":[]}}}"#) } == "no limits returned")
    }
}

@Suite struct GrokReader {
    @Test func normal() throws {
        let reading = try readGrok(sample("grok.json"))
        #expect(reading.subtitle == "SuperGrok plan")
        #expect(reading.limits.map(\.label) == ["Week"])
        #expect(reading.limits.map(\.percent) == [36])
        #expect(reading.details.map(\.1) == ["$2.50 of $10.00"])
    }

    @Test func failed() throws {
        let signedOut = try sample("grok-signed-out.txt")
        #expect(
            message { try readGrok(signedOut) }
                == "Error: Not signed in. To authenticate without a browser, run: grok login --device-code")
        #expect(message { try readGrok(#"{"status":"error"}"#) } == "usage check failed")
        #expect(message { try readGrok("") } == "usage check failed")
    }

    @Test func missingFields() throws {
        let reading = try readGrok(sample("grok-missing.json"))
        #expect(reading.subtitle == "Unknown plan")
        #expect(reading.limits.map(\.label) == ["Monthly"])
        #expect(reading.limits[0].resetsAt == nil)
        #expect(message { try readGrok(#"{"status":"ok"}"#) } == "no usage returned")
    }
}
