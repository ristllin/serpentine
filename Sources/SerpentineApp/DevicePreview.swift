import RazerKit
import SwiftUI

/// A drawing of the device showing its lights as they're set now.
struct DevicePreview: View {
    @ObservedObject var device: DeviceModel
    /// Colours for single keys, when those are in use instead of an effect.
    var keys: [[RGB]]?
    /// Used instead of the lights, for example to show which keys are remapped.
    var marks: ((Int, Int) -> RGB)?
    var highlight: UInt8?
    /// Nil when the drawing can't be clicked.
    var paint: ((Int, Int) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active

    private var paused: Bool { still || active == .inactive }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || !moves)) { timeline in
            // A paused picture shows a moment when every effect is lit.
            let time = paused ? 2 : timeline.date.timeIntervalSinceReferenceDate
            switch device.product.family {
            case "Keyboard" where device.product.grid != nil:
                KeyboardDrawing(colour: marks ?? { keyColour($0, $1, time) }, paint: paint, action: marks == nil ? "Colour" : "Choose")
            case "Mouse":
                MouseDrawing(colour: { light($0, x: $1, time) }, highlight: highlight).aspectRatio(0.62, contentMode: .fit)
            case "Microphone":
                MicrophoneDrawing(muted: device.state.micMuted == true, meter: device.meter).aspectRatio(0.62, contentMode: .fit)
            default:
                Image(systemName: device.product.symbol).resizable().scaledToFit().fontWeight(.ultraLight)
                    .foregroundStyle(light(.all, x: 0.5, time).color.gradient).padding(40)
            }
        }
        .accessibilityElement(children: paint == nil ? .ignore : .contain).accessibilityLabel("Preview of \(device.product.fullName)")
    }

    private var moves: Bool {
        if marks != nil || keys != nil { return false }
        return device.state.effects.values.contains { ![.off, .solid].contains($0.kind) }
    }

    private func keyColour(_ row: Int, _ column: Int, _ time: Double) -> RGB {
        if let keys, keys.indices.contains(row), keys[row].indices.contains(column) { return dimmed(keys[row][column], .backlight) }
        return dimmed(EffectPreview.colour(device.state.effects[.backlight] ?? .off, x: Double(column) / 21, y: Double(row) / 5,
                                           seed: row * 22 + column, time: time), .backlight)
    }

    /// The effect on one light, or on the first light the device has.
    private func light(_ led: LED, x: Double, _ time: Double) -> RGB {
        guard let effect = device.state.effects[led] ?? device.state.effects.values.first else { return RGB(60, 70, 66) }
        return dimmed(EffectPreview.colour(effect, x: x, seed: Int(led.rawValue) + Int(x * 40), time: time), led)
    }

    /// Screens show low brightness much darker than lights do, so lift it.
    private func dimmed(_ c: RGB, _ led: LED) -> RGB {
        EffectPreview.scaled(c, pow(Double(device.state.brightness[led] ?? 100) / 100, 0.6))
    }
}

/// A full-size keyboard, measured in key widths.
struct KeyboardDrawing: View {
    struct Key: Identifiable {
        var row, column: Int
        var x, width: Double
        var height = 1.0
        var label: String
        var id: Int { row * 22 + column }
    }

    /// Where each key sits, and its place in the BlackWidow V3's 6 × 22 light grid.
    static let keys: [Key] = {
        var out: [Key] = []
        func run(_ row: Int, _ column: Int, _ x: Double, _ labels: String, widths: [Double] = []) {
            var x = x
            for (i, label) in labels.split(separator: " ").enumerated() {
                let w = widths.indices.contains(i) ? widths[i] : 1
                out.append(Key(row: row, column: column + i, x: x, width: w, label: String(label)))
                x += w
            }
        }
        run(0, 1, 0, "esc"); run(0, 3, 2, "F1 F2 F3 F4"); run(0, 7, 6.5, "F5 F6 F7 F8"); run(0, 11, 11, "F9 F10 F11 F12")
        run(1, 1, 0, "` 1 2 3 4 5 6 7 8 9 0 - =")
        run(1, 14, 13, "⌫", widths: [2])
        run(2, 1, 0, "tab Q W E R T Y U I O P [ ] \\", widths: [1.5] + Array(repeating: 1, count: 12) + [1.5])
        run(3, 1, 0, "caps A S D F G H J K L ; '", widths: [1.75]); run(3, 14, 12.75, "⏎", widths: [2.25])
        run(4, 1, 0, "⇧", widths: [2.25]); run(4, 3, 2.25, "Z X C V B N M , . /"); run(4, 14, 12.25, "⇧", widths: [2.75])
        run(5, 1, 0, "ctrl win alt", widths: [1.25, 1.25, 1.25]); run(5, 7, 3.75, "space", widths: [6.25])
        run(5, 11, 10, "alt fn menu ctrl", widths: [1.25, 1.25, 1.25, 1.25])
        run(0, 15, 15.25, "prt scr pau"); run(1, 15, 15.25, "ins home pgup"); run(2, 15, 15.25, "del end pgdn")
        run(4, 16, 16.25, "↑"); run(5, 15, 15.25, "← ↓ →")
        run(1, 18, 18.5, "num / * -"); run(2, 18, 18.5, "7 8 9 +"); run(3, 18, 18.5, "4 5 6")
        run(4, 18, 18.5, "1 2 3 ⏎"); run(5, 19, 18.5, "0 .", widths: [2, 1])
        for i in out.indices where (out[i].row, out[i].column) == (2, 21) || (out[i].row, out[i].column) == (4, 21) { out[i].height = 2 }
        return out
    }()

    var colour: (Int, Int) -> RGB
    var paint: ((Int, Int) -> Void)?
    /// What a click does, for VoiceOver.
    var action = "Colour"

    private static let aspect = 22.5 / 6.7
    /// Size of one key, for a drawing this wide.
    private static func unit(_ size: CGSize) -> Double { size.width / 23 }
    private static func frame(_ key: Key, _ u: Double) -> CGRect {
        CGRect(x: (0.25 + key.x) * u, y: (0.25 + Double(key.row) + (key.row > 0 ? 0.2 : 0)) * u,
               width: (key.width - 0.1) * u, height: (key.height - 0.1) * u)
    }

    var body: some View {
        GeometryReader { geo in
            let u = Self.unit(geo.size)
            Canvas { context, size in
                let board = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 0.35 * u)
                context.fill(board, with: .color(Color(white: 0.07)))
                context.stroke(board, with: .color(.white.opacity(0.14)))
                for key in Self.keys {
                    let c = colour(key.row, key.column), rect = Self.frame(key, u)
                    let cap = Path(roundedRect: rect, cornerRadius: 0.14 * u)
                    context.fill(cap, with: .color(Color(white: 0.12)))
                    context.fill(cap, with: .color(c.color.opacity(0.32)))
                    context.stroke(cap, with: .color(c.color.opacity(0.8)), lineWidth: max(0.6, 0.05 * u))
                    // Unlit letters stay readable, as they are on the real keys.
                    let lit = Int(c.r) + Int(c.g) + Int(c.b) > 60
                    let text = Text(key.label).font(.system(size: (key.label.count > 3 ? 0.27 : 0.33) * u, weight: .semibold))
                        .foregroundStyle(lit ? EffectPreview.lifted(c).color : Color(white: 0.45))
                    context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if let key = Self.keys.first(where: { Self.frame($0, u).contains(drag.location) }) { paint?(key.row, key.column) }
            }, including: paint == nil ? .none : .all)
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .accessibilityChildren {
            if let paint { ForEach(Self.keys) { key in Button("\(action) the \(KeyboardKey.at(row: key.row, column: key.column).map(KeyboardKey.name) ?? key.label) key") { paint(key.row, key.column) } } }
        }
    }
}

struct MouseDrawing: View {
    /// Colour of a light at a position from 0 (left) to 1 (right).
    var colour: (LED, Double) -> RGB
    /// The button being changed, by its firmware number.
    var highlight: UInt8?
    private static let spots: [UInt8: (Double, Double)] = [
        2: (0.7, 0.18), 3: (0.5, 0.2), 9: (0.5, 0.13), 10: (0.5, 0.27), 52: (0.4, 0.2), 53: (0.6, 0.2),
        106: (0.5, 0.36), 96: (0.5, 0.43), 5: (0.1, 0.4), 4: (0.1, 0.5), 15: (0.07, 0.6),
    ]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // Light spilling out underneath.
                Self.outline(w, h).stroke(LinearGradient(colors: stride(from: 0.0, through: 1, by: 0.125).map { colour(.underglow, $0).color },
                                                         startPoint: .leading, endPoint: .trailing), lineWidth: w * 0.05)
                    .blur(radius: w * 0.035)
                Self.outline(w, h).fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                Self.outline(w, h).stroke(.white.opacity(0.14))
                // The gap between the buttons.
                Path { p in p.move(to: CGPoint(x: w * 0.5, y: h * 0.03)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.42)) }
                    .stroke(.black.opacity(0.8), lineWidth: w * 0.02)
                Capsule().fill(Color(white: 0.05)).frame(width: w * 0.17, height: h * 0.22).position(x: w * 0.5, y: h * 0.2)
                Capsule().strokeBorder(colour(.scrollWheel, 0.5).color, lineWidth: w * 0.025)
                    .frame(width: w * 0.13, height: h * 0.18).position(x: w * 0.5, y: h * 0.2)
                    .shadow(color: colour(.scrollWheel, 0.5).color, radius: w * 0.05)
                Capsule().fill(Color(white: 0.24)).frame(width: w * 0.06, height: h * 0.045).position(x: w * 0.5, y: h * 0.36)
                ForEach([0.4, 0.5], id: \.self) { y in
                    Capsule().fill(Color(white: 0.26)).frame(width: w * 0.045, height: h * 0.085).position(x: w * 0.1, y: h * y)
                }
                // A plain badge where the mouse has its light-up logo.
                Image(systemName: "hexagon.fill").resizable().scaledToFit().frame(width: w * 0.2)
                    .foregroundStyle(colour(.logo, 0.5).color).shadow(color: colour(.logo, 0.5).color, radius: w * 0.07)
                    .position(x: w * 0.5, y: h * 0.74)
                if let spot = highlight.flatMap({ Self.spots[$0] }) {
                    Circle().fill(.white.opacity(0.25)).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .frame(width: w * 0.17).position(x: w * spot.0, y: h * spot.1)
                }
            }
        }
    }

    static func outline(_ w: Double, _ h: Double) -> Path {
        Path { p in
            p.move(to: CGPoint(x: w * 0.3, y: h * 0.03))
            p.addQuadCurve(to: CGPoint(x: w * 0.7, y: h * 0.03), control: CGPoint(x: w * 0.5, y: 0))
            p.addCurve(to: CGPoint(x: w * 0.88, y: h * 0.45), control1: CGPoint(x: w * 0.9, y: h * 0.05), control2: CGPoint(x: w * 0.86, y: h * 0.3))
            p.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.98), control1: CGPoint(x: w * 0.98, y: h * 0.8), control2: CGPoint(x: w * 0.8, y: h * 0.98))
            p.addCurve(to: CGPoint(x: w * 0.08, y: h * 0.48), control1: CGPoint(x: w * 0.2, y: h * 0.98), control2: CGPoint(x: 0, y: h * 0.8))
            p.addCurve(to: CGPoint(x: w * 0.3, y: h * 0.03), control1: CGPoint(x: w * 0.14, y: h * 0.3), control2: CGPoint(x: w * 0.1, y: h * 0.05))
        }
    }
}

struct MicrophoneDrawing: View {
    var muted: Bool
    @ObservedObject var meter: LevelMeter

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, tint: Color = muted ? .red : RGB.green.color
            ZStack {
                Ellipse().fill(Color(white: 0.12)).overlay(Ellipse().stroke(.white.opacity(0.14))).frame(width: w * 0.8, height: h * 0.1).position(x: w * 0.5, y: h * 0.93)
                Rectangle().fill(Color(white: 0.18)).frame(width: w * 0.08, height: h * 0.22).position(x: w * 0.5, y: h * 0.8)
                Capsule().fill(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
                    .frame(width: w * 0.5, height: h * 0.72).position(x: w * 0.5, y: h * 0.38)
                // The grille lights up with your voice while the test runs.
                VStack(spacing: h * 0.014) {
                    ForEach(0..<9, id: \.self) { i in
                        let on = Double(meter.level) > Double(8 - i) / 9
                        Capsule().fill(on ? tint : Color(white: 0.03)).frame(width: w * 0.36, height: h * 0.018)
                    }
                }
                .position(x: w * 0.5, y: h * 0.24)
                Circle().fill(tint).frame(width: w * 0.06).shadow(color: tint, radius: w * 0.05).position(x: w * 0.5, y: h * 0.5)
                Circle().fill(Color(white: 0.2)).overlay(Circle().stroke(.white.opacity(0.2))).frame(width: w * 0.16).position(x: w * 0.5, y: h * 0.61)
            }
        }
    }
}
