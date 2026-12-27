import Foundation

/// A mouse button or key, on its normal or Hypershift layer.
public struct Control: Hashable, Sendable, Comparable {
    public var id: UInt8
    public var shifted: Bool
    public init(_ id: UInt8, shifted: Bool = false) { (self.id, self.shifted) = (id, shifted) }

    /// How saved profiles name it: `14`, or `14+` with Hypershift held.
    public var key: String { "\(id)" + (shifted ? "+" : "") }
    public init?(key: String) {
        guard let id = UInt8(key.hasSuffix("+") ? String(key.dropLast()) : key) else { return nil }
        self.init(id, shifted: key.hasSuffix("+"))
    }
    public static func < (a: Control, b: Control) -> Bool { (a.id, a.shifted ? 1 : 0) < (b.id, b.shifted ? 1 : 0) }
}

/// What a button or key does, in the form the device stores it. The device
/// carries it out by itself, so it works without this app running.
public struct Assignment: Hashable, Codable, Sendable {
    public var function: UInt8
    public var data: [UInt8]

    public init(_ function: UInt8, _ data: [UInt8] = []) {
        self.function = function
        self.data = Array(data.prefix(5))
    }

    /// Only jobs with a known meaning and sensible values are ever sent, since
    /// they can come from a profile file and stay on the device.
    func isSafe(for product: Product) -> Bool {
        let isKeyboard = product.canRemapKeys, buttons: [UInt8] = [1, 2, 3, 4, 5, 9, 10, 0x68, 0x69]
        switch (function, data.count) {
        case (0x00, 0), (0x02, 2), (0x0A, 2), (0x0D, 4): return true
        case (0x01, 1), (0x0E, 3): return buttons.contains(data[0])
        case (0x06, 1): return !isKeyboard && [1, 2, 6, 7].contains(data[0])
        case (0x06, 2): return !isKeyboard && data[0] == 3 && (1...5).contains(data[1])
        case (0x06, 5):
            let x = Int(data[1]) << 8 | Int(data[2]), y = Int(data[3]) << 8 | Int(data[4]), range = 100...max(100, product.maxDPI)
            return !isKeyboard && data[0] == 5 && range.contains(x) && range.contains(y)
        case (0x07, 1): return !isKeyboard && (1...5).contains(data[0])
        case (0x09, 1): return data[0] == 0x82
        case (0x0B, 1): return data[0] == 1
        case (0x0C, 1), (0x12, 1): return !isKeyboard && data[0] == 1
        default: return false
        }
    }

    public static let off = Assignment(0x00)
    public static func mouse(_ button: UInt8) -> Assignment { Assignment(0x01, [button]) }
    /// `usage` is a USB keyboard code. Modifier bits: 1 Control, 2 Shift,
    /// 4 Option, 8 Command, and the same again times 16 for the right side.
    public static func key(_ usage: UInt8, modifiers: UInt8 = 0) -> Assignment { Assignment(0x02, [modifiers, usage]) }
    public static func media(_ usage: UInt16) -> Assignment { Assignment(0x0A, [UInt8(usage >> 8), UInt8(usage & 0xFF)]) }
    /// Uses this sensitivity for as long as the button is held.
    public static func sensitivityClutch(_ dpi: UInt16) -> Assignment { Assignment(0x06, [0x05] + Command.be(dpi) + Command.be(dpi)) }
    public static let nextStage = Assignment(0x06, [0x06]), previousStage = Assignment(0x06, [0x07])
    public static let doubleClick = Assignment(0x0B, [0x01])
    public static let hypershift = Assignment(0x0C, [0x01])
    public static let scrollMode = Assignment(0x12, [0x01])

    /// Ready-made choices, grouped for a menu.
    public static let choices: [(title: String, items: [Assignment])] = [
        ("Mouse", [.mouse(1), .mouse(2), .mouse(3), .mouse(4), .mouse(5), .doubleClick, .mouse(9), .mouse(10), tilt(0x68), tilt(0x69)]),
        ("Sensitivity", [.nextStage, .previousStage, .sensitivityClutch(400), .sensitivityClutch(800), .sensitivityClutch(1600)]),
        ("Media", [.media(0xCD), .media(0xB5), .media(0xB6), .media(0xE2), .media(0xE9), .media(0xEA)]),
        ("Mac shortcuts", [.key(0x06, modifiers: 8), .key(0x19, modifiers: 8), .key(0x1D, modifiers: 8), .key(0x2B, modifiers: 8),
                           .key(0x52, modifiers: 1), .key(0x50, modifiers: 1), .key(0x4F, modifiers: 1), .key(0x21, modifiers: 10)]),
        ("Keys", [.key(0x29), .key(0x28), .key(0x2A), .key(0x4C), .key(0x39), .key(0, modifiers: 1), .key(0, modifiers: 2), .key(0, modifiers: 4), .key(0, modifiers: 8)]),
        ("Device", [.scrollMode, .hypershift]),
    ]
    private static func tilt(_ direction: UInt8) -> Assignment { Assignment(0x0E, [direction, 0x00, 0x14]) }

    private static let shortcutNames: [Assignment: String] = [
        .key(0x06, modifiers: 8): "Copy", .key(0x19, modifiers: 8): "Paste", .key(0x1D, modifiers: 8): "Undo",
        .key(0x2B, modifiers: 8): "Switch app", .key(0x52, modifiers: 1): "Mission Control",
        .key(0x50, modifiers: 1): "Desktop to the left", .key(0x4F, modifiers: 1): "Desktop to the right",
        .key(0x21, modifiers: 10): "Take a screenshot",
    ]

    public var title: String {
        func byte(_ i: Int) -> UInt8 { data.indices.contains(i) ? data[i] : 0 }
        switch function {
        case 0x00: return "Nothing"
        case 0x01: return Self.mouseName(byte(0))
        case 0x02: return (Self.shortcutNames[self].map { "\($0) " } ?? "") + KeyNames.combination(byte(1), byte(0))
        case 0x03, 0x04, 0x05: return "Macro"
        case 0x06:
            switch byte(0) {
            case 0x01, 0x06: return "Next sensitivity stage"
            case 0x02, 0x07: return "Previous sensitivity stage"
            case 0x03: return "Sensitivity stage \(byte(1))"
            case 0x05: return "Hold for \(Int(byte(1)) << 8 | Int(byte(2))) DPI"
            default: return "Sensitivity"
            }
        case 0x07: return "Switch on-board profile"
        case 0x09: return "Sleep"
        case 0x0A: return KeyNames.media[UInt16(byte(0)) << 8 | UInt16(byte(1))] ?? "Media key"
        case 0x0B: return "Double click"
        case 0x0C: return "Hold for Hypershift"
        case 0x0D: return "Rapid \(KeyNames.combination(byte(1), byte(0)))"
        case 0x0E: return byte(0) == 0x68 || byte(0) == 0x69 ? Self.mouseName(byte(0)) : "Rapid \(Self.mouseName(byte(0)).lowercased())"
        case 0x12: return "Switch wheel mode"
        default: return "Built-in function"
        }
    }

    private static func mouseName(_ button: UInt8) -> String {
        switch button {
        case 1: "Left click"
        case 2: "Right click"
        case 3: "Middle click"
        case 4: "Back"
        case 5: "Forward"
        case 9: "Scroll up"
        case 10: "Scroll down"
        case 0x68: "Scroll left"
        case 0x69: "Scroll right"
        default: "Mouse button \(button)"
        }
    }
}

/// The buttons of a mouse, by the numbers its firmware uses.
public enum MouseButton {
    /// The left button can't be changed, so there's always a way to click.
    public static let left: UInt8 = 1

    public static func name(_ id: UInt8) -> String {
        switch id {
        case 1: "Left button"
        case 2: "Right button"
        case 3: "Wheel click"
        case 4: "Back button"
        case 5: "Forward button"
        case 9: "Wheel up"
        case 10: "Wheel down"
        case 14: "Button underneath"
        case 15: "Thumb trigger"
        case 52: "Wheel tilt left"
        case 53: "Wheel tilt right"
        case 96: "DPI button"
        case 106: "Wheel mode button"
        default: "Button \(id)"
        }
    }

    /// What a button does as it leaves the factory, or nil if that isn't known.
    static func standard(_ id: UInt8, model: UInt16) -> Assignment? {
        common[id] ?? (model == 0x00AA ? basiliskV3Pro[id] : nil)
    }
    /// The same on every mouse.
    static let common: [UInt8: Assignment] = Dictionary(uniqueKeysWithValues: [1, 2, 3, 4, 5, 9, 10].map { ($0, .mouse($0)) })
    /// Read from a Basilisk V3 Pro.
    static let basiliskV3Pro: [UInt8: Assignment] = [
        14: Assignment(0x07, [0x04]), 15: .sensitivityClutch(400), 52: Assignment(0x0E, [0x68, 0x00, 0x14]),
        53: Assignment(0x0E, [0x69, 0x00, 0x14]), 96: .nextStage, 106: .scrollMode,
    ]
}

/// The keys of a keyboard. The firmware numbers them by position, not by letter.
public enum KeyboardKey {
    /// Key number to USB keyboard code, read from a BlackWidow V3 (US layout).
    static let usages: [UInt8: UInt8] = {
        var out: [UInt8: UInt8] = [:]
        func run(_ first: UInt8, _ codes: [UInt8]) { for (i, c) in codes.enumerated() { out[first + UInt8(i)] = c } }
        run(1, [0x35, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2D, 0x2E, 0x89, 0x2A])
        run(16, [0x2B, 0x14, 0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18, 0x0C, 0x12, 0x13, 0x2F, 0x30, 0x31])
        run(30, [0x39, 0x04, 0x16, 0x07, 0x09, 0x0A, 0x0B, 0x0D, 0x0E, 0x0F, 0x33, 0x34, 0x32, 0x28])
        run(45, [0x64, 0x1D, 0x1B, 0x06, 0x19, 0x05, 0x11, 0x10, 0x36, 0x37, 0x38, 0x87])
        run(61, [0x2C]); run(75, [0x49, 0x4C]); run(79, [0x50, 0x4A, 0x4D]); run(83, [0x52, 0x51, 0x4B, 0x4E]); run(89, [0x4F, 0x53, 0x5F, 0x5C, 0x59])
        run(95, [0x54, 0x60, 0x5D, 0x5A, 0x62, 0x55, 0x61, 0x5E, 0x5B, 0x63, 0x56, 0x57, 0x85, 0x58])
        run(110, [0x29]); run(112, Array(0x3A...0x48)); run(129, [0x65])
        return out
    }()
    static let modifiers: [UInt8: UInt8] = [44: 0x02, 57: 0x20, 58: 0x01, 60: 0x04, 62: 0x40, 64: 0x10, 127: 0x08]

    /// Every key that can be given another job. Fn (59) can't.
    public static let all: [UInt8] = (Array(usages.keys) + Array(modifiers.keys)).sorted()

    public static func standard(_ id: UInt8) -> Assignment? {
        modifiers[id].map { .key(0, modifiers: $0) } ?? usages[id].map { .key($0) }
    }
    public static func name(_ id: UInt8) -> String {
        standard(id).map { KeyNames.combination($0.data[1], $0.data[0]) } ?? "Key \(id)"
    }
    /// The key at a place in the 6 × 22 light grid.
    public static func at(row: Int, column: Int) -> UInt8? {
        let rows: [[Int: UInt8]] = [
            grid([(1, [110]), (3, Array(112...126))]),
            grid([(1, Array(1...13)), (14, [15, 75, 80, 85, 90, 95, 100, 105])]),
            grid([(1, Array(16...29)), (15, [76, 81, 86, 91, 96, 101, 106])]),
            grid([(1, Array(30...41)), (14, [43]), (18, [92, 97, 102])]),
            grid([(1, [44]), (3, Array(46...55)), (14, [57]), (16, [83]), (18, [93, 98, 103, 108])]),
            grid([(1, [58, 127, 60]), (7, [61]), (11, [62]), (13, [129, 64, 79, 84, 89]), (19, [99, 104])]),
        ]
        return rows.indices.contains(row) ? rows[row][column] : nil
    }
    private static func grid(_ runs: [(Int, [UInt8])]) -> [Int: UInt8] {
        Dictionary(uniqueKeysWithValues: runs.flatMap { start, ids in ids.enumerated().map { (start + $0, $1) } })
    }
}

public enum KeyNames {
    static let media: [UInt16: String] = [
        0xCD: "Play or pause", 0xB5: "Next track", 0xB6: "Previous track", 0xE2: "Mute sound", 0xE9: "Volume up", 0xEA: "Volume down",
    ]
    static let usages: [UInt8: String] = {
        var out: [UInt8: String] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890".enumerated() { out[0x04 + UInt8(i)] = String(c) }
        for i in 0..<12 { out[0x3A + UInt8(i)] = "F\(i + 1)" }
        for i in 0..<12 { out[0x68 + UInt8(i)] = "F\(i + 13)" }
        for (i, c) in "1234567890".enumerated() { out[0x59 + UInt8(i)] = "Keypad \(c)" }
        out.merge([0x28: "Return", 0x29: "Escape", 0x2A: "Delete", 0x2B: "Tab", 0x2C: "Space", 0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]",
                   0x31: "\\", 0x32: "#", 0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".", 0x38: "/", 0x39: "Caps Lock",
                   0x46: "Print Screen", 0x47: "Scroll Lock", 0x48: "Pause", 0x49: "Insert", 0x4A: "Home", 0x4B: "Page Up",
                   0x4C: "Forward Delete", 0x4D: "End", 0x4E: "Page Down", 0x4F: "→", 0x50: "←", 0x51: "↓", 0x52: "↑", 0x53: "Num Lock",
                   0x54: "Keypad /", 0x55: "Keypad *", 0x56: "Keypad -", 0x57: "Keypad +", 0x58: "Keypad Enter", 0x63: "Keypad .",
                   0x64: "§", 0x65: "Menu", 0x85: "Keypad ,", 0x87: "International 1", 0x89: "¥"]) { a, _ in a }
        return out
    }()

    /// For example `⌘C`, or `Left ⇧` for a modifier key by itself.
    public static func combination(_ usage: UInt8, _ modifiers: UInt8) -> String {
        let symbols: [(UInt8, String)] = [(1, "⌃"), (4, "⌥"), (2, "⇧"), (8, "⌘")]
        if usage == 0 {
            let names: [UInt8: String] = [1: "Control", 2: "Shift", 4: "Option", 8: "Command"]
            for bit in [UInt8(1), 2, 4, 8] {
                if modifiers == bit { return "Left \(names[bit]!)" }
                if modifiers == bit << 4 { return "Right \(names[bit]!)" }
            }
        }
        let held = symbols.filter { modifiers & ($0.0 | $0.0 << 4) != 0 }.map(\.1).joined()
        return held + (usage == 0 ? "" : usages[usage] ?? "Key \(usage)")
    }

    /// macOS key code to USB keyboard code, for recording a shortcut.
    public static func usage(macKeyCode code: UInt16) -> UInt8? {
        macKeys.indices.contains(Int(code)) && macKeys[Int(code)] != 0 ? macKeys[Int(code)] : nil
    }
    private static let macKeys: [UInt8] = [
        0x04, 0x16, 0x07, 0x09, 0x0B, 0x0A, 0x1D, 0x1B, 0x06, 0x19, 0x64, 0x05, 0x14, 0x1A, 0x08, 0x15,   // A S D F H G Z X C V § B Q W E R
        0x1C, 0x17, 0x1E, 0x1F, 0x20, 0x21, 0x23, 0x22, 0x2E, 0x26, 0x24, 0x2D, 0x25, 0x27, 0x30, 0x12,   // Y T 1 2 3 4 6 5 = 9 7 - 8 0 ] O
        0x18, 0x2F, 0x0C, 0x13, 0x28, 0x0F, 0x0D, 0x34, 0x0E, 0x33, 0x31, 0x36, 0x38, 0x11, 0x10, 0x37,   // U [ I P ⏎ L J ' K ; \ , / N M .
        0x2B, 0x2C, 0x35, 0x2A, 0, 0x29, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,                                    // ⇥ space ` ⌫ – esc
        0x6C, 0x63, 0, 0x55, 0, 0x57, 0, 0x53, 0, 0, 0, 0x54, 0x58, 0, 0x56, 0x6D,                        // F17 keypad: . * + clear / ⏎ - F18
        0x6E, 0x67, 0x62, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F, 0x6F, 0x60, 0x61, 0x89, 0x87, 0x85,   // F19 = 0 1 2 3 4 5 6 7 F20 8 9 ¥ _ ,
        0x3E, 0x3F, 0x40, 0x3C, 0x41, 0x42, 0, 0x44, 0, 0x68, 0x6B, 0x69, 0, 0x43, 0, 0x45,               // F5 F6 F7 F3 F8 F9 – F11 – F13 F16 F14 – F10 – F12
        0, 0x6A, 0x49, 0x4A, 0x4B, 0x4C, 0x3D, 0x4D, 0x3B, 0x4E, 0x3A, 0x50, 0x4F, 0x51, 0x52,            // – F15 help home ⇞ ⌦ F4 end F2 ⇟ F1 ← → ↓ ↑
    ]
}
