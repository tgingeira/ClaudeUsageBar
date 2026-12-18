// "Bit": a small pixel-art blob whose mood follows your usage. Drawn in code as a 17×16 grid.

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

    private static let body: [String] = [
        "................",
        ".......BB.......",
        "........B.......",
        ".....BBBBBB.....",
        "...BBBBBBBBBB...",
        "..BBBBBBBBBBBB..",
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
    ]

    private static let eye = NSColor(hex: 0x1E1E24)
    private static let cheek = NSColor(hex: 0xFF8FA3)
    private static let sweat = NSColor(hex: 0x8FD8FF)
    private static let snooze = NSColor(hex: 0x9AA4B2)
    private static let shine = NSColor(white: 1, alpha: 0.55)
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
    static func pixels(_ mood: Mood, frame: Int, level: Int = 1) -> [Int: NSColor] {
        var px: [Int: NSColor] = [:]
        func put(_ pts: [(Int, Int)], _ c: NSColor) { for (x, y) in pts where x >= 0 && x < width - 1 { px[y * width + x] = c } }

        let b = bodyColor(mood)
        for (y, row) in body.enumerated() {
            for (x, ch) in row.enumerated() where ch == "B" { px[y * width + x] = b }
        }
        put([(4, 4), (5, 4), (3, 5)], shine)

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
            put([(7, 10), (8, 10), (7, 11), (8, 11)], eye)                                   // O mouth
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
            put(frame % 2 == 0 ? [(0, 5), (1, 6), (15, 5), (14, 6)] : [(0, 8), (15, 8)], b) // stretching arms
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

    static func image(_ mood: Mood, frame: Int, scale: CGFloat, level: Int = 1) -> NSImage {
        let px = pixels(mood, frame: frame, level: level)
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
