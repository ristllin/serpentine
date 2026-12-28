import RazerKit
import SwiftUI

struct LightingSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    @State private var led: LED?
    /// Nil if the device doesn’t say what it’s showing and nothing was chosen here.
    @State private var kind: Effect.Kind?
    @State private var first = RGB.green.color
    @State private var second = Color.blue
    @State private var twoColours = false
    @State private var randomColours = false
    @State private var reversed = false
    @State private var speed = 2.0
    @State private var rate = Double(Effect.usualRate)

    /// From slow to fast; the middle one is what Razer uses.
    private static let rates: [Double] = [0xA0, 0x60, Double(Effect.usualRate), 0x18, 0x0C]
    private var zones: [Zone] { device.product.zones.filter { led == nil || $0.led == led } }

    private var effect: Effect? {
        let colours = randomColours ? [] : twoColours ? [RGB(first), RGB(second)] : [RGB(first)]
        switch kind {
        case nil: return nil
        case .off: return .off
        case .solid: return .solid(RGB(first))
        case .spectrum: return .spectrum(rate: UInt8(rate))
        case .wave: return .wave(reversed: reversed, rate: UInt8(rate))
        case .breathing: return .breathing(colours)
        case .reactive: return .reactive(RGB(first), speed: UInt8(speed))
        case .ripple: return .ripple(RGB(first))
        case .starlight: return .starlight(colours, speed: UInt8(min(speed, 3)))
        }
    }

    var body: some View {
        if device.product.hasEffects { Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { ForEach(Look.allCases) { look in LookButton(look: look) { model.apply(look, on: device) } } }
            }
        } }
        Section {
            if device.product.zones.count > 1 {
                Picker("Zone", selection: $led) {
                    Text("Everything").tag(LED?.none)
                    ForEach(device.product.zones.filter { $0.led != .all }) { Text($0.led.title).tag(LED?.some($0.led)) }
                }
            }
            let effects = device.product.effects(for: zones)
            if !effects.isEmpty {
                Picker("Effect", selection: $kind) {
                    if kind == nil { Text("Choose…").tag(Effect.Kind?.none) }
                    ForEach(effects, id: \.self) { Text($0.title).tag(Effect.Kind?.some($0)) }
                }
            }
            if kind == .breathing || kind == .starlight { Toggle("Random colours", isOn: $randomColours) }
            if kind == .solid || kind == .reactive || kind == .ripple || ((kind == .breathing || kind == .starlight) && !randomColours) {
                ColourRow(title: "Colour", colour: $first)
                if kind == .breathing || kind == .starlight {
                    Toggle("Second colour", isOn: $twoColours)
                    if twoColours { ColourRow(title: "Second colour", colour: $second) }
                }
            }
            if kind == .wave { Toggle("Reverse direction", isOn: $reversed) }
            if kind == .wave || kind == .spectrum {
                let step = Self.rates.indices.min { abs(Self.rates[$0] - rate) < abs(Self.rates[$1] - rate) }!
                ValueSlider(title: "Speed", value: Binding(get: { Double(step) }, set: { rate = Self.rates[Int($0)] }),
                            range: 0...Double(Self.rates.count - 1), step: 1, text: "\(step + 1) of \(Self.rates.count)", ends: ("Slow", "Fast"))
            }
            if kind == .reactive { ValueSlider(title: "Duration", value: $speed, range: 1...4, step: 1, text: ValueText.reactive(speed)) }
            if kind == .starlight { ValueSlider(title: "Duration", value: $speed, range: 1...3, step: 1, text: "\(Int(min(speed, 3))) of 3") }
            // Some older models never say how bright they are.
            let brightness = zones.compactMap { device.state.brightness[$0.led] ?? model.lighting(device).brightness["\($0.led.rawValue)"] }.max()
            ValueSlider(title: "Brightness", value: Binding(get: { Double(brightness ?? 100) }, set: { model.setBrightness(Int($0.rounded()), zones: zones, on: device) }),
                        range: 0...100, text: brightness.map { "\($0)%" } ?? "–")
        }
        .onAppear(perform: load)
        .onChange(of: led) { load() }
        .onChange(of: device.state.effects) { load() }
        .onChange(of: effect) { _, new in if let new, new != saved { model.setEffect(new, zones: zones, on: device) } }
    }

    private var saved: Effect? {
        zones.first.flatMap { device.state.effects[$0.led] ?? model.lighting(device).effects["\($0.led.rawValue)"] }
    }

    private func load() {
        kind = saved?.kind
        guard let saved else { return }
        func use(_ list: [RGB]) {
            randomColours = list.isEmpty
            if let c = list.first { first = c.color }
            twoColours = list.count > 1
            if list.count > 1 { second = list[1].color }
        }
        switch saved {
        case .solid(let c), .ripple(let c): first = c.color
        case .wave(let r, let s): reversed = r; rate = Double(s)
        case .spectrum(let s): rate = Double(s)
        case .breathing(let l): use(l)
        case .reactive(let c, let s): first = c.color; speed = Double(s)
        case .starlight(let l, let s): use(l); speed = Double(s)
        case .off: break
        }
    }
}

struct KeysSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    @Binding var brush: RGB

    var body: some View {
        Section {
            ColourRow(title: "Brush", colour: Binding(get: { brush.color }, set: { brush = RGB($0) }))
            HStack {
                Button("Colour Every Key") { fill(brush) }
                Button("Turn Every Key Off") { fill(.black) }
                Spacer()
                if device.keys != nil {
                    Button("Go Back to the Effect") {
                        let effect = device.state.effects[.backlight] ?? .spectrum()
                        model.setEffect(effect, zones: device.product.zones, on: device)
                    }
                }
            }
        } footer: {
            Text("Click or drag over the keyboard above to colour its keys. They change on the real keyboard as you go. The keyboard can’t store them, so Serpentine puts them back when it reconnects.").foregroundStyle(.secondary)
        }
    }

    private func fill(_ c: RGB) { model.setKeys(device.blankKeys.map { $0.map { _ in c } }, on: device) }
}

/// A colour picker with a few ready-made colours beside it.
struct ColourRow: View {
    let title: String
    @Binding var colour: Color
    static let swatches: [(name: String, colour: RGB)] = [
        ("Green", .green), ("Light blue", RGB(0, 200, 255)), ("Blue", RGB(40, 80, 255)), ("Purple", RGB(170, 60, 255)),
        ("Pink", RGB(255, 40, 140)), ("Red", RGB(255, 40, 40)), ("Orange", RGB(255, 130, 0)), ("White", RGB(255, 255, 255)),
    ]

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 7) {
                ForEach(Self.swatches, id: \.name) { name, c in
                    Button { colour = c.color } label: {
                        Circle().fill(c.color).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.white, lineWidth: RGB(colour) == c ? 2 : 0))
                    }.buttonStyle(.plain).accessibilityLabel(name).help(name)
                }
                ColorPicker(title, selection: $colour, supportsOpacity: false).labelsHidden()
            }
        }
    }
}

struct LookButton: View {
    let look: Look
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: stride(from: 0.0, through: 1, by: 0.2).map(colour), startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.15)))
                    .frame(width: 84, height: 34)
                Text(look.title).font(.caption)
            }
        }.buttonStyle(.plain)
    }

    private func colour(_ x: Double) -> Color {
        let shown: RGB = switch look.effect {
        case .spectrum: EffectPreview.hue(x * 0.85)
        case .breathing(let list) where list.count > 1: x < 0.5 ? list[0] : list[1]
        default: EffectPreview.colour(look.effect, x: x, time: 0)
        }
        return EffectPreview.scaled(shown, pow(Double(look.brightness) / 100, 0.4)).color
    }
}
