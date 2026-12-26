import Foundation

let codexRequests = """
    {"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage-meter","version":"1"}}}
    {"method":"initialized"}
    {"id":2,"method":"account/read","params":{}}
    {"id":3,"method":"account/rateLimits/read"}

    """

struct Limit: Identifiable {
    let label: String
    let percent: Double
    let resetsAt: Date?
    var scoped = false
    var id: String { label }

    func used(at now: Date) -> Double {
        if let resetsAt, resetsAt < now { return 0 }
        return percent
    }
}

struct Reading {
    var subtitle: String
    var limits: [Limit]
    var details: [(String, String)] = []
    var fetchedAt = Date()
}

func json(_ text: String) -> [String: Any]? {
    try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
}

func date(_ value: Any?) -> Date? {
    if let seconds = value as? Double { return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil }
    guard let text = value as? String,
        let parsed = ISO8601DateFormatter().date(from: String(text.prefix(19)) + "Z")
    else { return nil }
    return parsed.timeIntervalSince1970 > 0 ? parsed : nil
}

func firstLine(_ text: String, or fallback: String) -> String {
    let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let first = lines.first else { return fallback }
    return first.hasSuffix(":") && lines.count > 1 ? "\(first) \(lines[1])" : first
}

func readClaude(_ output: String, config: Data?) throws -> Reading {
    let result = json(output).map { $0["result"] as? String ?? "" } ?? output
    guard result.contains("Current ") else {
        // Without a plan, /usage only lists what the session cost.
        if result.contains("cost:") { throw Failure(message: "No plan usage. Run claude and sign in with /login") }
        throw Failure(message: firstLine(result, or: "usage check failed"))
    }
    guard let config = config.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
        let cache = config["cachedUsageUtilization"] as? [String: Any],
        let usage = cache["utilization"] as? [String: Any]
    else { throw Failure(message: "no usage cached") }
    let limits = (usage["limits"] as? [[String: Any]] ?? []).compactMap { raw -> Limit? in
        guard let percent = raw["percent"] as? Double ?? raw["percent_precise"] as? Double else { return nil }
        let scope = raw["scope"] as? [String: Any]
        let model = (scope?["model"] as? [String: Any])?["display_name"] as? String
        let label =
            switch raw["kind"] as? String {
            case "session": "5-hour"
            case "weekly_all": "Week"
            default: "\(model ?? "Scoped") week"
            }
        return Limit(label: label, percent: percent, resetsAt: date(raw["resets_at"]), scoped: scope != nil)
    }
    if limits.isEmpty { throw Failure(message: "no limits cached") }
    let extra = (usage["extra_usage"] as? [String: Any])?["is_enabled"] as? Bool ?? false
    return Reading(
        subtitle: (config["oauthAccount"] as? [String: Any])?["emailAddress"] as? String ?? "not logged in",
        limits: limits,
        details: [("Extra usage", extra ? "On" : "Off")],
        fetchedAt: (cache["fetchedAtMs"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
    )
}

func codexResponses(_ output: String) -> [Int: [String: Any]] {
    var responses: [Int: [String: Any]] = [:]
    for line in output.split(separator: "\n") {
        if let message = json(String(line)), let id = message["id"] as? Int { responses[id] = message }
    }
    return responses
}

func readCodex(_ output: String) throws -> Reading {
    let responses = codexResponses(output)
    if let error = (responses[3]?["error"] as? [String: Any])?["message"] as? String { throw Failure(message: error) }
    guard let result = responses[3]?["result"] as? [String: Any] else { throw Failure(message: "no rate limits returned") }
    let account = (responses[2]?["result"] as? [String: Any])?["account"] as? [String: Any]

    var limits: [Limit] = []
    var details: [(String, String)] = []
    let snapshots = result["rateLimitsByLimitId"] as? [String: Any] ?? ["codex": result["rateLimits"] as Any]
    for (limitId, value) in snapshots.sorted(by: { $0.key < $1.key }) {
        guard let snapshot = value as? [String: Any] else { continue }
        let prefix = limitId == "codex" ? "" : "\(snapshot["limitName"] as? String ?? limitId) "
        for key in ["secondary", "primary"] {
            guard let window = snapshot[key] as? [String: Any], let percent = window["usedPercent"] as? Double else { continue }
            let span =
                switch window["windowDurationMins"] as? Int ?? 0 {
                case 300: "5-hour"
                case 10080: "Week"
                case 0: "Limit"
                case let minutes where minutes % 1440 == 0: "\(minutes / 1440)-day"
                case let minutes: "\(minutes / 60)h"
                }
            limits.append(
                Limit(label: prefix + span, percent: percent, resetsAt: date(window["resetsAt"]), scoped: !prefix.isEmpty))
        }
        if let cap = snapshot["individualLimit"] as? [String: Any], let remaining = cap["remainingPercent"] as? Double {
            details.append((prefix + "Spend cap", "\(Int(remaining.rounded()))% left"))
            if let reset = date(cap["resetsAt"]) {
                details.append((prefix + "Spend cap resets", reset.formatted(.dateTime.weekday().month().day().hour().minute())))
            }
        }
        if let reached = snapshot["rateLimitReachedType"] as? String {
            details.append(("Status", reached.replacingOccurrences(of: "_", with: " ").capitalized))
        }
    }
    if limits.isEmpty && details.isEmpty { throw Failure(message: "no rate limits returned") }
    if let plan = account?["planType"] as? String {
        details.insert(("Plan", plan.replacingOccurrences(of: "_", with: " ").capitalized), at: 0)
    }
    if let resets = (result["rateLimitResetCredits"] as? [String: Any])?["availableCount"] as? Int, resets > 0 {
        details.append(("Free resets", "\(resets) available"))
    }
    return Reading(subtitle: account?["email"] as? String ?? "not logged in", limits: limits, details: details)
}

func readAntigravity(_ output: String) throws -> Reading {
    let result = json(output)
    guard let groups = ((result?["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]]
    else { throw Failure(message: firstLine(result?["response"] as? String ?? output, or: "usage check failed")) }
    var names: [String] = []
    var limits: [Limit] = []
    for group in groups {
        let name = (group["name"] as? String ?? "").split(separator: " ").first.map(String.init) ?? "Other"
        names.append(name)
        let buckets = (group["buckets"] as? [[String: Any]] ?? []).sorted {
            ($0["window"] as? String) == "5h" && ($1["window"] as? String) != "5h"
        }
        for bucket in buckets {
            // agy leaves out empty values, so a limit with a reset time but no remaining part is used up.
            let reset = date(bucket["reset_time"])
            guard let remaining = bucket["remaining_fraction"] as? Double ?? (reset == nil ? nil : 0) else { continue }
            let span = bucket["window"] as? String == "5h" ? "5-hour" : "week"
            limits.append(Limit(label: "\(name) \(span)", percent: (1 - remaining) * 100, resetsAt: reset))
        }
    }
    if limits.isEmpty { throw Failure(message: "no limits returned") }
    return Reading(subtitle: names.joined(separator: " · "), limits: limits)
}

func readGrok(_ output: String) throws -> Reading {
    let answer = json(output)
    guard let result = answer, result["status"] as? String == "ok" else {
        throw Failure(message: firstLine(answer == nil ? output : "", or: "usage check failed"))
    }
    guard let percent = result["usedPercent"] as? Double else { throw Failure(message: "no usage returned") }
    let period = result["period"] as? String ?? "weekly"
    var details: [(String, String)] = []
    if let payg = result["payAsYouGo"] as? [String: Any], let used = payg["usedCents"] as? Double, let cap = payg["limitCents"] as? Double {
        details.append(("Pay-as-you-go", String(format: "$%.2f of $%.2f", used / 100, cap / 100)))
    }
    return Reading(
        subtitle: "\(result["plan"] as? String ?? "Unknown") plan",
        limits: [
            // Grok itself shows 0.7% as 0%.
            Limit(
                label: period == "weekly" ? "Week" : period.capitalized, percent: percent.rounded(.down),
                resetsAt: date(result["resetsAt"]))
        ],
        details: details
    )
}
