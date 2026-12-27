import Foundation

/// Works out what an effect looks like, for drawing it on screen. Timing is
/// matched by eye to real devices, so it's a close picture, not a recording.
public enum EffectPreview {
    /// The colour of one light at `time`. `x` and `y` run from 0 to 1 across
    /// the device, and `seed` tells lights apart in effects that twinkle.
    public static func colour(_ effect: Effect, x: Double, y: Double = 0.5, seed: Int = 0, time: Double) -> RGB {
        switch effect {
        case .off: return .black
        case .solid(let c): return c
        case .spectrum(let rate): return hue(time / (8 * pace(rate)))
        case .wave(let reversed, let rate): return hue(x * 0.9 + (reversed ? time : -time) / (3 * pace(rate)))
        case .breathing(let list):
            let cycle = time / 4, step = Int(cycle.rounded(.down))
            let level = pow(sin(.pi * (cycle - Double(step))), 2)
            let c = list.isEmpty ? hue(noise(step, 7)) : list[abs(step) % list.count]
            return scaled(c, level)
        case .reactive(let c, let speed):
            // Pretend presses: each light is hit now and then, and fades.
            let every = 5.0, offset = noise(seed, 1) * every
            let turn = ((time + offset) / every).rounded(.down)
            guard noise(seed, Int(turn) &+ 3) < 0.35 else { return .black }
            let age = time + offset - turn * every
            return scaled(c, max(0, 1 - age / (0.5 * Double(speed))))
        case .ripple(let c):
            // A ring spreading from a new pretend key press every so often.
            let every = 1.6, turn = Int((time / every).rounded(.down)), age = time / every - Double(turn)
            let away = hypot(x - noise(turn, 5), (y - noise(turn, 6)) * 0.3)
            return scaled(c, max(0, 1 - abs(away - age * 0.9) * 9) * (1 - age))
        case .starlight(let list, let speed):
            let every = 1.2 + 0.9 * Double(speed), offset = noise(seed, 2) * every
            let turn = ((time + offset) / every).rounded(.down)
            let pick = noise(seed, Int(turn) &+ 11)
            guard pick < 0.45 else { return .black }
            let c = list.isEmpty ? hue(pick / 0.45) : list[Int(pick * 1000) % list.count]
            return scaled(c, pow(sin(.pi * ((time + offset) / every - turn)), 2))
        }
    }

    private static func pace(_ rate: UInt8) -> Double { Double(max(rate, 1)) / Double(Effect.usualRate) }

    /// `level` runs from 0 to 1.
    public static func scaled(_ c: RGB, _ level: Double) -> RGB {
        func s(_ v: UInt8) -> UInt8 { UInt8((Double(v) * min(max(level, 0), 1)).rounded()) }
        return RGB(s(c.r), s(c.g), s(c.b))
    }

    /// Mixed with white, so text in this colour is easy to read.
    public static func lifted(_ c: RGB) -> RGB {
        func l(_ v: UInt8) -> UInt8 { UInt8(Int(v) + (255 - Int(v)) * 45 / 100) }
        return RGB(l(c.r), l(c.g), l(c.b))
    }

    /// A fully saturated colour; 0 and 1 are both red.
    public static func hue(_ h: Double) -> RGB {
        let h = (h - h.rounded(.down)) * 6
        func channel(_ shift: Double) -> UInt8 {
            let k = (h + shift).truncatingRemainder(dividingBy: 6)
            return UInt8((255 * min(max(min(k, 4 - k), 0), 1)).rounded())
        }
        return RGB(channel(2), channel(0), channel(4))
    }

    /// A repeatable value from 0 to 1 that looks random.
    static func noise(_ a: Int, _ b: Int) -> Double {
        var v = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663)) &+ 0x9E37_79B9_7F4A_7C15
        v = (v ^ (v >> 30)) &* 0xBF58_476D_1CE4_E5B9
        v = (v ^ (v >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((v ^ (v >> 31)) >> 11) / Double(1 << 53)
    }
}
