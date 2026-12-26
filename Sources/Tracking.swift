// Turns successive usage readings into events (crossed a threshold, a limit reset),
// then drives notifications and achievements from them.

import Foundation
import UserNotifications
import AppKit

struct EndedPeriod {
    let level: Severity
    let util: Double?
    let resetAt: Date?
}

struct WindowEvent {
    let window: LimitWindow
    let level: Severity
    let previousLevel: Severity     // highest level seen earlier in this same period
    let previousUtil: Double?       // last reading earlier in this same period
    let ended: EndedPeriod?         // set when this reading starts a new period
    var justReset: Bool { ended?.level == .maxed && level != .maxed }
}

/// Per-limit state in UserDefaults ("notify.<id>"), so relaunching doesn't repeat alerts.
enum Tracker {
    static func update(windows: [LimitWindow], thresholds t: Thresholds) -> [WindowEvent] {
        let d = UserDefaults.standard
        return windows.map { w in
            let key = "notify.\(w.id)"
            let saved = d.dictionary(forKey: key)
            let savedPeriod = saved?["period"] as? String
            let savedLevel = Severity(rawValue: saved?["level"] as? Int ?? 0) ?? .normal
            let savedUtil = saved?["util"] as? Double
            let period = w.resetsAt.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "none"
            let level = severity(w.utilization, t)

            // Reset times can wobble slightly between readings; only a real jump is a new period.
            let samePeriod: Bool
            if let a = savedPeriod.flatMap(Int.init), let b = Int(period) { samePeriod = abs(a - b) <= 5 }
            else { samePeriod = savedPeriod == period }

            let ended: EndedPeriod? = (saved != nil && !samePeriod)
                ? EndedPeriod(level: savedLevel, util: savedUtil,
                              resetAt: savedPeriod.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 * 60) })
                : nil
            let previousLevel = samePeriod ? savedLevel : .normal
            let previousUtil = samePeriod ? savedUtil : nil

            d.set(["period": samePeriod ? (savedPeriod ?? period) : period,
                   "level": max(level, previousLevel).rawValue,
                   "util": w.utilization], forKey: key)
            return WindowEvent(window: w, level: level, previousLevel: previousLevel,
                               previousUtil: previousUtil, ended: ended)
        }
    }
}

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ title: String, _ body: String, silent: Bool = false) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = silent ? nil : .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Alerts once per period when a limit first crosses warning, critical or 100%,
    /// and when a limit that got to warning or beyond resets. With `alarm` on, hitting
    /// a limit and getting it back also sound an alarm instead of the usual chime.
    static func handle(_ events: [WindowEvent], extraEnabled: Bool, alarm: Bool) {
        var sound: Alarm.Kind?
        for e in events {
            let w = e.window
            if let ended = e.ended, ended.level >= .warning,
               e.justReset || w.id != "seven_day" {   // the weekly report card covers ordinary week resets
                let was = ended.util.map { " (it was at \(Int($0.rounded()))%)" } ?? ""
                send("\(w.label) limit reset",
                     e.justReset ? "You're good to go — now at \(Int(w.utilization.rounded()))%."
                                 : "Fresh again\(was).",
                     silent: alarm)
                sound = sound ?? .reset
            }
            guard e.level > e.previousLevel else { continue }
            let pct = Int(w.utilization.rounded())
            let reset = resetText(w.resetsAt).capitalizedFirst
            switch e.level {
            case .maxed:
                send("\(w.label) limit reached",
                     (extraEnabled ? "Extra usage credits will be used until it resets. " : "") + reset,
                     silent: alarm)
                sound = .limit
            case .critical: send("\(w.label) at \(pct)%", "Close to the limit. \(reset)")
            case .warning: send("\(w.label) at \(pct)%", reset)
            case .normal: break
            }
        }
        if alarm, let sound { Alarm.play(sound) }
    }
}

/// A short, repeated system sound that's harder to miss than a notification chime.
enum Alarm {
    enum Kind { case limit, reset }

    static func play(_ kind: Kind) {
        let (name, times) = kind == .limit ? ("Sosumi", 3) : ("Glass", 2)
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.9) {
                (NSSound(named: name)?.copy() as? NSSound)?.play()
            }
        }
    }
}

// MARK: - Credit spending alerts

enum CreditAlert {
    static let steps: [Double] = [10, 25, 50]

    /// The multiple of `step` that this month's spending just passed, if any.
    /// A drop in `used` means the monthly total reset, so it counts from zero again.
    static func crossed(from last: Double, to used: Double, step: Double) -> Double? {
        guard step > 0 else { return nil }
        let base = used >= last ? last : 0
        let passed = (used / step).rounded(.down)
        return passed > (base / step).rounded(.down) ? passed * step : nil
    }
}

// MARK: - Achievements

struct Achievement: Identifiable {
    let id: String
    let name: String
    let detail: String
    let symbol: String
    var shame = false     // a badge you'd rather not earn: no XP, shown in red
}

enum Achievements {
    static let all: [Achievement] = [
        Achievement(id: "rateLimited", name: "Rate Limited", detail: "Hit 100% on any limit",
                    symbol: "bolt.trianglebadge.exclamationmark.fill"),
        Achievement(id: "phoenix", name: "Phoenix", detail: "Back at it within minutes of a session reset",
                    symbol: "flame.fill"),
        Achievement(id: "nightOwl", name: "Night Owl", detail: "Use Claude between 2am and 5am",
                    symbol: "moon.stars.fill"),
        Achievement(id: "codeMonkey", name: "Code Monkey", detail: "Claude Code is 75%+ of your week",
                    symbol: "chevron.left.forwardslash.chevron.right"),
        Achievement(id: "underBudget", name: "Room to Spare", detail: "Finish a week below 80%",
                    symbol: "leaf.fill"),
        // Keeps its old id so an earlier unlock carries over.
        Achievement(id: "bigSpender", name: "Over Budget", detail: "Spent 10+ in extra credits in a month",
                    symbol: "flame.fill", shame: true),
    ]
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Returns the ids whose conditions hold for this reading (already-unlocked ones included).
    static func evaluate(_ events: [WindowEvent], extra: ExtraUsage?, breakdown: [BreakdownRow],
                         now: Date = Date()) -> Set<String> {
        var hits = Set<String>()
        let d = UserDefaults.standard

        if events.contains(where: { $0.level == .maxed || $0.ended?.level == .maxed }) {
            hits.insert("rateLimited")
        }

        if let s = events.first(where: { $0.window.id == "five_hour" }) {
            if s.justReset, let r = s.ended?.resetAt { d.set(r.timeIntervalSince1970, forKey: "phoenix.resetAt") }
            let r = d.double(forKey: "phoenix.resetAt")
            // Polls are 5 minutes apart, so allow a little past 10 minutes.
            if r > 0, now.timeIntervalSince1970 - r <= 15 * 60, s.window.utilization > 0, s.ended == nil || s.justReset {
                hits.insert("phoenix")
            }
            let hour = Calendar.current.component(.hour, from: now)
            if (2..<5).contains(hour), let prev = s.previousUtil, s.window.utilization > prev {
                hits.insert("nightOwl")
            }
        }

        if let week = events.first(where: { $0.window.id == "seven_day" }) {
            if week.window.utilization >= 10,
               let code = breakdown.first(where: { $0.id == "claude_code" }), code.percent >= 75 {
                hits.insert("codeMonkey")
            }
            if let ended = week.ended, let u = ended.util, u > 0, u < 80 {
                hits.insert("underBudget")
            }
        }

        if let x = extra, x.enabled, (x.used ?? 0) >= 10 { hits.insert("bigSpender") }
        return hits
    }
}
