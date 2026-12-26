// A report card for each finished week, made automatically when the weekly limit resets.
// Grade = half how much of the week you used (80%+ counts as full use), half how evenly it was
// spread over the week's seven days. Hitting the weekly limit is a C. Spending extra-usage credits
// caps the grade: any spend at B, 5 or more at C.

import Foundation

struct WeekReport: Codable {
    let start: Date
    let end: Date
    let grade: String
    let verdict: String
    let used: Double
    let hitLimit: Bool
    let busiestDay: Date?
    let spreadFromLogs: Bool       // evenness estimated from Claude Code logs (not enough saved readings)
    let topProject: String?
    let topProjectShare: Double?
    let sessionLimitHits: Int
    let achievements: [String]
    let streak: Int
    var creditsSpent: Double? = nil   // absent in reports saved before credits counted
    var currency: String? = nil
}

enum ReportCard {
    private static let key = "report.last"

    static var last: WeekReport? {
        get {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(WeekReport.self, from: $0) }
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
        }
    }

    /// - slicesFromLogs: Claude Code activity per 24h slice of the week, used when saved readings
    ///   don't cover the whole week.
    static func make(start: Date, end: Date, used: Double, hitLimit: Bool, history: [Sample],
                     slicesFromLogs: [Double], projects: [ProjectShare],
                     unlocked: [String: Double], streak: Int,
                     creditsSpent: Double, currency: String) -> WeekReport {
        let inWeek = history.filter { samePeriod($0.weekReset, end) }.sorted { $0.t < $1.t }

        // Per-day usage from saved readings, when they start within a few hours of the week starting.
        var slices = slicesFromLogs
        var fromLogs = true
        if let first = inWeek.first, first.t.timeIntervalSince(start) < 6 * 3600 {
            func util(at t: Date) -> Double {
                inWeek.last(where: { $0.t <= t })?.week ?? 0
            }
            slices = (0..<7).map { i in
                let a = start.addingTimeInterval(Double(i) * 86400), b = a.addingTimeInterval(86400)
                return max(0, (i == 6 ? used : util(at: b)) - util(at: a))
            }
            fromLogs = false
        }

        let total = slices.reduce(0, +)
        let busiestIndex = total > 0 ? slices.indices.max { slices[$0] < slices[$1] } : nil
        let busiest = busiestIndex.map { start.addingTimeInterval(Double($0) * 86400 + 43200) }
        let maxShare = total > 0 ? (slices.max() ?? 0) / total : 1
        let evenness = max(0, 1 - (maxShare - 1.0 / 7) / (6.0 / 7))
        let useScore = min(1, used / 80)
        let score = 0.5 * useScore + 0.5 * evenness

        let spent = creditsSpent >= 0.01
        let grade: String
        if hitLimit || creditsSpent >= 5 { grade = "C" }
        else if spent && score >= 0.45 { grade = "B" }
        else if score >= 0.85 { grade = "S" }
        else if score >= 0.7 { grade = "A" }
        else if score >= 0.45 { grade = "B" }
        else { grade = "C" }

        let day = busiest.map { weekdayName($0) } ?? "one day"
        let verdict: String
        switch grade {
        case _ where hitLimit: verdict = "Hit the weekly limit. Spreading it out keeps you going all week."
        case _ where spent:
            verdict = "Spent \(money(creditsSpent, currency)) in extra credits: the plan alone didn't cover this week."
        case "S": verdict = "Smooth and well used. Textbook week."
        case "A": verdict = "Good week: steady and well used."
        default:
            verdict = useScore < evenness
                ? "Light week: plenty left on the table."
                : "Bursty week: most of it happened on \(day)."
        }

        let sessionHits = Set(history.filter { $0.t >= start && $0.t < end && ($0.five ?? 0) >= 100 }
            .compactMap { $0.fiveReset.map { Int($0.timeIntervalSince1970 / 600) } }).count
        let names = unlocked.filter { $0.value >= start.timeIntervalSince1970 && $0.value < end.timeIntervalSince1970 }
            .compactMap { Achievements.byID[$0.key] }.filter { !$0.shame }.map(\.name).sorted()

        return WeekReport(start: start, end: end, grade: grade, verdict: verdict, used: used, hitLimit: hitLimit,
                          busiestDay: busiest, spreadFromLogs: fromLogs, topProject: projects.first?.name,
                          topProjectShare: projects.first?.share, sessionLimitHits: sessionHits,
                          achievements: names, streak: streak,
                          creditsSpent: spent ? creditsSpent : nil, currency: currency)
    }

    static func notificationBody(_ r: WeekReport) -> String {
        var parts = ["\(Int(r.used.rounded()))% used"]
        if let d = r.busiestDay { parts.append("busiest day \(weekdayName(d))") }
        if let p = r.topProject { parts.append("top project on this Mac: \(p)") }
        if let c = r.creditsSpent { parts.append("−" + money(c, r.currency ?? "USD") + " in credits") }
        return parts.joined(separator: " · ") + ". " + r.verdict
    }
}

func weekdayName(_ d: Date) -> String {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("EEEE")
    return f.string(from: d)
}
