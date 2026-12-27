import Foundation

public struct RGB: Hashable, Codable, Sendable {
    public var r, g, b: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { (self.r, self.g, self.b) = (r, g, b) }
    public var bytes: [UInt8] { [r, g, b] }
    public static let green = RGB(0x44, 0xD6, 0x2C)
    public static let black = RGB(0, 0, 0)

    public init?(hex: String) {
        let text = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(UInt8(value >> 16), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF))
    }
    public var hex: String { String(format: "%02X%02X%02X", r, g, b) }
}

public enum LED: UInt8, Codable, Sendable, CaseIterable {
    case all = 0x00, scrollWheel = 0x01, logo = 0x04, backlight = 0x05
    case macro = 0x07, game = 0x08, underglow = 0x0A, rightSide = 0x10, leftSide = 0x11

    public var title: String {
        switch self {
        case .all: "All lights"
        case .scrollWheel: "Scroll wheel"
        case .logo: "Logo"
        case .backlight: "Backlight"
        case .macro: "Macro light"
        case .game: "Game mode light"
        case .underglow: "Underglow"
        case .rightSide: "Right side"
        case .leftSide: "Left side"
        }
    }
}

public enum Effect: Hashable, Codable, Sendable {
    case off
    case solid(RGB)
    case spectrum(rate: UInt8 = Effect.usualRate)
    case wave(reversed: Bool, rate: UInt8 = Effect.usualRate)
    case breathing([RGB])          // 0 colours means random
    case reactive(RGB, speed: UInt8)      // 1 short … 4 long
    case starlight([RGB], speed: UInt8)   // 1 fast … 3 slow
    case ripple(RGB)

    /// Time per step for effects that move: a lower rate is faster.
    public static let usualRate: UInt8 = 0x28

    public enum Kind: String, CaseIterable, Codable, Sendable {
        case off, solid, spectrum, wave, breathing, reactive, ripple, starlight

        /// The number devices use for it.
        public init?(code: UInt8) {
            let codes: [UInt8: Kind] = [0: .off, 1: .solid, 2: .breathing, 3: .spectrum, 4: .wave, 5: .reactive, 6: .ripple, 7: .starlight]
            guard let kind = codes[code] else { return nil }
            self = kind
        }
        public var title: String { self == .solid ? "Static" : rawValue.capitalized }
    }

    public var kind: Kind {
        switch self {
        case .off: .off
        case .solid: .solid
        case .spectrum: .spectrum
        case .wave: .wave
        case .breathing: .breathing
        case .reactive: .reactive
        case .starlight: .starlight
        case .ripple: .ripple
        }
    }
}

extension Effect {
    /// Written out because files from older versions don't give a rate.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = c.allKeys.first, c.allKeys.count == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Expected one effect"))
        }
        switch key {
        case .off: self = .off
        case .solid: self = .solid(try c.nestedContainer(keyedBy: SolidCodingKeys.self, forKey: key).decode(RGB.self, forKey: ._0))
        case .spectrum:
            let v = try c.nestedContainer(keyedBy: SpectrumCodingKeys.self, forKey: key)
            self = .spectrum(rate: try v.decodeIfPresent(UInt8.self, forKey: .rate) ?? Self.usualRate)
        case .wave:
            let v = try c.nestedContainer(keyedBy: WaveCodingKeys.self, forKey: key)
            self = .wave(reversed: try v.decode(Bool.self, forKey: .reversed), rate: try v.decodeIfPresent(UInt8.self, forKey: .rate) ?? Self.usualRate)
        case .breathing: self = .breathing(try c.nestedContainer(keyedBy: BreathingCodingKeys.self, forKey: key).decode([RGB].self, forKey: ._0))
        case .reactive:
            let v = try c.nestedContainer(keyedBy: ReactiveCodingKeys.self, forKey: key)
            self = .reactive(try v.decode(RGB.self, forKey: ._0), speed: try v.decode(UInt8.self, forKey: .speed))
        case .starlight:
            let v = try c.nestedContainer(keyedBy: StarlightCodingKeys.self, forKey: key)
            self = .starlight(try v.decode([RGB].self, forKey: ._0), speed: try v.decode(UInt8.self, forKey: .speed))
        case .ripple: self = .ripple(try c.nestedContainer(keyedBy: RippleCodingKeys.self, forKey: key).decode(RGB.self, forKey: ._0))
        }
    }

    /// The effect in a reply to `Command.getEffect`: store, light, effect, two
    /// options, number of colours, colours. Nil if the app can't recreate it.
    init?(reply: RazerPacket) {
        let a = reply.arguments
        let list = (0..<min(Int(a[5]), 2)).map { RGB(a[6 + $0 * 3], a[7 + $0 * 3], a[8 + $0 * 3]) }
        switch a[2] {
        case 0x00: self = .off
        case 0x01: guard let c = list.first else { return nil }; self = .solid(c)
        case 0x02: self = .breathing(list)
        // Set without a rate, a device reports 0 and uses its usual one.
        case 0x03: self = .spectrum(rate: a[4] == 0 ? Effect.usualRate : a[4])
        case 0x04: self = .wave(reversed: a[3] == 2, rate: a[4] == 0 ? Effect.usualRate : a[4])
        case 0x05: guard let c = list.first else { return nil }; self = .reactive(c, speed: min(max(a[4], 1), 4))
        case 0x06: guard let c = list.first else { return nil }; self = .ripple(c)
        case 0x07: self = .starlight(list, speed: min(max(a[4], 1), 3))
        default: return nil
        }
    }
}

/// Builders for every report the app sends. Each returns a packet with a
/// placeholder transaction ID, which the device model fills in.
public enum Command {
    static let store: UInt8 = 0x01

    // MARK: Identity
    public static let firmware = RazerPacket(class: 0x00, command: 0x81, size: 0x02)

    // MARK: Lighting
    /// With `temporary`, the device shows the effect but keeps the stored one.
    public static func effect(_ effect: Effect, led: LED, extended: Bool, temporary: Bool = false) -> RazerPacket {
        extended ? extendedEffect(effect, led: led, slot: temporary ? 0 : store) : standardEffect(effect)
    }

    private static func extendedEffect(_ effect: Effect, led: LED, slot: UInt8) -> RazerPacket {
        func make(_ id: UInt8, _ size: UInt8, _ rest: [UInt8] = []) -> RazerPacket {
            RazerPacket(class: 0x0F, command: 0x02, size: size, arguments: [slot, led.rawValue, id] + rest)
        }
        func colours(_ list: [RGB]) -> [UInt8] { [UInt8(list.count)] + list.flatMap(\.bytes) }
        switch effect {
        case .off: return make(0x00, 0x06)
        case .solid(let c): return make(0x01, 0x09, [0, 0] + colours([c]))
        case .spectrum(let rate): return make(0x03, 0x06, [1, max(rate, 1)])
        case .wave(let reversed, let rate): return make(0x04, 0x06, [reversed ? 2 : 1, max(rate, 1)])
        case .breathing(let list):
            let list = Array(list.prefix(2))
            guard !list.isEmpty else { return make(0x02, 0x06) }
            return make(0x02, UInt8(6 + 3 * list.count), [UInt8(list.count), 0] + colours(list))
        case .reactive(let c, let speed):
            return make(0x05, 0x09, [0, min(max(speed, 1), 4)] + colours([c]))
        case .starlight(let list, let speed):
            let list = Array(list.prefix(2)), speed = min(max(speed, 1), 3)
            guard !list.isEmpty else { return make(0x07, 0x06, [0, speed]) }
            return make(0x07, UInt8(6 + 3 * list.count), [0, speed] + colours(list))
        case .ripple(let c): return make(0x06, 0x09, [0, 0x1E] + colours([c]))
        }
    }

    /// Reads the stored effect. Only devices with extended lighting answer.
    public static func getEffect(led: LED) -> RazerPacket {
        RazerPacket(class: 0x0F, command: 0x82, size: 0x0C, arguments: [store, led.rawValue])
    }

    /// Which lights the device has, and the effects each one can show.
    public static let getLights = RazerPacket(class: 0x0F, command: 0x80, size: 0x50)
    public static func getSupportedEffects(led: UInt8) -> RazerPacket {
        RazerPacket(class: 0x0F, command: 0x81, size: 0x50, arguments: [led])
    }

    private static func standardEffect(_ effect: Effect) -> RazerPacket {
        func make(_ size: UInt8, _ args: [UInt8]) -> RazerPacket {
            RazerPacket(class: 0x03, command: 0x0A, size: size, arguments: args)
        }
        switch effect {
        case .off: return make(0x01, [0x00])
        case .solid(let c): return make(0x04, [0x06] + c.bytes)
        case .spectrum: return make(0x01, [0x04])
        case .wave(let reversed, _): return make(0x02, [0x01, reversed ? 2 : 1])
        case .breathing(let list):
            let list = Array(list.prefix(2))
            guard !list.isEmpty else { return make(0x08, [0x03, 0x03]) }
            return make(0x08, [0x03, UInt8(list.count)] + list.flatMap(\.bytes))
        case .reactive(let c, let speed): return make(0x05, [0x02, min(max(speed, 1), 4)] + c.bytes)
        case .ripple: return standardEffect(.off)   // never offered: older devices have no ripple
        case .starlight(let list, let speed):
            let list = Array(list.prefix(2)), speed = min(max(speed, 1), 3)
            guard !list.isEmpty else { return make(0x01, [0x19, 0x03, speed]) }
            return make(0x01, [0x19, UInt8(list.count), speed] + list.flatMap(\.bytes))
        }
    }

    public static func setBrightness(_ value: UInt8, led: LED, extended: Bool) -> RazerPacket {
        RazerPacket(class: extended ? 0x0F : 0x03, command: extended ? 0x04 : 0x03, size: 0x03,
                    arguments: [store, led.rawValue, value])
    }
    public static func getBrightness(led: LED, extended: Bool) -> RazerPacket {
        RazerPacket(class: extended ? 0x0F : 0x03, command: extended ? 0x84 : 0x83, size: 0x03,
                    arguments: [store, led.rawValue])
    }

    /// Colours for part of one row of the key or light grid.
    public static func frameRow(_ row: UInt8, from column: UInt8, _ colours: [RGB]) -> RazerPacket {
        precondition(!colours.isEmpty && colours.count <= 25)
        return RazerPacket(class: 0x0F, command: 0x03, size: 0x47,
                           arguments: [0, 0, row, column, column + UInt8(colours.count) - 1]
                               + colours.flatMap(\.bytes))
    }
    public static let showFrame = RazerPacket(class: 0x0F, command: 0x02, size: 0x0C, arguments: [0, 0, 0x08])

    // MARK: Mouse
    public static func setDPI(x: UInt16, y: UInt16) -> RazerPacket {
        RazerPacket(class: 0x04, command: 0x05, size: 0x07, arguments: [store] + be(x) + be(y))
    }
    /// Reads the DPI in use now, not the stored one.
    public static let getDPI = RazerPacket(class: 0x04, command: 0x85, size: 0x07, arguments: [0])

    public static func setStages(_ stages: DPIStages) -> RazerPacket {
        var args: [UInt8] = [store, stages.activeID, UInt8(stages.values.count)]
        for (i, dpi) in stages.values.enumerated() {
            args += [stages.firstID + UInt8(i)] + be(dpi) + be(dpi) + [0, 0]
        }
        return RazerPacket(class: 0x04, command: 0x06, size: 0x26, arguments: args)
    }
    public static let getStages = RazerPacket(class: 0x04, command: 0x86, size: 0x26, arguments: [store])

    public static func setPolling(_ hz: Int) -> RazerPacket? {
        guard [125, 500, 1000].contains(hz) else { return nil }
        return RazerPacket(class: 0x00, command: 0x05, size: 0x01, arguments: [UInt8(1000 / hz)])
    }
    public static let getPolling = RazerPacket(class: 0x00, command: 0x85, size: 0x01)

    public enum Wheel: UInt8, CaseIterable, Sendable { case freeSpin = 0x14, acceleration = 0x16, smartReel = 0x17 }
    public static func setWheel(_ setting: Wheel, _ on: Bool) -> RazerPacket {
        RazerPacket(class: 0x02, command: setting.rawValue, size: 0x02, arguments: [store, on ? 1 : 0])
    }
    public static func getWheel(_ setting: Wheel) -> RazerPacket {
        RazerPacket(class: 0x02, command: setting.rawValue | 0x80, size: 0x02, arguments: [store])
    }

    /// How far the mouse can be lifted before it stops tracking.
    public static let getTracking = RazerPacket(class: 0x0B, command: 0x83, size: 0x03, arguments: [0, 4])
    public static func setTracking(_ on: Bool) -> RazerPacket {
        RazerPacket(class: 0x0B, command: 0x03, size: 0x03, arguments: [0, 4, on ? 1 : 0])
    }
    public static let getLiftOff = RazerPacket(class: 0x0B, command: 0x8B, size: 0x04, arguments: [0, 4])
    public static func setLiftOff(_ level: UInt8) -> RazerPacket {
        RazerPacket(class: 0x0B, command: 0x0B, size: 0x04, arguments: [0, 4, 1, level])
    }

    // MARK: Buttons and keys
    public static let getButtons = RazerPacket(class: 0x02, command: 0x84, size: 0x50)
    /// Slot 0 is what's in use now; slot 1 is what the device remembers.
    public static func setAssignment(_ a: Assignment, for c: Control, slot: UInt8, keyboard: Bool) -> RazerPacket {
        RazerPacket(class: 0x02, command: keyboard ? 0x0D : 0x0C, size: 0x0A,
                    arguments: [slot, c.id, c.shifted ? 1 : 0, a.function, UInt8(a.data.count)] + a.data)
    }
    public static func getAssignment(_ c: Control, slot: UInt8, keyboard: Bool) -> RazerPacket {
        RazerPacket(class: 0x02, command: keyboard ? 0x8D : 0x8C, size: 0x0A, arguments: [slot, c.id, c.shifted ? 1 : 0])
    }

    // MARK: Power and keyboard
    public static func setSleep(_ seconds: UInt16) -> RazerPacket { RazerPacket(class: 0x07, command: 0x03, size: 0x02, arguments: be(seconds)) }
    public static let getSleep = RazerPacket(class: 0x07, command: 0x83, size: 0x02)
    public static func setLowPower(_ raw: UInt8) -> RazerPacket { RazerPacket(class: 0x07, command: 0x01, size: 0x01, arguments: [raw]) }
    public static let getLowPower = RazerPacket(class: 0x07, command: 0x81, size: 0x01)
    public static let battery = RazerPacket(class: 0x07, command: 0x80, size: 0x02)
    public static let charging = RazerPacket(class: 0x07, command: 0x84, size: 0x02)
    public static func setGameMode(_ on: Bool) -> RazerPacket {
        RazerPacket(class: 0x03, command: 0x00, size: 0x03, arguments: [store, LED.game.rawValue, on ? 1 : 0])
    }
    public static let getGameMode = RazerPacket(class: 0x03, command: 0x80, size: 0x03,
                                                arguments: [store, LED.game.rawValue])

    static func be(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
}

/// The sensitivity steps the mouse's own DPI button cycles through.
public struct DPIStages: Hashable, Codable, Sendable {
    public var values: [UInt16]
    public var active: Int
    /// Some mice number stages from 0 and others from 1; keep what the mouse uses.
    public var firstID: UInt8

    public init(values: [UInt16], active: Int, firstID: UInt8 = 0) {
        self.values = Array(values.prefix(5))
        self.active = min(max(active, 0), max(self.values.count - 1, 0))
        self.firstID = firstID
    }
    public var activeID: UInt8 { firstID + UInt8(active) }

    public init?(reply: RazerPacket) {
        let a = reply.arguments
        let count = Int(a[2])
        guard (1...5).contains(count) else { return nil }
        firstID = a[3]
        values = (0..<count).map { UInt16(a[4 + $0 * 7]) << 8 | UInt16(a[5 + $0 * 7]) }
        guard a[1] >= firstID, Int(a[1] - firstID) < count else { return nil }
        active = Int(a[1] - firstID)
    }
}
