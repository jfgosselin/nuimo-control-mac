import Foundation

/// A 9×9 frame for the Nuimo's LED matrix.
struct LEDMatrix: Equatable {
    var bits = [Bool](repeating: false, count: 81)

    init() {}

    /// Nine rows of nine characters; anything other than space or "." is lit.
    init(_ rows: [String]) {
        for (r, row) in rows.prefix(9).enumerated() {
            for (c, ch) in row.prefix(9).enumerated() where ch != " " && ch != "." {
                bits[r * 9 + c] = true
            }
        }
    }

    /// 13-byte payload: 81 bits (LSB first, row by row), brightness, duration in 0.1 s.
    func payload(brightness: Double = 1.0, seconds: Double = 1.5, fade: Bool = false) -> Data {
        var bytes = [UInt8](repeating: 0, count: 13)
        for (i, on) in bits.enumerated() where on {
            bytes[i / 8] |= 1 << UInt8(i % 8)
        }
        if fade { bytes[10] |= 0x10 }
        bytes[11] = UInt8(max(0, min(255, brightness * 255)))
        bytes[12] = UInt8(max(0, min(255, seconds * 10)))
        return Data(bytes)
    }

    /// A bar that fills from the bottom, for levels in 0...1.
    static func level(_ value: Double) -> LEDMatrix {
        var m = LEDMatrix()
        let lit = Int((max(0, min(1, value)) * 9).rounded())
        for r in 0..<9 where (8 - r) < lit {
            for c in 2...6 { m.bits[r * 9 + c] = true }
        }
        if lit == 0 { for c in 2...6 where c % 2 == 0 { m.bits[8 * 9 + c] = true } }
        return m
    }

    /// Three lights on a circle, for dial movement that has no level; 0 is the top, 1 a full turn clockwise.
    static func ring(_ turn: Double) -> LEDMatrix {
        var m = LEDMatrix()
        for offset in [-0.04, 0, 0.04] {
            let angle = (turn + offset) * 2 * Double.pi
            let row = Int((4 - 4 * cos(angle)).rounded()), column = Int((4 + 4 * sin(angle)).rounded())
            m.bits[row * 9 + column] = true
        }
        return m
    }

    static let playPause = LEDMatrix([
        ".........",
        ".#...#.#.",
        ".##..#.#.",
        ".###.#.#.",
        ".###.#.#.",
        ".###.#.#.",
        ".##..#.#.",
        ".#...#.#.",
        ".........",
    ])

    static let next = LEDMatrix([
        ".........",
        ".#...#...",
        ".##..##..",
        ".###.###.",
        ".########",
        ".###.###.",
        ".##..##..",
        ".#...#...",
        ".........",
    ])

    static let previous = LEDMatrix([
        ".........",
        "...#...#.",
        "..##..##.",
        ".###.###.",
        "########.",
        ".###.###.",
        "..##..##.",
        "...#...#.",
        ".........",
    ])

    static let mute = LEDMatrix([
        ".........",
        "#.......#",
        ".#.....#.",
        "..#...#..",
        "...#.#...",
        "....#....",
        "...#.#...",
        "..#...#..",
        ".#.....#.",
    ])

    static let off = LEDMatrix([
        ".........",
        ".........",
        ".........",
        ".........",
        ".#######.",
        ".........",
        ".........",
        ".........",
        ".........",
    ])

    /// Lights the side of the Nuimo a gesture happened on, or a dot for the middle.
    static func side(_ gesture: Gesture) -> LEDMatrix {
        let isLit: (Int, Int) -> Bool
        switch gesture {
        case .touchLeft, .longTouchLeft, .swipeLeft, .flyLeft: isLit = { x, _ in x < 2 }
        case .touchRight, .longTouchRight, .swipeRight, .flyRight: isLit = { x, _ in x > 6 }
        case .touchTop, .longTouchTop, .swipeUp: isLit = { _, y in y < 2 }
        case .touchBottom, .longTouchBottom, .swipeDown: isLit = { _, y in y > 6 }
        case .press, .longPress, .wave: return .dot
        }
        var matrix = LEDMatrix()
        for i in matrix.bits.indices { matrix.bits[i] = isLit(i % 9, i / 9) }
        return matrix
    }

    static let dot = LEDMatrix([
        ".........",
        ".........",
        ".........",
        "...###...",
        "...###...",
        "...###...",
        ".........",
        ".........",
        ".........",
    ])

    static let hello = LEDMatrix([
        ".........",
        "...###...",
        "..#...#..",
        ".#.....#.",
        ".#.....#.",
        ".#.....#.",
        "..#...#..",
        "...###...",
        ".........",
    ])
}
