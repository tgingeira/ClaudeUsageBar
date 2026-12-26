import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum ThemeID: String, CaseIterable, Identifiable {
    case minimal, terminal, rpg, terracotta, synthwave, newspaper, bubblegum, forest, ocean
    var id: String { rawValue }
    var name: String {
        switch self {
        case .minimal: return "Minimal"
        case .terminal: return "Terminal"
        case .rpg: return "8-bit RPG"
        case .terracotta: return "Terracotta"
        case .synthwave: return "Synthwave"
        case .newspaper: return "Newspaper"
        case .bubblegum: return "Bubblegum"
        case .forest: return "Forest"
        case .ocean: return "Ocean"
        }
    }
}

enum BarStyle { case native, ascii, pixel, soft, neon, ink, bubbles, leaves, wave }

struct Theme {
    let id: ThemeID
    let background: Color?
    let foreground: Color
    let secondary: Color
    let design: Font.Design
    let titleDesign: Font.Design
    let bar: BarStyle
    let normal: Color
    let warning: Color
    let critical: Color
    let track: Color
    let badge: Color
    let colorScheme: ColorScheme?
    let title: String
    let breakdownTitle: String
    let achievementsTitle: String
    /// RPG bars show what's left (HP), not what's used.
    let showsRemaining: Bool

    var squareCorners: Bool { id == .rpg || id == .newspaper }

    var chartTitle: String {
        switch id {
        case .terminal: return "# weekly_all vs pace"
        case .rpg: return "HP LOST THIS WEEK"
        default: return "This week vs. even pace"
        }
    }

    var reportTitle: String {
        switch id {
        case .terminal: return "# weekly_report --last"
        case .rpg: return "QUEST REPORT"
        default: return "Last week's report card"
        }
    }

    var projectsTitle: String {
        switch id {
        case .terminal: return "# claude_code --by-project --this-mac"
        case .rpg: return "BATTLES BY REALM (THIS MAC)"
        default: return "Claude Code by project (this Mac)"
        }
    }

    func forecastSuffix(weekly f: WeeklyForecast?) -> String {
        switch f {
        case .finish(let p)?:
            return id == .rpg ? " · ends with ~\(Int(max(0, 100 - p).rounded()))% HP"
                              : " · on pace for ~\(Int(p.rounded()))%"
        case .hit(let d)?:
            return id == .rpg ? " · KO \(weekdayTime(d)) at this rate" : " · limit \(weekdayTime(d)) at this pace"
        case nil: return ""
        }
    }

    func forecastSuffix(sessionFullIn s: TimeInterval?) -> String {
        guard let s else { return "" }
        return id == .rpg ? " · exhausted in ~\(shortDuration(s))" : " · full in ~\(shortDuration(s)) at this pace"
    }

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: design)
    }

    func color(_ s: Severity) -> Color {
        switch s {
        case .normal: return normal
        case .warning: return warning
        case .critical, .maxed: return critical
        }
    }

    func label(_ w: LimitWindow) -> String {
        switch id {
        case .terminal:
            switch w.id {
            case "five_hour": return "session_5h"
            case "seven_day": return "weekly_all"
            default: return w.id
            }
        case .rpg:
            switch w.id {
            case "five_hour": return "⚡ STAMINA"
            case "seven_day": return "♥ HP"
            case "seven_day_opus": return "✦ MANA · OPUS"
            case "seven_day_sonnet": return "✦ MANA · SONNET"
            default: return w.label.uppercased()
            }
        default: return w.label
        }
    }

    func detail(_ w: LimitWindow) -> String {
        let maxed = w.utilization >= 100
        let left = timeUntil(w.resetsAt)
        switch id {
        case .terminal:
            return "# " + (maxed ? "RATE_LIMITED, " : "") + (left.map { "resets in \($0)" } ?? "")
        case .rpg:
            guard let left else { return maxed ? "KNOCKED OUT" : "" }
            return maxed ? "KNOCKED OUT · respawn in \(left)" : "full heal in \(left)"
        default:
            return (maxed ? "Limit reached — " : "") + resetText(w.resetsAt)
        }
    }

    static func get(_ id: ThemeID) -> Theme {
        switch id {
        case .minimal:
            return Theme(id: id, background: nil, foreground: .primary, secondary: .secondary,
                         design: .default, titleDesign: .default, bar: .native,
                         normal: .accentColor, warning: .orange, critical: .red,
                         track: Color.secondary.opacity(0.18), badge: Color(hex: 0xE8B04B), colorScheme: nil,
                         title: "Claude usage", breakdownTitle: "Weekly limit used by",
                         achievementsTitle: "Achievements", showsRemaining: false)
        case .terminal:
            let g = Color(hex: 0x39FF7A)
            return Theme(id: id, background: Color(hex: 0x0B0F0B), foreground: g, secondary: g.opacity(0.6),
                         design: .monospaced, titleDesign: .monospaced, bar: .ascii,
                         normal: g, warning: Color(hex: 0xFFD23F), critical: Color(hex: 0xFF4D4D),
                         track: g.opacity(0.15), badge: g, colorScheme: .dark,
                         title: "claude@usage:~$", breakdownTitle: "# weekly by product",
                         achievementsTitle: "# achievements", showsRemaining: false)
        case .rpg:
            return Theme(id: id, background: Color(hex: 0x1B1D33), foreground: Color(hex: 0xF3E9D2),
                         secondary: Color(hex: 0xA9A3C9), design: .monospaced, titleDesign: .monospaced, bar: .pixel,
                         normal: Color(hex: 0x5AD15A), warning: Color(hex: 0xF5C542), critical: Color(hex: 0xE8453C),
                         track: Color(hex: 0x2E3154), badge: Color(hex: 0xF5C542), colorScheme: .dark,
                         title: "⚔ CLAUDE QUEST", breakdownTitle: "DAMAGE TAKEN FROM",
                         achievementsTitle: "TROPHIES", showsRemaining: true)
        case .terracotta:
            return Theme(id: id, background: Color(hex: 0xF5F0E8), foreground: Color(hex: 0x3D2B22),
                         secondary: Color(hex: 0x8A7363), design: .rounded, titleDesign: .serif, bar: .soft,
                         normal: Color(hex: 0xC96442), warning: Color(hex: 0xD9922E), critical: Color(hex: 0xB8392B),
                         track: Color(hex: 0xE6DACB), badge: Color(hex: 0xC96442), colorScheme: .light,
                         title: "Claude usage", breakdownTitle: "Weekly limit used by",
                         achievementsTitle: "Achievements", showsRemaining: false)
        case .synthwave:
            return Theme(id: id, background: Color(hex: 0x1A0B2E), foreground: Color(hex: 0xF7E8FF),
                         secondary: Color(hex: 0xB08CD9), design: .default, titleDesign: .monospaced, bar: .neon,
                         normal: Color(hex: 0x2DE2F5), warning: Color(hex: 0xFFB13B), critical: Color(hex: 0xFF3B5C),
                         track: Color(hex: 0x3A1D5C), badge: Color(hex: 0xFF4FD8), colorScheme: .dark,
                         title: "CLAUDE//WAVE", breakdownTitle: "Weekly limit, by channel",
                         achievementsTitle: "High scores", showsRemaining: false)
        case .newspaper:
            return Theme(id: id, background: Color(hex: 0xF4F1E8), foreground: Color(hex: 0x1A1A1A),
                         secondary: Color(hex: 0x6B675E), design: .serif, titleDesign: .serif, bar: .ink,
                         normal: Color(hex: 0x1A1A1A), warning: Color(hex: 0xA86B00), critical: Color(hex: 0xB3261E),
                         track: Color(hex: 0xD9D4C6), badge: Color(hex: 0x1A1A1A), colorScheme: .light,
                         title: "The Claude Times", breakdownTitle: "Weekly limit, by section",
                         achievementsTitle: "Honours", showsRemaining: false)
        case .bubblegum:
            return Theme(id: id, background: Color(hex: 0xFFE9F3), foreground: Color(hex: 0x6B2A4F),
                         secondary: Color(hex: 0xA0587F), design: .rounded, titleDesign: .rounded, bar: .bubbles,
                         normal: Color(hex: 0xE0488F), warning: Color(hex: 0xE88A1A), critical: Color(hex: 0xD6244A),
                         track: Color(hex: 0xFFCFE2), badge: Color(hex: 0x9B6BDF), colorScheme: .light,
                         title: "claude usage ♡", breakdownTitle: "Weekly limit used by",
                         achievementsTitle: "Sticker book", showsRemaining: false)
        case .forest:
            return Theme(id: id, background: Color(hex: 0x1C2A1E), foreground: Color(hex: 0xEDE6D0),
                         secondary: Color(hex: 0xA3B08F), design: .rounded, titleDesign: .serif, bar: .leaves,
                         normal: Color(hex: 0x8CC06B), warning: Color(hex: 0xE3B04B), critical: Color(hex: 0xE0604C),
                         track: Color(hex: 0x32452F), badge: Color(hex: 0xE3B04B), colorScheme: .dark,
                         title: "Claude Grove", breakdownTitle: "Weekly limit, by branch",
                         achievementsTitle: "Foraged so far", showsRemaining: false)
        case .ocean:
            return Theme(id: id, background: Color(hex: 0x06283D), foreground: Color(hex: 0xDFF6FF),
                         secondary: Color(hex: 0x86B5C9), design: .default, titleDesign: .rounded, bar: .wave,
                         normal: Color(hex: 0x47C9E0), warning: Color(hex: 0xFFC95C), critical: Color(hex: 0xFF6B5E),
                         track: Color(hex: 0x12435C), badge: Color(hex: 0xFFD98A), colorScheme: .dark,
                         title: "Claude Tides", breakdownTitle: "Weekly limit, by current",
                         achievementsTitle: "Treasure", showsRemaining: false)
        }
    }
}

struct ThemedBar: View {
    let theme: Theme
    let fraction: Double      // 0...1
    let color: Color

    var body: some View {
        let f = min(max(fraction, 0), 1)
        switch theme.bar {
        case .native:
            if isRenderingImages {
                // ImageRenderer can't draw native controls; this matches the system bar's look.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.22))
                        Capsule().fill(color).frame(width: g.size.width * f)
                    }
                }
                .frame(height: 6)
                .padding(.vertical, 1)
            } else {
                ProgressView(value: f).tint(color)
            }
        case .ascii:
            let cells = 30, n = Int((f * Double(cells)).rounded())
            Text("[" + String(repeating: "█", count: n) + String(repeating: "░", count: cells - n) + "]")
                .font(theme.font(10)).foregroundStyle(color).lineLimit(1)
        case .pixel:
            let cells = 20, n = Int((f * Double(cells)).rounded())
            HStack(spacing: 2) {
                ForEach(0..<cells, id: \.self) { i in
                    Rectangle().fill(i < n ? color : theme.track).frame(height: 8)
                }
            }
            .padding(2)
            .overlay(Rectangle().stroke(theme.foreground.opacity(0.7), lineWidth: 2))
        case .soft:
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.track)
                    Capsule().fill(color).frame(width: f == 0 ? 0 : max(8, g.size.width * f))
                }
            }
            .frame(height: 8)
        case .neon:
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.track)
                    Capsule().fill(LinearGradient(colors: [theme.badge, color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: f == 0 ? 0 : max(6, g.size.width * f))
                        .shadow(color: color.opacity(0.9), radius: 4)
                }
            }
            .frame(height: 6)
            .padding(.vertical, 2)
        case .ink:
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Hatching().stroke(theme.secondary.opacity(0.5), lineWidth: 0.75).clipped()
                    Rectangle().fill(color).frame(width: g.size.width * f)
                }
                .overlay(Rectangle().stroke(theme.foreground, lineWidth: 1))
            }
            .frame(height: 9)
        case .bubbles:
            segments(20, f) { on in Circle().fill(on ? color : theme.track) }
                .frame(height: 11)
        case .leaves:
            segments(18, f) { on in
                Image(systemName: "leaf.fill").resizable().scaledToFit().foregroundStyle(on ? color : theme.track)
            }
            .frame(height: 11)
        case .wave:
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Wave().fill(theme.track)
                    Wave().fill(color).mask(alignment: .leading) { Rectangle().frame(width: g.size.width * f) }
                }
            }
            .frame(height: 11)
        }
    }

    private func segments<V: View>(_ cells: Int, _ f: Double, @ViewBuilder _ cell: @escaping (Bool) -> V) -> some View {
        let n = Int((f * Double(cells)).rounded())
        return HStack(spacing: 3) {
            ForEach(0..<cells, id: \.self) { i in cell(i < n).frame(maxWidth: .infinity) }
        }
    }
}

/// Diagonal pen strokes.
private struct Hatching: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for x in stride(from: r.minX - r.height, to: r.maxX, by: 5) {
                p.move(to: CGPoint(x: x, y: r.maxY))
                p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            }
        }
    }
}

/// A strip of water with a rippling surface.
private struct Wave: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            for x in stride(from: r.minX, through: r.maxX, by: 1) {
                p.addLine(to: CGPoint(x: x, y: r.minY + 2.5 + 2.5 * sin(x / 18 * 2 * .pi)))
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}
