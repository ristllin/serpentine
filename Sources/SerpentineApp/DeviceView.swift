import RazerKit
import SwiftUI

struct DeviceView: View {
    enum Tab: String, CaseIterable, Identifiable {
        var id: Self { self }
        case lighting = "Lighting", keys = "Key Colours", remap = "Remap Keys", buttons = "Buttons", performance = "Performance", wheel = "Wheel", sound = "Sound", about = "About" }

    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    @State var tab: Tab?
    @State private var brush = RGB(255, 40, 40)
    @State private var picked: UInt8?

    private var tabs: [Tab] { Self.tabs(device) }
    static func tabs(_ device: DeviceModel) -> [Tab] {
        let p = device.product
        return Tab.allCases.filter {
            switch $0 {
            case .lighting: !p.zones.isEmpty
            case .keys: p.grid != nil
            case .remap: p.canRemapKeys
            case .buttons: !p.buttons.isEmpty
            case .performance: p.dpiTransaction != nil || p.pollingTransaction != nil
            case .wheel: p.hasWheelSettings
            case .sound: p.isMicrophone || device.audio != nil
            case .about: true
            }
        }
    }
    private var current: Tab { tab.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs[0] }

    var body: some View {
        VStack(spacing: 0) {
            Hero(device: device, marks: current == .remap ? mark : nil, highlight: current == .buttons ? picked : nil,
                 paint: current == .keys ? paint : current == .remap ? { picked = KeyboardKey.at(row: $0, column: $1) } : nil)
            Picker("Section", selection: Binding(get: { current }, set: { tab = $0 })) {
                ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.bottom, 4)
            Form {
                if device.isAway { Section { AwayNote(product: device.product) } }
                if let message = device.message {
                    Section { Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                }
                switch current {
                case .lighting: LightingSection(device: device)
                case .keys: KeysSection(device: device, brush: $brush)
                case .remap: RemapSection(device: device, picked: picked)
                case .buttons: ButtonsSection(device: device, picked: $picked)
                case .performance: PerformanceSection(device: device)
                case .wheel: WheelSection(device: device)
                case .sound: MicrophoneSection(device: device, meter: device.meter)
                case .about: AboutSection(device: device)
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .background(Backdrop(glow: glow))
        .navigationTitle(device.product.fullName)
        .toolbar {
            if device.isLoading { ProgressView().controlSize(.small) }
            Button("Reload", systemImage: "arrow.clockwise") { device.refresh() }.help("Read the settings from the device again")
        }
    }

    private func paint(_ row: Int, _ column: Int) {
        var rows = device.keys ?? device.blankKeys
        guard rows[row][column] != brush else { return }
        rows[row][column] = brush
        model.setKeys(rows, on: device)
    }
    private func mark(_ row: Int, _ column: Int) -> RGB {
        guard let id = KeyboardKey.at(row: row, column: column) else { return .black }
        return id == picked ? RGB(255, 255, 255) : device.assignments?[Control(id)] != nil ? .green : RGB(50, 56, 60)
    }

    private var glow: Color {
        switch device.state.effects.values.first {
        case .solid(let c), .reactive(let c, _), .ripple(let c): c.color
        case .breathing(let l), .starlight(let l, _): (l.first ?? .green).color
        case .off: .clear
        default: RGB.green.color
        }
    }
}

/// Shown while a connected device doesn't answer.
struct AwayNote: View {
    let product: Product
    var body: some View {
        Label {
            if product.canBeAway {
                Text("Waiting for the \(product.family.lowercased())")
                Text("It’s asleep, switched off, out of range or using another connection. Move it or press a button to wake it. Changes you make now are sent when it’s back.")
            } else {
                Text("Waiting for an answer")
                Text("The device is connected but isn’t answering. Serpentine keeps trying. If this doesn’t go away, unplug it and plug it back in.")
            }
        } icon: { Image(systemName: product.canBeAway ? "moon.zzz" : "hourglass") }
    }
}

/// The picture of the device at the top of its screen.
struct Hero: View {
    @ObservedObject var device: DeviceModel
    var marks: ((Int, Int) -> RGB)?
    var highlight: UInt8?
    var paint: ((Int, Int) -> Void)?

    var body: some View {
        DevicePreview(device: device, keys: device.keys, marks: marks, highlight: highlight, paint: paint)
            .frame(maxWidth: 760, maxHeight: 230)
            .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 18)
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .trailing, spacing: 6) {
                    if device.device.isSimulated { badge("Demo", "theatermasks") }
                    if let b = device.state.battery {
                        badge("\(b)%", device.state.charging == true ? "battery.100percent.bolt" : b < 20 ? "battery.25percent" : "battery.75percent")
                    }
                }.padding(14)
            }
    }

    private func badge(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
            .background(.white.opacity(0.08), in: .capsule)
    }
}

struct AboutSection: View {
    @ObservedObject var device: DeviceModel
    var body: some View {
        Section {
            if device.device.isSimulated { Text("This is a demo device. Changes here don’t affect any hardware.") }
            if !device.product.hasSettings { Text("This device is recognised, but Serpentine can’t change its settings.") }
            LabeledContent("Model", value: device.product.fullName)
            LabeledContent("USB ID", value: String(format: "1532:%04X", device.product.pid))
            if let f = device.state.firmware { LabeledContent("Firmware", value: f) }
            if let on = device.state.gameMode {
                Toggle(isOn: Binding(get: { on }, set: { next in
                    device.state.gameMode = next
                    device.change("game") { try $0.setGameMode(next) }
                })) { Text("Game mode light"); Text("Only the light. Use the keyboard’s own shortcut to block the Command key.") }
            }
        }
    }
}
