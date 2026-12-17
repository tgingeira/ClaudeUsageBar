// Reads the OAuth token Claude Code stores in the login Keychain ("Claude Code-credentials")
// and polls the same usage endpoint Claude Code's /usage command shows.
// It never refreshes or writes the token: if it expires, using Claude Code refreshes it.

import Foundation

// MARK: - Model

struct LimitWindow: Identifiable {
    let id: String
    let label: String
    let utilization: Double      // 0...100
    let resetsAt: Date?
}

struct ExtraUsage {
    let enabled: Bool
    let used: Double?            // in currency units (converted from minor units)
    let limit: Double?
    let utilization: Double?
    let currency: String
    let balance: Double?         // prepaid credit balance, when the account has one
    let promo: Double?           // promotional credits, when the account has any

    var remaining: Double? { limit.map { max(0, $0 - (used ?? 0)) } }
    /// What can actually be spent right now: the cap left, further limited by the balance if there is one.
    var available: Double? {
        switch (remaining, balance.map { $0 + (promo ?? 0) }) {
        case let (r?, b?): return min(r, b)
        case let (r?, nil): return r
        case let (nil, b?): return b
        default: return nil
        }
    }
}

struct BreakdownRow: Identifiable {
    let id: String
    let name: String
    let percentOfLimit: Double   // share of the weekly limit
    let percent: Double          // share of your weekly usage
}

struct Thresholds {
    var warning: Double = 75
    var critical: Double = 90
}

enum Severity: Int, Comparable {
    case normal = 0, warning, critical, maxed
    static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

func severity(_ u: Double, _ t: Thresholds) -> Severity {
    u >= 100 ? .maxed : u >= t.critical ? .critical : u >= t.warning ? .warning : .normal
}

enum FetchError: LocalizedError {
    case noCredentials, expired, http(Int, String), badResponse
    var errorDescription: String? {
        switch self {
        case .noCredentials: return "No Claude Code login found in Keychain. Run `claude` and log in."
        case .expired: return "Login token expired. Use Claude Code once to refresh it."
        case .http(let code, let body): return "HTTP \(code): \(body.prefix(140))"
        case .badResponse: return "Unexpected response from usage endpoint."
        }
    }
}

// MARK: - Formatting helpers

func money(_ v: Double, _ currency: String) -> String {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = currency
    return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f %@", v, currency)
}

func shortDuration(_ secs: TimeInterval) -> String {
    let f = DateComponentsFormatter()
    f.allowedUnits = secs > 86400 ? [.day, .hour] : secs >= 3600 ? [.hour, .minute] : [.minute]
    f.unitsStyle = .abbreviated
    return f.string(from: max(secs, 60)) ?? ""
}

/// "2h 10m", or nil when there's no reset time or it has passed.
func timeUntil(_ d: Date?) -> String? {
    guard let d, d.timeIntervalSinceNow > 0 else { return nil }
    return shortDuration(d.timeIntervalSinceNow)
}

func resetText(_ d: Date?) -> String {
    guard let d else { return "" }
    return timeUntil(d).map { "resets in \($0)" } ?? "resetting…"
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Fetching

enum UsageAPI {
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    struct Result {
        let windows: [LimitWindow]
        let extra: ExtraUsage?
        let breakdown: [BreakdownRow]
        let thresholds: Thresholds
        let plan: String?
    }

    static func readToken() throws -> (token: String, plan: String?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw FetchError.noCredentials }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { throw FetchError.noCredentials }
        if let exp = oauth["expiresAt"] as? Double, exp / 1000 < Date().timeIntervalSince1970 {
            throw FetchError.expired
        }
        return (token, oauth["subscriptionType"] as? String)
    }

    static func fetch() async throws -> Result {
        let (token, plan) = try readToken()
        var req = URLRequest(url: endpoint)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw FetchError.expired }
        guard code == 200 else { throw FetchError.http(code, String(decoding: data, as: UTF8.self)) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FetchError.badResponse
        }
        var t = Thresholds()
        if let meter = json["meter"] as? [String: Any] {
            t.warning = number(meter["warning"]) ?? t.warning
            t.critical = number(meter["critical"]) ?? t.critical
        }
        let spend = json["spend"] as? [String: Any]
        return Result(windows: parseWindows(json),
                      extra: parseExtra(json["extra_usage"], balance: parseMoney(spend?["balance"]),
                                        promo: parseMoney(json["promo_credits"])),
                      breakdown: parseBreakdown(json["seven_day_breakdown"]), thresholds: t, plan: plan)
    }

    // Any top-level object with a "utilization" field is treated as a limit window,
    // so new limits the endpoint adds show up without code changes.
    static func parseWindows(_ json: [String: Any]) -> [LimitWindow] {
        let order = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"]
        var result: [LimitWindow] = []
        for (key, value) in json where key != "extra_usage" {
            guard let obj = value as? [String: Any],
                  let u = number(obj["utilization_precise"]) ?? number(obj["utilization"]) else { continue }
            result.append(LimitWindow(id: key, label: prettyLabel(key), utilization: u,
                                      resetsAt: parseDate(obj["resets_at"] as? String)))
        }
        return result.sorted {
            (order.firstIndex(of: $0.id) ?? 99, $0.id) < (order.firstIndex(of: $1.id) ?? 99, $1.id)
        }
    }

    /// Money comes as {amount_minor, exponent, currency}, sometimes wrapped as {money: {...}}
    /// or {amount: ...}; returns the amount in currency units.
    static func parseMoney(_ v: Any?) -> Double? {
        if let n = number(v) { return n }
        guard let obj = v as? [String: Any] else { return nil }
        if let inner = obj["money"] { return parseMoney(inner) }
        if let minor = number(obj["amount_minor"]) { return minor / pow(10, number(obj["exponent"]) ?? 2) }
        if let amount = number(obj["amount"]) { return amount }
        return nil
    }

    static func parseExtra(_ value: Any?, balance: Double?, promo: Double?) -> ExtraUsage? {
        guard let obj = value as? [String: Any] else { return nil }
        let enabled = (obj["is_enabled"] as? Bool) ?? false
        // Amounts are in minor units (e.g. cents); decimal_places gives the exponent.
        let scale = pow(10, number(obj["decimal_places"]) ?? 2)
        let used = number(obj["used_credits"]).map { $0 / scale }
        let limit = number(obj["monthly_limit"]).map { $0 / scale }
        return ExtraUsage(enabled: enabled, used: used, limit: limit, utilization: number(obj["utilization"]),
                          currency: (obj["currency"] as? String) ?? "USD", balance: balance, promo: promo)
    }

    static func parseBreakdown(_ value: Any?) -> [BreakdownRow] {
        guard let obj = value as? [String: Any], let rows = obj["rows"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let key = r["key"] as? String else { return nil }
            return BreakdownRow(id: key, name: (r["display_name"] as? String) ?? key,
                                percentOfLimit: number(r["percent_of_limit"]) ?? 0,
                                percent: number(r["percent"]) ?? 0)
        }
    }

    static func prettyLabel(_ key: String) -> String {
        switch key {
        case "five_hour": return "Session (5h)"
        case "seven_day": return "Weekly (all models)"
        case "seven_day_opus": return "Weekly (Opus)"
        case "seven_day_sonnet": return "Weekly (Sonnet)"
        case "seven_day_oauth_apps": return "Weekly (apps)"
        default: return key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }

    static func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
