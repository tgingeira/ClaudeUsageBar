// Docs mode: `CUB_DOCS_DIR=<dir> ClaudeUsageBar.app/Contents/MacOS/ClaudeUsageBar` fills the panel
// with made-up data (no network, nothing saved), renders the README images to <dir>, then quits.

import SwiftUI
import AppKit

enum DemoScenario: CaseIterable {
    case normal, close, blocked, burning, waking
}

@MainActor
enum DemoData {
    static let now = Date()
    static let weekReset = now.addingTimeInterval(4 * 86400 + 6 * 3600)
    static let currency = "EUR"

    /// A believable week so far: steady weekday-hours usage up to 29%, then the last hour of readings.
    static func samples() -> [Sample] {
        let start = weekReset.addingTimeInterval(-7 * 86400)
        let cal = Calendar.current
        func activity(_ d: Date) -> Double {
            let h = cal.component(.hour, from: d)
            if (9..<13).contains(h) || (14..<19).contains(h) { return 1 }
            return (20..<23).contains(h) ? 0.4 : 0
        }
        var times: [Date] = []
        var t = start
        while t < now.addingTimeInterval(-3600) { times.append(t); t.addTimeInterval(1800) }
        let total = max(1, times.map(activity).reduce(0, +))
        var cum = 0.0
        var out = times.map { d -> Sample in
            cum += activity(d)
            return Sample(t: d, five: nil, week: 29 * cum / total, fiveReset: nil, weekReset: weekReset, credits: 3.2)
        }
        let sessionReset = now.addingTimeInterval(2 * 3600 + 14 * 60)
        for m in stride(from: 60, through: 10, by: -10) {
            out.append(Sample(t: now.addingTimeInterval(Double(-m) * 60), five: 42 - Double(m) / 8,
                              week: 31 - Double(m) / 30, fiveReset: sessionReset, weekReset: weekReset, credits: 3.2))
        }
        return out
    }

    static func apply(_ s: DemoScenario, to store: UsageStore) {
        let session: Double, week: Double, sessionReset: TimeInterval, spent: Double
        switch s {
        case .normal: (session, week, sessionReset, spent) = (42, 31, 2 * 3600 + 14 * 60, 3.2)
        case .close: (session, week, sessionReset, spent) = (91, 64, 48 * 60, 3.2)
        case .blocked: (session, week, sessionReset, spent) = (100, 71, 72 * 60, 3.2)
        case .burning: (session, week, sessionReset, spent) = (100, 74, 72 * 60, 6.4)
        case .waking: (session, week, sessionReset, spent) = (2, 31, 5 * 3600 - 120, 3.2)
        }
        store.now = now
        store.lastUpdated = now
        store.error = nil
        store.plan = "pro"
        store.windows = [
            LimitWindow(id: "five_hour", label: "Session (5h)", utilization: session,
                        resetsAt: now.addingTimeInterval(sessionReset)),
            LimitWindow(id: "seven_day", label: "Weekly (all models)", utilization: week, resetsAt: weekReset),
        ]
        store.extra = ExtraUsage(enabled: true, used: spent, limit: 40, utilization: spent / 40 * 100,
                                 currency: currency, balance: nil, promo: nil)
        store.breakdown = [
            BreakdownRow(id: "claude_code", name: "Claude Code", percentOfLimit: week * 0.68, percent: 68),
            BreakdownRow(id: "chat", name: "Chat", percentOfLimit: week * 0.32, percent: 32),
        ]
        store.creditsDraining = s == .burning
        store.recentCreditSpend = s == .burning ? 1.8 : 0
        store.lastResetAt = s == .waking ? now.addingTimeInterval(-60) : nil

        let weekStart = weekReset.addingTimeInterval(-7 * 86400)
        let projects: [(String, Double)] = [("acme-web", 0.34), ("mobile-app", 0.22), ("data-pipeline", 0.17),
                                            ("design-system", 0.11), ("blog", 0.07), ("scratch", 0.05), ("infra", 0.04)]
        let dayWeights = [3.1, 4.4, 2.2, 0, 0, 0, 0]
        store.projectReport = ProjectReport(
            projects: projects.map { ProjectShare(id: "/demo/" + $0.0, name: $0.0, share: $0.1) },
            days: dayWeights.enumerated().map { DayActivity(id: weekStart.addingTimeInterval(Double($0.offset) * 86400),
                                                            weight: $0.element) },
            total: dayWeights.reduce(0, +))
        let lastEnd = weekStart
        store.report = WeekReport(start: lastEnd.addingTimeInterval(-7 * 86400), end: lastEnd, grade: "A",
                                  verdict: "Good week: steady and well used.", used: 74, hitLimit: false,
                                  busiestDay: lastEnd.addingTimeInterval(-4.5 * 86400), spreadFromLogs: false,
                                  topProject: "acme-web", topProjectShare: 0.31, sessionLimitHits: 1,
                                  achievements: ["Night Owl"], streak: 3)
        let day = 86400.0, t0 = now.timeIntervalSince1970
        store.unlocked = ["rateLimited": t0 - 20 * day, "codeMonkey": t0 - 18 * day,
                          "underBudget": t0 - 9 * day, "nightOwl": t0 - 6 * day, "phoenix": t0 - 2 * day]
        store.xp = 1180
        store.streak = 3
        store.lastGain = "+175 XP: week finished under the limit, made good use of the week, 3-week streak"
    }
}

@MainActor
enum DocsRenderer {
    static func render(_ store: UsageStore, to dir: String) {
        func png<V: View>(_ view: V, _ name: String) {
            let r = ImageRenderer(content: view.environment(\.colorScheme, .light))
            r.scale = 2
            guard let cg = r.cgImage,
                  let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
                NSLog("ClaudeUsageBar docs: couldn't render \(name)"); return
            }
            try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        func image<V: View>(_ view: V) -> Image {
            let r = ImageRenderer(content: view)
            r.scale = 2
            return r.cgImage.map { Image(decorative: $0, scale: 2) } ?? Image(systemName: "xmark")
        }

        // Hero: the open panel under the menu bar.
        DemoData.apply(.normal, to: store)
        png(ZStack(alignment: .top) {
            Wallpaper()
            VStack(spacing: 0) {
                FakeMenuBar(store: store, highlighted: true)
                HStack {
                    Spacer()
                    PanelCard(store: store, theme: .minimal, tab: .now, scheme: .dark).padding(.trailing, 150)
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
        }
        .frame(width: 820, height: 490), "hero.png")

        // The three tabs.
        png(HStack(alignment: .top, spacing: 22) {
            ForEach(PanelTab.allCases) { tab in
                PanelCard(store: store, theme: .minimal, tab: tab, scheme: .light)
            }
        }
        .padding(36)
        .background(LinearGradient(colors: [Color(hex: 0xE9EDF3), Color(hex: 0xD5DCE6)],
                                   startPoint: .top, endPoint: .bottom)), "tabs.png")

        // The themes, three to a row.
        let ids = ThemeID.allCases
        png(VStack(alignment: .leading, spacing: 30) {
            ForEach(Array(stride(from: 0, to: ids.count, by: 3)), id: \.self) { row in
                HStack(alignment: .top, spacing: 22) {
                    ForEach(ids[row..<min(row + 3, ids.count)]) { id in
                        VStack(spacing: 12) {
                            Text(id.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            PanelCard(store: store, theme: id, tab: .now, scheme: .dark)
                        }
                    }
                }
            }
        }
        .padding(36)
        .background(Color(hex: 0x15171C)), "themes.png")

        // The menu bar and Bit in each situation.
        let captions: [DemoScenario: String] = [
            .normal: "Plenty left", .close: "Close to a limit", .blocked: "Limit reached",
            .burning: "Paying with extra credits", .waking: "Just reset",
        ]
        var rows: [(String, Image, Image)] = []
        for s in DemoScenario.allCases {
            DemoData.apply(s, to: store)
            rows.append((captions[s] ?? "", image(MenuBarItem(store: store).padding(.horizontal, 8).padding(.vertical, 4)
                                                    .background(Color(hex: 0x2B2D33)).environment(\.colorScheme, .dark)),
                         image(PetCard(store: store, theme: Theme.get(.minimal)).frame(width: 300)
                                 .padding(10).background(Color.white).environment(\.colorScheme, .light))))
        }
        DemoData.apply(.normal, to: store)
        png(VStack(alignment: .leading, spacing: 14) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 18) {
                    Text(rows[i].0).font(.system(size: 13, weight: .semibold)).frame(width: 170, alignment: .leading)
                    rows[i].1.clipShape(RoundedRectangle(cornerRadius: 6)).frame(width: 190, alignment: .leading)
                    rows[i].2.clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black.opacity(0.08)))
                }
            }
        }
        .padding(30)
        .background(Color(hex: 0xF2F4F7)), "states.png")

        // Floating Bit in a few situations and themes.
        store.frame = 1   // eyes open
        let floating: [(String, Image)] = [(DemoScenario.normal, ThemeID.minimal), (.close, .ocean), (.burning, .forest)]
            .map { scenario, theme in
                DemoData.apply(scenario, to: store)
                return (captions[scenario] ?? "", image(FloatingBitView(store: store, themeOverride: theme)
                                                            .environment(\.colorScheme, .light)))
            }
        store.frame = 0
        DemoData.apply(.normal, to: store)
        png(HStack(spacing: 24) {
            ForEach(floating.indices, id: \.self) { i in
                VStack(spacing: 14) {
                    Text(floating[i].0).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    floating[i].1
                }
            }
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 6)
        .background(Wallpaper()), "floating.png")

        // Bit: moods and levels.
        let moods: [(Mood, String)] = [(.chill, "Chilling"), (.sweaty, "Sweating"), (.panic, "Panicking"),
                                       (.asleep, "Asleep"), (.waking, "Waking up"), (.broke, "Burning money")]
        png(VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 22) {
                ForEach(moods.indices, id: \.self) { i in
                    PetTile(image: Pet.image(moods[i].0, frame: 1, scale: 5, level: 1), caption: moods[i].1)
                }
            }
            HStack(spacing: 22) {
                ForEach(1...5, id: \.self) { lv in
                    PetTile(image: Pet.image(.chill, frame: 1, scale: 5, level: lv),
                            caption: "Level \(lv)" + (Leveling.unlocks[lv].map { ": " + String($0.split(separator: " ").last ?? "") } ?? ""))
                }
            }
        }
        .padding(30)
        .background(Color(hex: 0xF2F4F7)), "bit.png")

        // Notifications.
        let icon = Pet.image(.chill, frame: 1, scale: 2, level: 4)
        let report = store.report.map { ReportCard.notificationBody($0) } ?? ""
        png(ZStack {
            Wallpaper()
            VStack(spacing: 10) {
                NotificationCard(icon: icon, title: "Session limit reached",
                                 message: "Extra usage credits will be used until it resets. Resets in 1h 12m.")
                NotificationCard(icon: icon, title: "Session limit reset", message: "You're good to go — now at 0%.")
                NotificationCard(icon: icon, title: "Session limit in ~12 min",
                                 message: "That's at your pace over the last hour. Resets in 47m.")
                NotificationCard(icon: icon, title: "📋 Week report: A", message: report)
                NotificationCard(icon: icon, title: "🏆 Achievement unlocked: Night Owl", message: "Use Claude between 2am and 5am")
            }
            .padding(30)
        }
        .frame(width: 480), "notifications.png")

        NSApp.terminate(nil)
    }
}

// MARK: - Docs building blocks

private struct Wallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: 0x23315F), Color(hex: 0x6A3B7C), Color(hex: 0xE0795B)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// What the app shows in the menu bar.
private struct MenuBarItem: View {
    @ObservedObject var store: UsageStore
    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: Pet.image(store.mood, frame: 1, scale: 1, level: store.levelInfo.level))
            Text(store.menuBarTitle).font(.system(size: 13)).monospacedDigit().foregroundStyle(.white)
        }
    }
}

private struct FakeMenuBar: View {
    @ObservedObject var store: UsageStore
    var highlighted: Bool
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "apple.logo")
            Text("Finder").fontWeight(.bold)
            ForEach(["File", "Edit", "View", "Go", "Window", "Help"], id: \.self) { Text($0) }
            Spacer()
            MenuBarItem(store: store)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(highlighted ? 0.22 : 0)))
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(systemName: "magnifyingglass")
            Text(DemoData.now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(Color.black.opacity(0.28))
    }
}

private struct PanelCard: View {
    @ObservedObject var store: UsageStore
    let theme: ThemeID
    let tab: PanelTab
    let scheme: ColorScheme
    var body: some View {
        let t = Theme.get(theme)
        let dark = (t.colorScheme ?? scheme) == .dark
        UsagePanel(store: store, themeOverride: theme, tabOverride: tab, schemeOverride: scheme)
            .background(t.background ?? (dark ? Color(white: 0.17) : Color(white: 0.985)))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(dark ? 0.12 : 0), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black.opacity(dark ? 0 : 0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }
}

private struct PetTile: View {
    let image: NSImage
    let caption: String
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: image)
            Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(white: 0.3))
        }
        .frame(width: 110)
    }
}

private struct NotificationCard: View {
    let icon: NSImage
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: icon)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: 0x2B2D33)))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Text("now").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text(message).font(.system(size: 12)).foregroundStyle(Color(white: 0.2))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 400)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.97).opacity(0.95)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
