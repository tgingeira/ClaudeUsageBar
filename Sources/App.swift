// ClaudeUsageBar — a menu bar tracker for Claude plan usage limits and extra-usage credits,
// with themes, a pixel pet whose mood follows your usage, and achievements.

import SwiftUI
import AppKit
import Charts
import ServiceManagement

/// True when drawing the panel to PNG files (snapshot or docs mode), where native
/// controls can't be rendered and get drawn by hand instead.
let isRenderingImages = ProcessInfo.processInfo.environment["CUB_SNAPSHOT_DIR"] != nil
    || ProcessInfo.processInfo.environment["CUB_DOCS_DIR"] != nil

// MARK: - Store

@MainActor
final class UsageStore: ObservableObject {
    @Published var windows: [LimitWindow] = []
    @Published var extra: ExtraUsage?
    @Published var breakdown: [BreakdownRow] = []
    @Published var plan: String?
    @Published var error: String?
    @Published var lastUpdated: Date?
    @Published var loading = false
    @Published var thresholds = Thresholds()
    @Published var now = Date()
    @Published var frame = 0
    @Published var lastResetAt: Date?
    @Published var creditsDraining = false        // credits went up in the last 30 minutes
    @Published var recentCreditSpend: Double = 0  // credits spent in the last hour
    @Published var unlocked: [String: Double] =
        UserDefaults.standard.dictionary(forKey: "achievements") as? [String: Double] ?? [:]
    @Published var themeID: ThemeID = ThemeID(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .minimal {
        didSet { UserDefaults.standard.set(themeID.rawValue, forKey: "theme") }
    }
    @Published var petInMenuBar: Bool = UserDefaults.standard.object(forKey: "petInMenuBar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(petInMenuBar, forKey: "petInMenuBar") }
    }

    var theme: Theme { Theme.get(themeID) }
    @Published var tab: PanelTab = .now
    @Published var alarmSound: Bool = UserDefaults.standard.object(forKey: "alarmSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(alarmSound, forKey: "alarmSound") }
    }
    /// Notify each time this month's credit spending passes another multiple of this; 0 is off.
    @Published var creditAlertStep: Double = UserDefaults.standard.object(forKey: "creditAlert.step") as? Double ?? 25 {
        didSet { UserDefaults.standard.set(creditAlertStep, forKey: "creditAlert.step") }
    }
    private var hotKey: HotKey?
    @Published var hotKeyEnabled: Bool = UserDefaults.standard.object(forKey: "hotKey") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hotKeyEnabled, forKey: "hotKey"); applyHotKey() }
    }
    @Published var hotKeyFailed = false

    private func applyHotKey() {
        hotKey = nil
        guard hotKeyEnabled else { hotKeyFailed = false; return }
        hotKey = HotKey { HotKey.togglePanel() }
        hotKeyFailed = hotKey == nil
        if hotKeyFailed { NSLog("ClaudeUsageBar: couldn't register \(HotKey.display)") }
    }

    private var floatingBitController: FloatingBitController?
    @Published var floatingBit: Bool = UserDefaults.standard.bool(forKey: "floatingBit") {
        didSet { UserDefaults.standard.set(floatingBit, forKey: "floatingBit"); applyFloatingBit() }
    }

    private func applyFloatingBit() {
        guard !isRenderingImages else { return }
        if floatingBit {
            if floatingBitController == nil { floatingBitController = FloatingBitController(store: self) }
            floatingBitController?.show()
        } else {
            floatingBitController?.hide()
        }
    }

    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginItemNote: String?

    /// Registers this copy of the app as a login item (System Settings → General → Login Items).
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginItemNote = "Couldn't change Launch at login: \(error.localizedDescription)"
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval {
            loginItemNote = "Allow ClaudeUsageBar in System Settings → Login Items."
            SMAppService.openSystemSettingsLoginItems()
        } else if launchAtLogin || !on {
            loginItemNote = nil
        }
    }
    @Published var projectReport: ProjectReport?
    @Published var report = ReportCard.last
    @Published var xp = Leveling.xp
    @Published var streak = Leveling.streak
    @Published var lastGain = Leveling.lastGain
    var levelInfo: LevelInfo { Leveling.info(xp) }
    let history: History
    private let scanner = LogScanner()

    private var timers: [Timer] = []
    private var lastResetRefresh: Date?
    private var lastAttempt: Date?

    /// How often to check: every 5 minutes normally, faster as a limit gets close,
    /// so alerts land on time. Gentle with the endpoint: never more than once a minute.
    var refreshInterval: TimeInterval {
        if error != nil { return 300 }
        var i: TimeInterval = 300
        for w in windows {
            if w.utilization >= 100 {
                // Nothing changes until it resets (the tick catches that), unless credits are draining.
                if extra?.enabled == true { i = min(i, 120) }
            } else if w.utilization >= thresholds.critical {
                i = min(i, 60)
            } else if w.utilization >= thresholds.warning {
                i = min(i, 120)
            }
        }
        if let s = sessionFullIn, s < 30 * 60 { i = min(i, 60) }
        return i
    }

    init() {
        // Docs mode: made-up data, no network, no saved state touched. Renders images and quits.
        if let dir = ProcessInfo.processInfo.environment["CUB_DOCS_DIR"] {
            history = History(demo: DemoData.samples())
            DemoData.apply(.normal, to: self)
            Task { @MainActor in DocsRenderer.render(self, to: dir) }
            return
        }
        history = History()
        Notifier.requestPermission()
        Leveling.refundShameBadges()
        xp = Leveling.xp
        applyHotKey()
        DispatchQueue.main.async { [weak self] in self?.applyFloatingBit() }   // once NSApp is ready
        Task { await refresh() }
        // Keeps the countdown current, refreshes on the adaptive schedule,
        // and right after a limit that was near or at 100% resets.
        timers.append(Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        })
        // Pet animation.
        timers.append(Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.frame &+= 1 }
        })
    }

    private func tick() {
        now = Date()
        guard !loading else { return }
        let resetPassed = windows.contains {
            $0.utilization >= thresholds.warning && ($0.resetsAt.map { $0.addingTimeInterval(30) <= now } ?? false)
        }
        if resetPassed, lastResetRefresh.map({ now.timeIntervalSince($0) > 120 }) ?? true {
            lastResetRefresh = now
            Task { await refresh() }
        } else if now.timeIntervalSince(lastAttempt ?? .distantPast) >= refreshInterval - 5 {
            Task { await refresh() }
        }
    }

    func refresh() async {
        loading = true
        lastAttempt = Date()
        defer { loading = false }
        do {
            let r = try await UsageAPI.fetch()
            windows = r.windows; extra = r.extra; breakdown = r.breakdown; plan = r.plan
            thresholds = r.thresholds
            error = nil
            lastUpdated = Date()
            now = Date()

            let events = Tracker.update(windows: r.windows, thresholds: r.thresholds)
            Notifier.handle(events, extraEnabled: r.extra?.enabled ?? false, alarm: alarmSound)
            if events.contains(where: { $0.justReset }) { lastResetAt = Date() }

            let fresh = Achievements.evaluate(events, extra: r.extra, breakdown: r.breakdown)
                .filter { unlocked[$0] == nil }
            for id in fresh.sorted() {
                unlocked[id] = Date().timeIntervalSince1970
                guard let a = Achievements.byID[id] else { continue }
                Notifier.send(a.shame ? "💸 Badge of shame: \(a.name)" : "🏆 Achievement unlocked: \(a.name)", a.detail)
            }
            if !fresh.isEmpty { UserDefaults.standard.set(unlocked, forKey: "achievements") }

            let before = Leveling.info(Leveling.xp).level
            let weekEnd = events.first { $0.window.id == "seven_day" }?.ended?.resetAt
            let weekSpent = weekEnd.map { history.creditsSpent(from: $0.addingTimeInterval(-7 * 86400), to: $0) } ?? 0
            let earned = fresh.filter { Achievements.byID[$0]?.shame == false }.count
            if !Leveling.process(events, newAchievements: earned, weekCreditsSpent: weekSpent).isEmpty {
                let after = Leveling.info(Leveling.xp).level
                if after > before {
                    Notifier.send("\(Pet.name) reached level \(after)!", Leveling.unlocks[after] ?? "Keep it up.")
                }
            }
            if let x = r.extra, x.enabled, let used = x.used { Leveling.chargeCredits(used: used, currency: x.currency) }
            xp = Leveling.xp; streak = Leveling.streak; lastGain = Leveling.lastGain

            if let w = events.first(where: { $0.window.id == "seven_day" }), let ended = w.ended {
                await makeReport(ended, newReset: w.window.resetsAt)
            }
            history.record(r.windows, extra: r.extra)
            let t = Date()
            creditsDraining = history.creditsSpent(from: t.addingTimeInterval(-1800), to: t) >= 0.01
            recentCreditSpend = history.creditsSpent(from: t.addingTimeInterval(-3600), to: t)
            notifyCreditSpend()
            notifyCreditTotal()
            notifyForecast()
            notifySessionPace()
            await scanProjects()
            if let dir = ProcessInfo.processInfo.environment["CUB_SNAPSHOT_DIR"] {
                if report == nil { report = await previewReport() }
                snapshot(to: dir)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Debug aid: CUB_SNAPSHOT_DIR=/some/dir renders the panel and floating Bit in every
    /// theme plus the menu bar label to PNGs after the first refresh, then quits. No screen permissions needed.
    private func snapshot(to dir: String) {
        func write<V: View>(_ view: V, _ name: String) {
            let r = ImageRenderer(content: view)
            r.scale = 2
            if let cg = r.cgImage,
               let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        for id in ThemeID.allCases {
            for tab in PanelTab.allCases {
                write(UsagePanel(store: self, themeOverride: id, tabOverride: tab)
                        .background(dark ? Color(white: 0.16) : .white),
                      "panel-\(id.rawValue)-\(tab.rawValue.lowercased()).png")
            }
            write(FloatingBitView(store: self, themeOverride: id).background(dark ? Color(white: 0.16) : .white),
                  "floating-\(id.rawValue).png")
        }
        write(HStack(spacing: 3) {
            Image(nsImage: Pet.image(mood, frame: 1, scale: 1, level: levelInfo.level, theme: themeID))
            Text(menuBarTitle).font(.system(size: 13)).monospacedDigit()
        }.padding(6).background(Color(nsColor: .windowBackgroundColor)), "menubar.png")
        NSApp.terminate(nil)
    }

    /// Builds and announces the report for the week that just ended. Must run before
    /// scanProjects moves the log scanner on to the new week.
    private func makeReport(_ ended: EndedPeriod, newReset: Date?) async {
        guard let end = ended.resetAt ?? newReset?.addingTimeInterval(-7 * 86400) else { return }
        let start = end.addingTimeInterval(-7 * 86400)
        let scanner = self.scanner
        let logs = await Task.detached(priority: .utility) { scanner.period(from: start, to: end) }.value
        let r = ReportCard.make(start: start, end: end, used: ended.util ?? 0, hitLimit: ended.level == .maxed,
                                history: history.samples, slicesFromLogs: logs.slices, projects: logs.projects,
                                unlocked: unlocked, streak: streak,
                                creditsSpent: history.creditsSpent(from: start, to: end), currency: currency)
        ReportCard.last = r
        report = r
        Notifier.send("📋 Week report: \(r.grade)", ReportCard.notificationBody(r))
    }

    /// Debug aid for snapshots: a report for the week so far, without saving or notifying.
    func previewReport() async -> WeekReport? {
        guard let w = weekWindow, let end = w.resetsAt else { return nil }
        let start = end.addingTimeInterval(-7 * 86400)
        let scanner = self.scanner
        let logs = await Task.detached { scanner.period(from: start, to: end) }.value
        return ReportCard.make(start: start, end: end, used: w.utilization, hitLimit: w.utilization >= 100,
                               history: history.samples, slicesFromLogs: logs.slices, projects: logs.projects,
                               unlocked: unlocked, streak: streak,
                               creditsSpent: history.creditsSpent(from: start, to: end), currency: currency)
    }

    private func scanProjects() async {
        let since = weekWindow?.resetsAt?.addingTimeInterval(-7 * 86400) ?? Date().addingTimeInterval(-7 * 86400)
        let scanner = self.scanner
        projectReport = await Task.detached(priority: .utility) { scanner.scan(since: since) }.value
    }

    /// One heads-up per week when the forecast says you'll run out before the reset.
    private func notifyForecast() {
        guard let w = weekWindow, w.utilization >= 30, case .hit(let d)? = weeklyForecast,
              let reset = w.resetsAt else { return }
        let key = "forecast.notified", period = String(Int(reset.timeIntervalSince1970 / 3600))
        guard UserDefaults.standard.string(forKey: key) != period else { return }
        UserDefaults.standard.set(period, forKey: key)
        Notifier.send("Heads up: weekly limit by \(weekdayTime(d))",
                      "At your pace over the last day you'll run out before it resets \(weekdayTime(reset)).")
    }

    var currency: String { extra?.currency ?? "USD" }

    /// Credits spent in the last 7 days; nil when the saved readings don't go back far enough to tell.
    var weekCreditSpend: Double? {
        let from = now.addingTimeInterval(-7 * 86400)
        guard history.hasCreditReading(before: from) else { return nil }
        return history.creditsSpent(from: from, to: now)
    }

    /// Credits are never "fine" while they're being spent, but a week without spending is.
    var creditSeverity: Severity {
        guard (extra?.used ?? 0) >= 0.01 else { return .normal }
        return (weekCreditSpend ?? .infinity) >= 0.01 ? .warning : .normal
    }

    /// One notice per session, the first time it starts costing credits.
    private func notifyCreditSpend() {
        guard creditsDraining else { return }
        let reset = blockingWindow?.resetsAt ?? sessionWindow?.resetsAt
        let key = "creditSpend.notified", period = reset.map { String(Int($0.timeIntervalSince1970 / 600)) } ?? "none"
        guard UserDefaults.standard.string(forKey: key) != period else { return }
        UserDefaults.standard.set(period, forKey: key)
        let free = timeUntil(blockingWindow?.resetsAt).map { "Free again in \($0). " } ?? ""
        Notifier.send("💸 Spending credits now", free + "\(Pet.name) loses 10 XP per \(money(1, currency)) spent.")
    }

    /// A notice each time this month's total passes another step. The first reading only sets the
    /// baseline, so spending from before this existed isn't announced.
    private func notifyCreditTotal() {
        guard let x = extra, x.enabled, let used = x.used else { return }
        let d = UserDefaults.standard, key = "creditAlert.lastUsed"
        let last = d.object(forKey: key) as? Double
        d.set(used, forKey: key)
        guard let last, let mark = CreditAlert.crossed(from: last, to: used, step: creditAlertStep) else { return }
        Notifier.send("💸 Over \(money(mark, x.currency)) in credits this month",
                      "You've spent \(money(used, x.currency)) so far."
                          + (x.remaining.map { " \(money($0, x.currency)) left under your limit." } ?? ""))
    }

    /// One heads-up per session when the last hour's pace fills it within 15 minutes.
    private func notifySessionPace() {
        guard let w = sessionWindow, w.utilization < 100, let reset = w.resetsAt,
              let left = sessionFullIn, left <= 15 * 60, reset.timeIntervalSince(now) > left else { return }
        let key = "sessionPace.notified", period = String(Int(reset.timeIntervalSince1970 / 600))
        guard UserDefaults.standard.string(forKey: key) != period else { return }
        UserDefaults.standard.set(period, forKey: key)
        let mins = max(1, Int((left / 60).rounded()))
        Notifier.send("Session limit in ~\(mins) min",
                      "That's at your pace over the last hour. \(resetText(reset).capitalizedFirst).")
    }

    // MARK: Derived state

    var weekWindow: LimitWindow? { windows.first { $0.id == "seven_day" } }
    var sessionWindow: LimitWindow? { windows.first { $0.id == "five_hour" } }
    var weeklyForecast: WeeklyForecast? { Forecaster.weekly(weekWindow, history: history.samples, now: now) }
    var sessionFullIn: TimeInterval? { Forecaster.sessionFullIn(sessionWindow, history: history.samples, now: now) }

    /// Weekly % over the current week: 0 at the start, every saved reading, and now.
    var weekPoints: [ChartPoint] {
        guard let w = weekWindow, let reset = w.resetsAt else { return [] }
        let start = reset.addingTimeInterval(-7 * 86400)
        var pts = [ChartPoint(t: start, v: 0)]
        pts += history.samples.filter { samePeriod($0.weekReset, reset) && $0.t > start }
            .compactMap { s in s.week.map { ChartPoint(t: s.t, v: $0) } }
        if (pts.last?.t ?? .distantPast) < now.addingTimeInterval(-60) { pts.append(ChartPoint(t: now, v: w.utilization)) }
        return pts
    }

    /// The maxed-out limit that resets last, i.e. the one you're actually waiting on.
    var blockingWindow: LimitWindow? {
        windows.filter { $0.utilization >= 100 && ($0.resetsAt ?? .distantPast) > now }
            .max { ($0.resetsAt ?? .distantPast) < ($1.resetsAt ?? .distantPast) }
    }

    var worstSeverity: Severity {
        windows.map { severity($0.utilization, thresholds) }.max() ?? .normal
    }

    /// Weekly usage relative to how much of the week has gone by: 1.0 means exactly on pace.
    var weeklyPace: Double? {
        guard let w = windows.first(where: { $0.id == "seven_day" }), let r = w.resetsAt else { return nil }
        let elapsed = 1 - r.timeIntervalSince(now) / (7 * 86400)
        guard elapsed > 0.05 else { return nil }
        return (w.utilization / 100) / elapsed
    }

    var mood: Mood {
        if creditsDraining { return .broke }
        if blockingWindow != nil { return .asleep }
        if let r = lastResetAt, now.timeIntervalSince(r) < 600 { return .waking }
        switch worstSeverity {
        case .critical, .maxed: return .panic
        case .warning: return .sweaty
        case .normal: break
        }
        if let p = weeklyPace, p > 1.25,
           (windows.first { $0.id == "seven_day" }?.utilization ?? 0) >= 20 { return .sweaty }
        return .chill
    }

    var moodText: (title: String, detail: String) {
        let n = Pet.name
        switch mood {
        case .asleep:
            let left = timeUntil(blockingWindow?.resetsAt) ?? "soon"
            if extra?.enabled == true, (extra?.remaining ?? 1) > 0 {
                return ("\(n) is asleep", "Now costs credits. Free in \(left).")
            }
            return ("\(n) is asleep", "Limit reached. Back in \(left).")
        case .broke:
            let free = timeUntil(blockingWindow?.resetsAt).map { " Free again in \($0)." } ?? ""
            return ("\(n) is burning money", "\(money(recentCreditSpend, currency)) of credits in the last hour.\(free)")
        case .waking: return ("\(n) just woke up", "A limit reset. Go build something!")
        case .panic: return ("\(n) is panicking", "Almost out. Pace yourself.")
        case .sweaty:
            return worstSeverity >= .warning
                ? ("\(n) is sweating", "Getting close to a limit.")
                : ("\(n) is sweating", "You're burning through the week fast.")
        case .chill: return ("\(n) is chilling", "You're on pace.")
        }
    }

    var menuBarTitle: String {
        if windows.isEmpty { return error == nil ? "…" : "!" }
        if creditsDraining, let used = extra?.used {
            let left = blockingWindow?.resetsAt.map { " · " + shortDuration($0.timeIntervalSince(now)) } ?? ""
            return "−" + money(used, currency) + left
        }
        if let b = blockingWindow, let r = b.resetsAt {
            return "back in " + shortDuration(r.timeIntervalSince(now))
        }
        let five = windows.first { $0.id == "five_hour" }
        let week = windows.first { $0.id == "seven_day" }
        return [five.map { "\(Int($0.utilization.rounded()))%" },
                week.map { "\(Int($0.utilization.rounded()))%" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Menu bar icon (when the pet is off)

/// Menu bar labels are drawn as monochrome templates, so a colored icon has to be a
/// non-template NSImage. Normal state stays a template so it matches light/dark menu bars.
func menuBarIcon(_ s: Severity) -> NSImage {
    let name = s == .maxed ? "hourglass" : "gauge.with.needle"
    let base = NSImage(systemSymbolName: name, accessibilityDescription: "Claude usage")!
    let size = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    guard s != .normal else {
        let img = base.withSymbolConfiguration(size)!
        img.isTemplate = true
        return img
    }
    let color: NSColor = s == .warning ? .systemOrange : .systemRed
    let img = base.withSymbolConfiguration(size.applying(.init(paletteColors: [color])))!
    img.isTemplate = false
    return img
}

// MARK: - Views

struct UsageRow: View {
    let theme: Theme
    let label: String
    let utilization: Double     // percent used
    let severity: Severity
    let detail: String
    var remainingOverride: String? = nil
    var showsBar = true
    var valueColor: Color? = nil    // nil keeps the normal text color

    var body: some View {
        let remaining = theme.showsRemaining
        let shown = remaining ? max(0, 100 - utilization) : utilization
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(theme.font(12, .medium))
                Spacer()
                Text(remainingOverride ?? "\(Int(shown.rounded()))%")
                    .font(theme.font(12, .semibold)).monospacedDigit()
                    .foregroundStyle(valueColor ?? theme.foreground)
            }
            if showsBar { ThemedBar(theme: theme, fraction: shown / 100, color: theme.color(severity)) }
            if !detail.isEmpty {
                Text(detail).font(theme.font(10)).foregroundStyle(theme.secondary)
            }
        }
    }
}

struct PetCard: View {
    @ObservedObject var store: UsageStore
    let theme: Theme
    var body: some View {
        let text = store.moodText
        HStack(spacing: 12) {
            let lv = store.levelInfo
            Image(nsImage: Pet.image(store.mood, frame: store.frame, scale: 3, level: lv.level, theme: theme.id))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(text.title).font(theme.font(13, .semibold))
                    Text("Lv \(lv.level)").font(theme.font(10, .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(theme.badge.opacity(0.25)))
                        .foregroundStyle(theme.badge)
                }
                Text(text.detail).font(theme.font(11)).foregroundStyle(theme.secondary)
                if let p = store.weeklyPace {
                    Text(String(format: "Week pace %.1f×", p) + (store.streak > 0 ? "  🔥 \(store.streak)-week streak" : ""))
                        .font(theme.font(10)).foregroundStyle(theme.secondary)
                        .help("Weekly usage relative to how much of the week has passed. 1.0× is exactly on pace. The streak counts weeks finished under the weekly limit.")
                }
                HStack(spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.track)
                            Capsule().fill(theme.badge).frame(width: max(3, g.size.width * lv.progress))
                        }
                    }
                    .frame(height: 4)
                    Text("\(lv.xp - lv.floor)/\(lv.next - lv.floor) XP")
                        .font(theme.font(9)).foregroundStyle(theme.secondary).monospacedDigit()
                }
                .padding(.top, 2)
                .help((store.lastGain.map { "Last: \($0)\n" } ?? "") + "XP: +5 per session ended under the limit, +100 per week under the weekly limit (+50 if you used half of it), +25 per streak week, +50 per achievement. −10 per \(money(1, store.currency)) of extra credits spent (never below the level's start)."
                      + (Leveling.unlocks[lv.level + 1].map { "\nNext level: \($0)" } ?? ""))
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: theme.squareCorners ? 0 : 8).fill(theme.track.opacity(0.6)))
    }
}

struct ChartPoint: Identifiable {
    let t: Date
    let v: Double
    var id: Date { t }
}

struct WeekChart: View {
    let theme: Theme
    let points: [ChartPoint]
    let start: Date
    let end: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(theme.chartTitle).font(theme.font(11)).foregroundStyle(theme.secondary)
            Chart {
                LineMark(x: .value("Time", start), y: .value("Used", 0), series: .value("Line", "Even pace"))
                    .foregroundStyle(theme.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                LineMark(x: .value("Time", end), y: .value("Used", 100), series: .value("Line", "Even pace"))
                    .foregroundStyle(theme.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(points) { p in
                    LineMark(x: .value("Time", p.t), y: .value("Used", p.v), series: .value("Line", "You"))
                        .foregroundStyle(theme.normal)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let last = points.last {
                    PointMark(x: .value("Time", last.t), y: .value("Used", last.v))
                        .foregroundStyle(theme.normal).symbolSize(30)
                }
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine().foregroundStyle(theme.track)
                    AxisValueLabel(format: .dateTime.weekday(.narrow)).foregroundStyle(theme.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 50, 100]) { v in
                    AxisGridLine().foregroundStyle(theme.track)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }.foregroundStyle(theme.secondary)
                }
            }
            .frame(height: 80)
        }
    }
}

struct ProjectsSection: View {
    let theme: Theme
    let report: ProjectReport

    var body: some View {
        let top = Array(report.projects.prefix(5))
        let other = report.projects.dropFirst(5).reduce(0) { $0 + $1.share }
        VStack(alignment: .leading, spacing: 4) {
            Text(theme.projectsTitle).font(theme.font(11)).foregroundStyle(theme.secondary)
                .help("Estimated from Claude Code's local session logs: token counts weighted by model price. Doesn't include chats or Claude Code on other devices.")
            Chart(report.days) { d in
                BarMark(x: .value("Day", d.id, unit: .day), y: .value("Usage", d.weight))
                    .foregroundStyle(theme.normal.opacity(Calendar.current.isDateInToday(d.id) ? 1 : 0.6))
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).foregroundStyle(theme.secondary)
                }
            }
            .frame(height: 36)
            ForEach(top) { p in shareRow(p.name, p.share) }
            if other > 0.005 { shareRow("Other", other) }
        }
    }

    private func shareRow(_ name: String, _ share: Double) -> some View {
        HStack(spacing: 8) {
            Text(name).font(theme.font(11)).lineLimit(1).truncationMode(.middle)
                .frame(width: 130, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.track)
                    Capsule().fill(theme.normal).frame(width: max(2, g.size.width * share))
                }
            }
            .frame(height: 4)
            Text("\(Int((share * 100).rounded()))%").font(theme.font(11)).monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

struct ReportCardView: View {
    let theme: Theme
    let report: WeekReport

    var body: some View {
        let r = report
        VStack(alignment: .leading, spacing: 6) {
            Text(theme.reportTitle).font(theme.font(11)).foregroundStyle(theme.secondary)
            HStack(alignment: .top, spacing: 10) {
                Text(r.grade)
                    .font(.system(size: 28, weight: .heavy, design: theme.design == .default ? .rounded : theme.design))
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: theme.squareCorners ? 0 : 8).fill(gradeColor.opacity(0.2)))
                    .foregroundStyle(gradeColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.verdict).font(theme.font(11, .medium)).fixedSize(horizontal: false, vertical: true)
                    Text(line1).font(theme.font(10)).foregroundStyle(theme.secondary)
                    if let line2 { Text(line2).font(theme.font(10)).foregroundStyle(theme.secondary) }
                    if let topProjectLine {
                        Text(topProjectLine).font(theme.font(10)).foregroundStyle(theme.secondary)
                    }
                    if let c = r.creditsSpent {
                        Text("−" + money(c, r.currency ?? "USD") + " in extra credits")
                            .font(theme.font(10, .semibold)).foregroundStyle(theme.critical)
                    }
                    if !r.achievements.isEmpty {
                        Text("Unlocked: " + r.achievements.joined(separator: ", "))
                            .font(theme.font(10)).foregroundStyle(theme.badge)
                    }
                }
            }
            .help(r.spreadFromLogs
                  ? "How evenly the week was spread is estimated from Claude Code activity on this Mac (the app hadn't saved a full week of readings yet)."
                  : "Grade: half how much of the week you used, half how evenly it was spread over the seven days.")
        }
    }

    private var gradeColor: Color {
        switch report.grade {
        case "S": return theme.badge
        case "A": return theme.normal
        case "B": return theme.warning
        default: return theme.critical
        }
    }

    private var line1: String {
        let range = report.start.formatted(.dateTime.month(.abbreviated).day()) + "–"
            + report.end.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day())
        var s = "\(range) · \(Int(report.used.rounded()))% used"
        if report.sessionLimitHits > 0 {
            s += " · session limit hit \(report.sessionLimitHits)×"
        }
        return s
    }

    /// Projects come from this Mac's session logs, unlike the rest of the report.
    private var topProjectLine: String? {
        guard let p = report.topProject, let s = report.topProjectShare else { return nil }
        return "Top on this Mac: \(p) (\(Int((s * 100).rounded()))%)"
    }

    private var line2: String? {
        var parts: [String] = []
        if let d = report.busiestDay { parts.append("Busiest: \(weekdayName(d))") }
        if report.streak > 0 { parts.append("🔥 \(report.streak)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum PanelTab: String, CaseIterable, Identifiable {
    case now = "Now", week = "Week", trophies = "Trophies"
    var id: String { rawValue }
}

/// A themed tab bar (drawn by hand so it matches every theme).
struct TabBar: View {
    let theme: Theme
    @Binding var selection: PanelTab
    var body: some View {
        HStack(spacing: 4) {
            ForEach(PanelTab.allCases) { tab in
                let on = tab == selection
                Button { selection = tab } label: {
                    Text(theme.id == .terminal ? tab.rawValue.lowercased() : theme.id == .rpg ? tab.rawValue.uppercased() : tab.rawValue)
                        .font(theme.font(11, on ? .bold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: theme.squareCorners ? 0 : 6)
                            .fill(on ? theme.normal.opacity(0.22) : Color.clear))
                        .foregroundStyle(on ? theme.normal : theme.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: theme.squareCorners ? 0 : 8).fill(theme.track.opacity(0.6)))
    }
}

struct AchievementList: View {
    @ObservedObject var store: UsageStore
    let theme: Theme
    var body: some View {
        let good = Achievements.all.filter { !$0.shame }
        let count = good.filter { store.unlocked[$0.id] != nil }.count
        let shamed = Achievements.all.filter { $0.shame && store.unlocked[$0.id] != nil }.count
        VStack(alignment: .leading, spacing: 8) {
            Text("\(theme.achievementsTitle) \(count)/\(good.count)" + (shamed > 0 ? " · \(shamed) shame" : ""))
                .font(theme.font(11)).foregroundStyle(theme.secondary)
            ForEach(Achievements.all) { a in
                let when = store.unlocked[a.id].map { Date(timeIntervalSince1970: $0) }
                let tint = a.shame ? theme.critical : theme.badge
                HStack(spacing: 10) {
                    ZStack {
                        if theme.id == .rpg { Rectangle().fill(when != nil ? tint.opacity(0.25) : theme.track) }
                        else { Circle().fill(when != nil ? tint.opacity(0.22) : theme.track) }
                        Image(systemName: when != nil ? a.symbol : (a.shame ? "hand.thumbsdown.fill" : "lock.fill"))
                            .font(.system(size: when != nil ? 12 : 9))
                            .foregroundStyle(when != nil ? tint : theme.secondary.opacity(0.7))
                    }
                    .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name + (a.shame ? " (shame)" : "")).font(theme.font(12, .semibold))
                            .foregroundStyle(when != nil ? (a.shame ? theme.critical : theme.foreground) : theme.secondary)
                        Text(a.detail + (when.map { " · " + $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""))
                            .font(theme.font(10)).foregroundStyle(theme.secondary)
                    }
                }
            }
        }
    }
}

struct LevelSummary: View {
    @ObservedObject var store: UsageStore
    let theme: Theme
    var body: some View {
        let lv = store.levelInfo
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Pet.name) · level \(lv.level) · \(lv.xp) XP").font(theme.font(12, .semibold))
            if let next = Leveling.unlocks[lv.level + 1] {
                Text("Level \(lv.level + 1) in \(lv.next - lv.xp) XP: \(next)").font(theme.font(10)).foregroundStyle(theme.secondary)
            }
            if let g = store.lastGain { Text("Last: \(g)").font(theme.font(10)).foregroundStyle(theme.secondary) }
            Text("+5 per session ended under the limit · +100 per week under the weekly limit (+50 if you used half) · +25 per streak week · +50 per achievement · −10 per \(money(1, store.currency)) of extra credits spent (never below the level's start)")
                .font(theme.font(10)).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct UsagePanel: View {
    @ObservedObject var store: UsageStore
    var themeOverride: ThemeID? = nil
    var tabOverride: PanelTab? = nil
    var schemeOverride: ColorScheme? = nil

    @ViewBuilder
    private func nowTab(_ theme: Theme) -> some View {
        PetCard(store: store, theme: theme)

        if let err = store.error {
            Text(err).font(theme.font(11)).foregroundStyle(theme.critical)
                .fixedSize(horizontal: false, vertical: true)
        }

        ForEach(store.windows) { w in
            let suffix = w.id == "seven_day" ? theme.forecastSuffix(weekly: store.weeklyForecast)
                : w.id == "five_hour" ? theme.forecastSuffix(sessionFullIn: store.sessionFullIn) : ""
            UsageRow(theme: theme, label: theme.label(w), utilization: w.utilization,
                     severity: severity(w.utilization, store.thresholds), detail: theme.detail(w) + suffix)
        }

        if let x = store.extra {
            Divider().overlay(theme.track)
            extraRow(x, theme)
        }
    }

    @ViewBuilder
    private func weekTab(_ theme: Theme) -> some View {
        if let w = store.weekWindow, let reset = w.resetsAt {
            WeekChart(theme: theme, points: store.weekPoints,
                      start: reset.addingTimeInterval(-7 * 86400), end: reset)
        }

        let rows = store.breakdown.filter { $0.percentOfLimit > 0 }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.breakdownTitle).font(theme.font(11)).foregroundStyle(theme.secondary)
                ForEach(rows) { b in
                    HStack {
                        Text(b.name).font(theme.font(11))
                        Spacer()
                        Text("\(Int(b.percentOfLimit.rounded()))%").font(theme.font(11)).monospacedDigit()
                    }
                }
            }
        }

        if let report = store.projectReport, report.total > 0 {
            ProjectsSection(theme: theme, report: report)
        }

        if let r = store.report {
            Divider().overlay(theme.track)
            ReportCardView(theme: theme, report: r)
        } else {
            Text("Your first report card arrives when the week resets.")
                .font(theme.font(10)).foregroundStyle(theme.secondary)
        }
    }

    @ViewBuilder
    private func trophiesTab(_ theme: Theme) -> some View {
        LevelSummary(store: store, theme: theme)
        Divider().overlay(theme.track)
        AchievementList(store: store, theme: theme)
    }

    var body: some View {
        let theme = themeOverride.map(Theme.get) ?? store.theme
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(theme.title).font(.system(size: 15, weight: .bold, design: theme.titleDesign))
                if let plan = store.plan {
                    Text(theme.id == .terminal ? "--plan=\(plan)" : plan.capitalized)
                        .font(theme.font(11)).foregroundStyle(theme.secondary)
                }
                Spacer()
                if store.loading && !isRenderingImages { ProgressView().controlSize(.small) }
                if isRenderingImages {
                    Image(systemName: "gearshape").foregroundStyle(theme.secondary)
                } else {
                Menu {
                    Picker("Theme", selection: $store.themeID) {
                        ForEach(ThemeID.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Show \(Pet.name) in menu bar", isOn: $store.petInMenuBar)
                    Toggle("Show floating \(Pet.name)", isOn: $store.floatingBit)
                    Toggle("Open with \(HotKey.display)" + (store.hotKeyFailed ? " (in use by another app)" : ""),
                           isOn: $store.hotKeyEnabled)
                    Toggle("Alarm sound at 100% and on reset", isOn: $store.alarmSound)
                    Picker("Credit spending alerts", selection: $store.creditAlertStep) {
                        Text("Off").tag(0.0)
                        ForEach(CreditAlert.steps, id: \.self) {
                            Text("Every \(money($0, store.currency)) in a month").tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                    Toggle("Launch at login", isOn: Binding(get: { store.launchAtLogin },
                                                            set: { store.setLaunchAtLogin($0) }))
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                }
            }

            if let note = store.loginItemNote {
                Text(note).font(theme.font(10)).foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TabBar(theme: theme, selection: tabOverride.map { .constant($0) } ?? $store.tab)

            switch tabOverride ?? store.tab {
            case .now: nowTab(theme)
            case .week: weekTab(theme)
            case .trophies: trophiesTab(theme)
            }

            Divider().overlay(theme.track)
            HStack {
                if let t = store.lastUpdated {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Updated \(t.formatted(date: .omitted, time: .shortened))")
                        if store.refreshInterval < 300 {
                            Text("every \(Int(store.refreshInterval / 60))m")
                        }
                    }
                    .font(theme.font(10)).foregroundStyle(theme.secondary).lineLimit(1)
                }
                Spacer()
                Button("Refresh") { Task { await store.refresh() } }
                Button("Usage page") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!) }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .foregroundStyle(theme.foreground)
        .padding(14)
        .frame(width: 320)
        .background(theme.background ?? .clear)
        .environment(\.colorScheme, theme.colorScheme ?? schemeOverride ?? systemScheme)
    }

    private var systemScheme: ColorScheme {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    @ViewBuilder
    private func extraRow(_ x: ExtraUsage, _ theme: Theme) -> some View {
        if x.enabled, let used = x.used {
            let c = x.currency
            let spent = money(used, c)
            let spendSeverity = store.creditSeverity
            if let limit = x.limit, let left = x.remaining {
                let util = x.utilization ?? (limit > 0 ? used / limit * 100 : 0)
                let sev = max(severity(util, store.thresholds), spendSeverity)
                let cap = money(limit, c)
                switch theme.id {
                case .rpg:
                    UsageRow(theme: theme, label: "🪙 GOLD", utilization: util, severity: sev,
                             detail: "−\(spent) gold lost of \(cap) cap", remainingOverride: money(left, c))
                case .terminal:
                    UsageRow(theme: theme, label: "credits", utilization: util, severity: sev,
                             detail: "# spent -\(spent) of \(cap) cap", remainingOverride: money(left, c))
                default:
                    UsageRow(theme: theme, label: "Usage credits", utilization: util, severity: sev,
                             detail: "−\(spent) this month · cap \(cap)", remainingOverride: money(left, c) + " left")
                }
            } else {
                // No monthly limit: what's left can't be known, so show what's been spent, without a bar.
                let week = store.weekCreditSpend.map {
                    $0 < 0.01 ? "none" : (theme.id == .terminal ? "-" : "−") + money($0, c)
                }
                let color = spendSeverity == .normal ? nil : theme.color(spendSeverity)
                let headline = (used < 0.01 ? "" : theme.id == .terminal ? "-" : "−") + spent
                switch theme.id {
                case .rpg:
                    UsageRow(theme: theme, label: "🪙 GOLD", utilization: 0, severity: spendSeverity,
                             detail: "Lost this month" + (week.map { " · \($0) in 7 days" } ?? "") + " · no cap",
                             remainingOverride: headline, showsBar: false, valueColor: color)
                case .terminal:
                    UsageRow(theme: theme, label: "credits", utilization: 0, severity: spendSeverity,
                             detail: "# this month" + (week.map { ", \($0) last 7d" } ?? "") + ", no cap",
                             remainingOverride: headline, showsBar: false, valueColor: color)
                default:
                    UsageRow(theme: theme, label: "Usage credits", utilization: 0, severity: spendSeverity,
                             detail: "This month" + (week.map { " · \($0) in last 7 days" } ?? "") + " · no limit",
                             remainingOverride: headline, showsBar: false, valueColor: color)
                }
            }
        } else {
            Text("Extra usage: " + (x.enabled ? "on" : "off")).font(theme.font(11)).foregroundStyle(theme.secondary)
        }
    }
}

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()
    var body: some Scene {
        MenuBarExtra {
            UsagePanel(store: store)
        } label: {
            HStack(spacing: 3) {
                Image(nsImage: store.petInMenuBar
                      ? Pet.image(store.mood, frame: store.frame, scale: 1, level: store.levelInfo.level,
                                  theme: store.themeID)
                      : menuBarIcon(store.worstSeverity))
                Text(store.menuBarTitle).monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
