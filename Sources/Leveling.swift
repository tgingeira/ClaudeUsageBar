// Bit earns XP from good habits, all detected automatically from the usage readings:
// sessions that end without hitting the limit, weeks finished under the weekly limit
// (with a streak bonus), and achievements. Spending extra-usage credits costs XP, though never
// below the start of the current level. Levels unlock cosmetics drawn in Pet.swift.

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
                let earlier = (d.dictionary(forKey: "achievements") ?? [:]).keys
                    .filter { Achievements.byID[$0]?.shame == false }.count * 50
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
    static func process(_ events: [WindowEvent], newAchievements: Int, weekCreditsSpent: Double = 0) -> [XPGain] {
        var gains: [XPGain] = []

        if let s = events.first(where: { $0.window.id == "five_hour" }), let ended = s.ended,
           (ended.util ?? 0) > 0, ended.level < .maxed {
            gains.append(XPGain(amount: 5, reason: "session ended under the limit"))
        }

        if let w = events.first(where: { $0.window.id == "seven_day" }), let ended = w.ended {
            let u = ended.util ?? 0
            if ended.level < .maxed && u > 0 {
                // Paying for credits that week breaks the streak.
                streak = weekCreditsSpent >= 0.01 ? 0 : streak + 1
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

    /// Takes XP away without dropping below the start of the current level. Returns what was taken.
    @discardableResult
    static func lose(_ amount: Int) -> Int {
        let current = xp
        let new = max(info(current).floor, current - amount)
        xp = new
        return current - new
    }

    /// 10 XP per unit of currency spent on extra-usage credits since the last reading.
    /// The first reading only sets the baseline, so spending from before this existed isn't charged.
    static func chargeCredits(used: Double, currency: String) {
        let key = "credits.lastUsed"
        defer { d.set(used, forKey: key) }
        guard d.object(forKey: key) != nil else { return }
        let last = d.double(forKey: key)
        let spent = used >= last ? used - last : used    // a drop means the monthly allowance reset
        guard spent >= 0.005 else { return }
        let debt = d.double(forKey: "credits.xpDebt") + spent * 10
        let whole = Int(debt)
        d.set(debt - Double(whole), forKey: "credits.xpDebt")
        guard whole > 0 else { return }
        let taken = lose(whole)
        lastGain = taken > 0
            ? "−\(taken) XP: \(money(spent, currency)) of credits spent" + (taken < whole ? " (kept its level)" : "")
            : "\(money(spent, currency)) of credits spent (no XP left to lose at this level)"
    }

    /// One-time fix for XP given out before shame badges existed (Big Spender used to give +50).
    static func refundShameBadges() {
        guard !d.bool(forKey: "xp.shameRefund") else { return }
        d.set(true, forKey: "xp.shameRefund")
        guard d.object(forKey: "xp") != nil else { return }   // a fresh seed already skips them
        let shame = (d.dictionary(forKey: "achievements") ?? [:]).keys
            .filter { Achievements.byID[$0]?.shame == true }.count
        guard shame > 0 else { return }
        let taken = lose(50 * shame)
        lastGain = "−\(taken) XP: Over Budget is a badge of shame now, not an achievement"
            + (taken < 50 * shame ? " (kept its level)" : "")
    }
}
