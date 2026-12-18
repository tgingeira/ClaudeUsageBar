// Reads Claude Code's local session logs (~/.claude/projects/**/*.jsonl) to work out which projects
// used the most. Only token counts, model, folder and time are read, never message content.
// Each project's share is estimated by weighting tokens with the model's relative API price,
// as a stand-in for how much each request counts against the plan limit.

import Foundation

struct ProjectShare: Identifiable {
    let id: String       // working directory
    let name: String
    let share: Double    // 0...1
}

struct DayActivity: Identifiable {
    let id: Date         // start of day
    let weight: Double
}

struct ProjectReport {
    let projects: [ProjectShare]
    let days: [DayActivity]
    let total: Double
}

final class LogScanner: @unchecked Sendable {
    private struct Rec { let t: Date; let cwd: String; let weight: Double }

    private let lock = NSLock()
    private var offsets: [String: UInt64] = [:]
    private var records: [String: Rec] = [:]      // keyed by message id + request id (a reply is logged more than once)
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    private let marker = Data("\"usage\"".utf8)
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Reads only what was appended since the last scan, so after the first run this is cheap.
    func scan(since: Date, now: Date = Date()) -> ProjectReport {
        lock.lock(); defer { lock.unlock() }
        scanFiles(since: since)
        let keepFrom = since.addingTimeInterval(-86400)
        records = records.filter { $0.value.t >= keepFrom }
        return report(since: since, now: now)
    }

    /// Project shares and activity per 24h slice for a past week [from, to). Call it before
    /// `scan` moves on to the new week, which drops older records.
    func period(from: Date, to: Date) -> (projects: [ProjectShare], slices: [Double]) {
        lock.lock(); defer { lock.unlock() }
        scanFiles(since: from)
        var byCwd: [String: Double] = [:]
        var slices = [Double](repeating: 0, count: 7)
        for r in records.values where r.t >= from && r.t < to {
            byCwd[r.cwd, default: 0] += r.weight
            slices[min(6, Int(r.t.timeIntervalSince(from) / 86400))] += r.weight
        }
        let total = byCwd.values.reduce(0, +)
        let projects = byCwd.sorted { $0.value > $1.value }.map {
            ProjectShare(id: $0.key, name: Self.displayName($0.key), share: total > 0 ? $0.value / total : 0)
        }
        return (projects, slices)
    }

    private func scanFiles(since: Date) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let url as URL in e where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let size = v.fileSize.map(UInt64.init) else { continue }
                let path = url.path
                if (v.contentModificationDate ?? .distantPast) < since && offsets[path] == nil { continue }
                var off = offsets[path] ?? 0
                if size < off { off = 0 }          // file was rewritten
                guard size > off else { continue }
                offsets[path] = off + read(url, from: off)
            }
        }
    }

    /// Parses complete lines from `offset`; returns how many bytes were consumed.
    private func read(_ url: URL, from offset: UInt64) -> UInt64 {
        guard let h = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd(), let lastNL = data.lastIndex(of: 0x0A) else { return 0 }
        let complete = data[data.startIndex...lastNL]
        for line in complete.split(separator: 0x0A) where line.range(of: marker) != nil {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  d["type"] as? String == "assistant",
                  let m = d["message"] as? [String: Any],
                  let u = m["usage"] as? [String: Any],
                  let ts = (d["timestamp"] as? String).flatMap(iso.date(from:)) else { continue }
            let id = "\(m["id"] as? String ?? UUID().uuidString)|\(d["requestId"] as? String ?? "")"
            let w = Self.weight(u, model: m["model"] as? String ?? "")
            guard w > 0 else { continue }
            records[id] = Rec(t: ts, cwd: d["cwd"] as? String ?? "unknown", weight: w)
        }
        return UInt64(complete.count)
    }

    private func report(since: Date, now: Date) -> ProjectReport {
        var byCwd: [String: Double] = [:]
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let dayStarts = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        var byDay: [Date: Double] = [:]
        for r in records.values {
            if r.t >= since { byCwd[r.cwd, default: 0] += r.weight }
            let day = cal.startOfDay(for: r.t)
            if day >= dayStarts[0] { byDay[day, default: 0] += r.weight }
        }
        let total = byCwd.values.reduce(0, +)
        let shares = byCwd.sorted { $0.value > $1.value }.map {
            ProjectShare(id: $0.key, name: Self.displayName($0.key), share: total > 0 ? $0.value / total : 0)
        }
        return ProjectReport(projects: shares,
                             days: dayStarts.map { DayActivity(id: $0, weight: byDay[$0] ?? 0) },
                             total: total)
    }

    /// The folder's name; a folder directly in your home folder (like ~/Projects) keeps its "~/".
    static func displayName(_ cwd: String) -> String {
        let url = URL(fileURLWithPath: cwd)
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if url.deletingLastPathComponent().standardizedFileURL.path == home { return "~/" + url.lastPathComponent }
        return url.lastPathComponent
    }

    /// Relative cost of one reply: tokens × the model's API price per million (input, output).
    /// Cache writes cost 1.25× (5-minute) or 2× (1-hour) input, cache reads 0.1×.
    static func weight(_ u: [String: Any], model: String) -> Double {
        func n(_ k: String, _ o: [String: Any] = u) -> Double { (o[k] as? NSNumber)?.doubleValue ?? 0 }
        let (inP, outP) = prices(model)
        var cacheWrite = n("cache_creation_input_tokens") * 1.25
        if let c = u["cache_creation"] as? [String: Any] {
            cacheWrite = n("ephemeral_5m_input_tokens", c) * 1.25 + n("ephemeral_1h_input_tokens", c) * 2
        }
        return inP * (n("input_tokens") + cacheWrite + n("cache_read_input_tokens") * 0.1) + outP * n("output_tokens")
    }

    static func prices(_ model: String) -> (Double, Double) {
        let m = model.lowercased()
        if m.contains("fable") || m.contains("mythos") { return m.contains("5-2") ? (8, 40) : (10, 50) }
        if m.contains("opus") { return m.contains("5-5") ? (4, 20) : (5, 25) }
        if m.contains("sonnet") { return m.contains("-4-") ? (3, 15) : (2, 10) }
        if m.contains("haiku") { return m.contains("4-5") ? (1, 5) : (0.1, 0.5) }
        return (4, 20)
    }
}
