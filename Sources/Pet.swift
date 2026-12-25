// "Bit": a small pixel-art blob whose mood follows your usage. Drawn in code as a 17×16 grid,
// with a different body for each theme.

import AppKit

enum Mood {
    case chill, sweaty, panic, asleep, waking
    case broke     // extra-usage credits are being spent
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

enum Pet {
    static let name = "Bit"
    static let width = 17, height = 16

    /// Bit's shape and colors in one theme. All shapes share the same face area (x 3–12, y 5–11)
    /// and a sprout, antenna or tip at (7,1) (8,1) (8,2), so moods and level cosmetics fit them all.
    /// B = body, L = lighter, D = darker, O = outline, S = sprout,
    /// P = a second color (ears, stem, coffee), W = white.
    private struct Look {
        let shape: [String]
        let color: (Mood) -> NSColor
        let outline: (Mood) -> NSColor
        var face: ((Mood) -> NSColor) = { _ in Pet.eye }
        var cheek: NSColor = Pet.cheek
        var scarf: NSColor = Pet.scarf
        var sprout: NSColor = Pet.leaf
        var part: NSColor = .white
        var arms: ((Mood) -> NSColor)? = nil      // defaults to the body color
    }

    private static func look(_ theme: ThemeID) -> Look {
        switch theme {
        case .minimal: return blob
        case .terminal: return crt
        case .rpg: return slime
        case .terracotta: return pot
        case .synthwave: return ghost
        case .newspaper: return mug
        case .bubblegum: return bunny
        case .forest: return mushroom
        case .ocean: return crab
        }
    }

    private static func palette(_ chill: UInt32, _ sweaty: UInt32, _ panic: UInt32, _ asleep: UInt32,
                                _ waking: UInt32, _ broke: UInt32) -> (Mood) -> NSColor {
        { m in
            switch m {
            case .chill: return NSColor(hex: chill)
            case .sweaty: return NSColor(hex: sweaty)
            case .panic: return NSColor(hex: panic)
            case .asleep: return NSColor(hex: asleep)
            case .waking: return NSColor(hex: waking)
            case .broke: return NSColor(hex: broke)
            }
        }
    }

    private static let blob = Look(shape: [
        "................",
        ".......BB.......",
        "........B.......",
        ".....BBBBBB.....",
        "...BLLBBBBBBB...",
        "..BLBBBBBBBBBB..",
        "..BBBBBBBBBBBB..",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        "..BBBBBBBBBBBB..",
        "...BBBBBBBBBB...",
        "...BB......BB...",
        "................",
        "................",
    ], color: bodyColor, outline: bodyColor)

    /// A little monitor: a dark screen with a glowing face.
    private static let crt = Look(shape: [
        "................",
        ".......OO.......",
        "........O.......",
        "..OOOOOOOOOOOO..",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        "..OOOOOOOOOOOO..",
        "......OOOO......",
        "....OOOOOOOO....",
        "................",
    ], color: { _ in NSColor(hex: 0x0B1F12) }, outline: glow, face: glow,
       cheek: NSColor(hex: 0x1C6B38), arms: glow)

    private static func glow(_ m: Mood) -> NSColor {
        switch m {
        case .chill: return NSColor(hex: 0x39FF7A)
        case .sweaty: return NSColor(hex: 0xFFD23F)
        case .panic: return NSColor(hex: 0xFF4D4D)
        case .asleep: return NSColor(hex: 0x4F8F66)
        case .waking: return NSColor(hex: 0x5CE1FF)
        case .broke: return NSColor(hex: 0xFF9F45)
        }
    }

    /// An outlined, shaded slime from an old RPG.
    private static let slime = Look(shape: [
        ".......OO.......",
        "......OBBO......",
        "......OBBO......",
        ".....OLBBBO.....",
        "...OOLLBBBBOO...",
        "..OBLLBBBBBBBO..",
        ".OBLBBBBBBBBBBO.",
        ".OBBBBBBBBBBBBO.",
        "OBBBBBBBBBBBBBBO",
        "OBBBBBBBBBBBBBBO",
        "OBBBBBBBBBBBBBDO",
        "ODBBBBBBBBBBBDDO",
        "ODDDBBBBBBBDDDDO",
        ".OODDDDDDDDDDOO.",
        "...OOOOOOOOOO...",
        "................",
    ], color: { m in
        switch m {
        case .chill: return NSColor(hex: 0x4FA8F0)       // blue, like every first enemy
        case .waking: return NSColor(hex: 0x5AD15A)
        default: return bodyColor(m)
        }
    }, outline: { _ in NSColor(hex: 0x10111F) })

    /// A clay pot with a sprout.
    private static let pot = Look(shape: [
        "................",
        ".......SS.......",
        "........S.......",
        ".LLLLLLLLLLLLLL.",
        ".BBBBBBBBBBBBBB.",
        "..DDDDDDDDDDDD..",
        "..LBBBBBBBBBBD..",
        "..LBBBBBBBBBBD..",
        "..LBBBBBBBBBBD..",
        "..LBBBBBBBBBBD..",
        "...BBBBBBBBBD...",
        "...BBBBBBBBBD...",
        "...BBBBBBBBBD...",
        "....DDDDDDDD....",
        "................",
        "................",
    ], color: { m in
        switch m {
        case .chill: return NSColor(hex: 0xD0714D)
        case .sweaty: return NSColor(hex: 0xDE9C3C)
        case .panic: return NSColor(hex: 0xC23A2C)
        case .asleep: return NSColor(hex: 0xA39183)
        case .waking: return NSColor(hex: 0xE8A27C)
        case .broke: return NSColor(hex: 0x8F6446)
        }
    }, outline: bodyColor, face: { _ in NSColor(hex: 0x3D2B22) }, cheek: NSColor(hex: 0xF2A58C),
       scarf: NSColor(hex: 0x5F7F73))

    /// A neon arcade ghost with sunset stripes.
    private static let ghost = Look(shape: [
        "................",
        "................",
        ".....BBBBBB.....",
        "...BBBBBBBBBB...",
        "..BLLBBBBBBBBB..",
        "..BLBBBBBBBBBB..",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".DDDDDDDDDDDDDD.",
        ".BBBBBBBBBBBBBB.",
        ".DDDDDDDDDDDDDD.",
        ".BB..BB..BB..BB.",
        "................",
    ], color: palette(0xFF4FD8, 0xFFB13B, 0xFF3B5C, 0x7A6BB0, 0x3DF0FF, 0xC77B3A),
       outline: { _ in .white }, face: { _ in NSColor(hex: 0x1A0B2E) }, cheek: NSColor(hex: 0xFFB3EE), scarf: NSColor(hex: 0x2DE2F5))

    /// A mug of morning coffee, inked.
    private static let mug = Look(shape: [
        "................",
        ".......SS.......",
        "........S.......",
        ".OOOOOOOOOOOOO..",
        ".OPPPPPPPPPPPO..",
        ".OBBBBBBBBBBBO..",
        ".OLBBBBBBBBBBOOO",
        ".OLBBBBBBBBBBO.O",
        ".OLBBBBBBBBBBO.O",
        ".OLBBBBBBBBBBO.O",
        ".OLBBBBBBBBBBOOO",
        ".OBBBBBBBBBBBO..",
        ".ODDDDDDDDDDDO..",
        "..OOOOOOOOOOO...",
        "................",
        "................",
    ], color: palette(0xFFFDF6, 0xEBC765, 0xDB5A4E, 0xBDB9AE, 0xBCD6E2, 0xB88F62),
       outline: { _ in NSColor(hex: 0x1A1A1A) }, cheek: NSColor(hex: 0xE9A79B), scarf: NSColor(hex: 0xB3261E),
       sprout: NSColor(hex: 0x9A958A), part: NSColor(hex: 0x5A3A22), arms: { _ in NSColor(hex: 0x1A1A1A) })

    /// A candy bunny.
    private static let bunny = Look(shape: [
        "..BB........BB..",
        "..BPB......BPB..",
        "..BPB......BPB..",
        "..BPBBBBBBBBPB..",
        "..BBLLBBBBBBBB..",
        ".BBLBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        "..BBBBBBBBBBBB..",
        "...BBBBBBBBBB...",
        "...BBB....BBB...",
        "................",
        "................",
    ], color: palette(0xFF8FC0, 0xFFC46B, 0xFF5470, 0xB9A9D6, 0x8CCBF7, 0xC99B7A),
       outline: { _ in .white }, face: { _ in NSColor(hex: 0x5A1F40) }, cheek: NSColor(hex: 0xFF4F97), part: NSColor(hex: 0xFFDCEB))

    /// A toadstool. The cap carries the mood color.
    private static let mushroom = Look(shape: [
        "................",
        ".....BBBBBB.....",
        "...BBWWBBBBBB...",
        ".BBBBWWBBBWWBBB.",
        "BBWBBBBBBBWWBBBB",
        "DDDDDDDDDDDDDDDD",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "..PPPPPPPPPPPP..",
        "...PPPPPPPPPP...",
        "................",
        "................",
    ], color: palette(0xD9534A, 0xE3A63B, 0xFF3B30, 0x7F8A7A, 0x6BB8D6, 0x9A6B43),
       outline: { _ in .white }, scarf: NSColor(hex: 0x5E8F4A), part: NSColor(hex: 0xF1E4C8), arms: { _ in NSColor(hex: 0xF1E4C8) })

    /// A crab, claws up.
    private static let crab = Look(shape: [
        "BB.B........B.BB",
        "BBBB........BBBB",
        ".BBB........BBB.",
        ".BB..BBBBBB..BB.",
        ".BBBBLLBBBBBBBB.",
        "..BBLBBBBBBBBB..",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        ".BBBBBBBBBBBBBB.",
        "..BBBBBBBBBBBB..",
        ".D.DDDDDDDDDD.D.",
        "D.D..D....D..D.D",
        "................",
        "................",
    ], color: palette(0xF2845C, 0xF2C14E, 0xE23B3B, 0x8796A5, 0x5FD0C5, 0xA8754A),
       outline: { _ in .white }, face: { _ in NSColor(hex: 0x10222E) }, cheek: NSColor(hex: 0xFFC2A8))

    private static let eye = NSColor(hex: 0x1E1E24)
    private static let cheek = NSColor(hex: 0xFF8FA3)
    private static let sweat = NSColor(hex: 0x8FD8FF)
    private static let snooze = NSColor(hex: 0x9AA4B2)
    private static let leaf = NSColor(hex: 0x2E9E4F)
    private static let sparkle = NSColor(hex: 0xFFE27A)
    private static let scarf = NSColor(hex: 0x7B61FF)
    private static let gold = NSColor(hex: 0xF5C542)
    private static let jewel = NSColor(hex: 0xE5534B)
    private static let coinEdge = NSColor(hex: 0xC9962A)

    static func bodyColor(_ m: Mood) -> NSColor {
        switch m {
        case .chill: return NSColor(hex: 0x5BC97A)
        case .sweaty: return NSColor(hex: 0xF2B33D)
        case .panic: return NSColor(hex: 0xE5534B)
        case .asleep: return NSColor(hex: 0x8E9AAF)
        case .waking: return NSColor(hex: 0x6BB8F0)
        case .broke: return NSColor(hex: 0xB07A45)
        }
    }

    /// The pixels for one animation frame, keyed "x,y".
    static func pixels(_ mood: Mood, frame: Int, level: Int = 1, theme: ThemeID = .minimal) -> [Int: NSColor] {
        var px: [Int: NSColor] = [:]
        func put(_ pts: [(Int, Int)], _ c: NSColor) { for (x, y) in pts where x >= 0 && x < width - 1 { px[y * width + x] = c } }

        let look = look(theme)
        let b = look.color(mood), eye = look.face(mood), cheek = look.cheek, scarf = look.scarf
        let colors: [Character: NSColor] = [
            "B": b, "O": look.outline(mood), "S": look.sprout, "P": look.part, "W": .white,
            "L": b.blended(withFraction: 0.45, of: .white) ?? b,
            "D": b.blended(withFraction: 0.22, of: .black) ?? b,
        ]
        for (y, row) in look.shape.enumerated() {
            for (x, ch) in row.enumerated() { if let c = colors[ch] { px[y * width + x] = c } }
        }

        // Level cosmetics. Drawn before the mood's face so expressions always win.
        if level >= 2 && level < 5 { put([(9, 1), (10, 0), (10, 1)], leaf) }
        if level >= 3 && frame % 6 < 3 { put([(1, 1), (0, 2), (1, 2), (2, 2), (1, 3)], sparkle) }
        if level >= 4 {
            put((2...13).map { ($0, 11) }, scarf)
            put([(12, 12)], scarf)
        }
        if level >= 5 {
            for (x, y) in [(7, 1), (8, 1), (8, 2)] { px.removeValue(forKey: y * width + x) }   // crown replaces the sprout
            put((5...10).flatMap { [($0, 1), ($0, 2)] } + [(5, 0), (7, 0), (8, 0), (10, 0)], gold)
            put([(7, 2), (8, 2)], jewel)
        }

        switch mood {
        case .chill:
            if frame % 8 == 0 { put([(4, 7), (5, 7), (10, 7), (11, 7)], eye) }               // blink
            else { put([(5, 6), (5, 7), (10, 6), (10, 7)], eye) }
            put([(3, 9), (12, 9)], cheek)
            put([(6, 9), (9, 9), (7, 10), (8, 10)], eye)                                     // smile
        case .sweaty:
            put([(4, 6), (5, 6), (4, 7), (5, 7), (10, 6), (11, 6), (10, 7), (11, 7)], eye)
            put([(6, 10), (7, 10), (8, 10), (9, 10)], eye)                                   // flat mouth
            let y = frame % 2 == 0 ? 3 : 5                                                   // dripping sweat
            put([(15, y), (14, y + 1), (15, y + 1)], sweat)
        case .panic:
            put([(4, 6), (5, 7), (4, 8), (11, 6), (10, 7), (11, 8)], eye)                    // > <
            let m = theme == .terminal ? 9 : 10      // clear of the monitor's frame
            put([(7, m), (8, m), (7, m + 1), (8, m + 1)], eye)                               // O mouth
            let y = frame % 2 == 0 ? 3 : 5
            put([(15, y), (14, y + 1), (15, y + 1), (0, 8 - y), (0, 9 - y), (1, 9 - y)], sweat)
        case .asleep:
            put([(4, 7), (5, 7), (10, 7), (11, 7)], eye)
            put([(7, 10), (8, 10)], eye)
            let zx = (frame / 2) % 2 == 0 ? 11 : 12                                          // drifting z
            put([(0, 0), (1, 0), (2, 0), (3, 0), (2, 1), (1, 2), (0, 3), (1, 3), (2, 3), (3, 3)]
                .map { ($0.0 + zx, $0.1) }, snooze)
        case .waking:
            put([(4, 7), (5, 6), (6, 7), (9, 7), (10, 6), (11, 7)], eye)                     // ^ ^
            put([(5, 9), (10, 9), (6, 10), (7, 10), (8, 10), (9, 10)], eye)                  // big grin
            put(frame % 2 == 0 ? [(0, 5), (1, 6), (15, 5), (14, 6)] : [(0, 8), (1, 8), (14, 8), (15, 8)], look.arms?(mood) ?? b) // stretching arms
        case .broke:
            put([(4, 5), (5, 5), (10, 5), (11, 5)], eye)                                     // worried brows
            put([(5, 7), (5, 8), (10, 7), (10, 8)], eye)
            put([(6, 10), (7, 9), (8, 9), (9, 10)], eye)                                     // frown
            // A coin floats up and away, then the next one goes.
            let step = frame % 4
            if step < 3 {
                let y = 4 - step * 2
                put([(14, y), (15, y), (14, y + 1)], gold)
                put([(15, y + 1)], coinEdge)
            }
        }

        // Panic shakes side to side.
        if mood == .panic && frame % 2 == 1 {
            var shifted: [Int: NSColor] = [:]
            for (k, c) in px { shifted[k + 1] = c }
            return shifted
        }
        return px
    }

    static func image(_ mood: Mood, frame: Int, scale: CGFloat, level: Int = 1,
                      theme: ThemeID = .minimal) -> NSImage {
        let px = pixels(mood, frame: frame, level: level, theme: theme)
        let img = NSImage(size: NSSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale),
                          flipped: true) { _ in
            NSGraphicsContext.current?.shouldAntialias = false
            for (k, c) in px {
                c.setFill()
                NSRect(x: CGFloat(k % width) * scale, y: CGFloat(k / width) * scale, width: scale, height: scale).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}
