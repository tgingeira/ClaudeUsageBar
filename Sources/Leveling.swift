// Bit earns XP from good habits, all detected automatically from the usage readings:
// sessions that end without hitting the limit, weeks finished under the weekly limit
// (with a streak bonus), and achievements. Levels unlock cosmetics drawn in Pet.swift.

import Foundation

struct LevelInfo {
    let level: Int
    let xp: Int
    let floor: Int        // XP where this level started
    let next: Int         // XP needed for the next level
    var progress: Double { Double(xp - floor) / Double(max(1, next - floor)) }
}

struct XPGain {
    let amount: Int
    let reason: String
}

enum Leveling {
    /// XP needed to reach level 1, 2, 3, ... (after the last entry, +1000 per level).
    static let thresholds = [0, 100, 300, 700, 1500]

    static let unlocks: [Int: String] = [
        2: "It grew a leaf 🌱",
        3: "It sparkles now ✨",
        4: "It got a cozy scarf 🧣",
        5: "It earned a crown 👑",
    ]

    static func info(_ xp: Int) -> LevelInfo {
        var level = 1
        func need(_ l: Int) -> Int {
            l <= thresholds.count ? thresholds[l - 1] : thresholds.last! + (l - thresholds.count) * 1000
        }
        while xp >= need(level + 1) { level += 1 }
        return LevelInfo(level: level, xp: xp, floor: need(level), next: need(level + 1))
    }

    private static let d = UserDefaults.standard

    static var xp: Int {
        get {
            // First run: credit achievements unlocked before leveling existed.
            if d.object(forKey: "xp") == nil {
                let earlier = (d.dictionary(forKey: "achievements") ?? [:]).count * 50
                d.set(earlier, forKey: "xp")
            }
            return d.integer(forKey: "xp")
        }
        set { d.set(newValue, forKey: "xp") }
    }

    static var streak: Int {
        get { d.integer(forKey: "xp.streak") }
        set { d.set(newValue, forKey: "xp.streak") }
    }

    static var lastGain: String? {
        get { d.string(forKey: "xp.lastGain") }
        set { d.set(newValue, forKey: "xp.lastGain") }
    }

    /// Works out the XP earned by this reading and adds it. Each event only appears once
    /// (the tracker stores what it has seen), so nothing is counted twice.
    static func process(_ events: [WindowEvent], newAchievements: Int) -> [XPGain] {
        var gains: [XPGain] = []

        if let s = events.first(where: { $0.window.id == "five_hour" }), let ended = s.ended,
           (ended.util ?? 0) > 0, ended.level < .maxed {
            gains.append(XPGain(amount: 5, reason: "session ended under the limit"))
        }

        if let w = events.first(where: { $0.window.id == "seven_day" }), let ended = w.ended {
            let u = ended.util ?? 0
            if ended.level < .maxed && u > 0 {
                streak += 1
                gains.append(XPGain(amount: 100, reason: "week finished under the limit"))
                if u >= 50 { gains.append(XPGain(amount: 50, reason: "made good use of the week")) }
                if streak > 1 { gains.append(XPGain(amount: 25 * (streak - 1), reason: "\(streak)-week streak")) }
            } else if ended.level == .maxed {
                streak = 0
            }
        }

        if newAchievements > 0 {
            gains.append(XPGain(amount: 50 * newAchievements, reason: "achievement unlocked"))
        }

        let total = gains.reduce(0) { $0 + $1.amount }
        if total > 0 {
            xp += total
            lastGain = "+\(total) XP: " + gains.map(\.reason).joined(separator: ", ")
        }
        return gains
    }
}
