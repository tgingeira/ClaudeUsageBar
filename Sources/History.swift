// Keeps every usage reading (14 days) so the app can chart the week and forecast where you'll land.

import Foundation

struct Sample: Codable {
    let t: Date
    let five: Double?
    let week: Double?
    let fiveReset: Date?
    let weekReset: Date?
    var credits: Double? = nil   // extra-usage credits used this month (absent in older files)
}

final class History {
    private(set) var samples: [Sample] = []
    private let url: URL?

    /// In-memory history for demo renders: never read from or written to disk.
    init(demo: [Sample]) {
        samples = demo
        url = nil
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeUsageBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json")
        self.url = url
        if let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([Sample].self, from: data) {
            samples = s
        }
    }

    func record(_ windows: [LimitWindow], extra: ExtraUsage?, at now: Date = Date()) {
        // A manual refresh right after an automatic one replaces it rather than piling up.
        if let last = samples.last, now.timeIntervalSince(last.t) < 60 { samples.removeLast() }
        let five = windows.first { $0.id == "five_hour" }
        let week = windows.first { $0.id == "seven_day" }
        samples.append(Sample(t: now, five: five?.utilization, week: week?.utilization,
                              fiveReset: five?.resetsAt, weekReset: week?.resetsAt,
                              credits: extra?.enabled == true ? extra?.used : nil))
        samples.removeAll { now.timeIntervalSince($0.t) > 14 * 86400 }
        if let url, let data = try? JSONEncoder().encode(samples) { try? data.write(to: url, options: .atomic) }
    }

    /// Extra-usage credits spent between two times: the rises between saved readings, starting
    /// from the last reading before `from`. A drop means the monthly allowance reset.
    func creditsSpent(from: Date, to: Date) -> Double {
        let withCredits = samples.filter { $0.credits != nil && $0.t <= to }
        let start = withCredits.lastIndex { $0.t < from } ?? withCredits.firstIndex { $0.t >= from }
        guard let start else { return 0 }
        let pts = withCredits[start...].compactMap(\.credits)
        return zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 >= $1.0 ? $1.1 - $1.0 : $1.1) }
    }

    /// Whether credit readings go back at least to `date`.
    func hasCreditReading(before date: Date) -> Bool {
        samples.contains { $0.credits != nil && $0.t <= date }
    }
}

func samePeriod(_ a: Date?, _ b: Date?) -> Bool {
    guard let a, let b else { return false }
    return abs(a.timeIntervalSince(b)) < 300
}

enum WeeklyForecast {
    case finish(Double)   // projected % at reset
    case hit(Date)        // when the limit will be reached
}

enum Forecaster {
    /// Projects the weekly limit from the last ~24h of readings (a full day smooths out sleep and
    /// work hours), falling back to the average since the week started.
    static func weekly(_ w: LimitWindow?, history: [Sample], now: Date = Date()) -> WeeklyForecast? {
        guard let w, let reset = w.resetsAt, w.utilization < 100 else { return nil }
        let hoursLeft = reset.timeIntervalSince(now) / 3600
        let start = reset.addingTimeInterval(-7 * 86400)
        guard hoursLeft > 0.5 else { return nil }

        let inPeriod = history.filter { samePeriod($0.weekReset, reset) && $0.week != nil }
        let rate: Double   // percent per hour
        if let base = inPeriod.last(where: { $0.t <= now.addingTimeInterval(-20 * 3600) }), let u = base.week {
            rate = max(0, (w.utilization - u) / (now.timeIntervalSince(base.t) / 3600))
        } else {
            let elapsed = now.timeIntervalSince(start) / 3600
            guard elapsed > 1 else { return nil }
            rate = w.utilization / elapsed
        }
        let projected = w.utilization + rate * hoursLeft
        if projected >= 100, rate > 0 {
            let hit = now.addingTimeInterval((100 - w.utilization) / rate * 3600)
            if hit < reset { return .hit(hit) }
        }
        return .finish(min(projected, 100))
    }

    /// How long until the session limit fills at the pace of the last hour, when that's before it resets.
    static func sessionFullIn(_ w: LimitWindow?, history: [Sample], now: Date = Date()) -> TimeInterval? {
        guard let w, let reset = w.resetsAt, w.utilization < 100 else { return nil }
        let recent = history.filter {
            samePeriod($0.fiveReset, reset) && $0.five != nil
                && $0.t >= now.addingTimeInterval(-3600) && $0.t <= now.addingTimeInterval(-8 * 60)
        }
        guard let base = recent.first, let u = base.five else { return nil }
        let minutes = now.timeIntervalSince(base.t) / 60
        let rate = (w.utilization - u) / minutes    // percent per minute
        guard rate > 0.05 else { return nil }
        let secs = (100 - w.utilization) / rate * 60
        return now.addingTimeInterval(secs) < reset ? secs : nil
    }
}

func weekdayTime(_ d: Date) -> String {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("EEEjmm")
    return f.string(from: d)
}
