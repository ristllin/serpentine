import RazerKit
import SwiftUI

struct PerformanceSection: View {
    @ObservedObject var device: DeviceModel

    var body: some View {
        Section {
            if let dpi = device.state.dpi {
                LabeledContent("Sensitivity") {
                    HStack {
                        Slider(value: Binding(get: { Double(dpi) }, set: { value in
                            let next = UInt16((value / 50).rounded() * 50)
                            device.state.dpi = next
                            device.change("dpi", delay: 0.08) { try $0.setDPI(next) }
                        }), in: 100...Double(device.product.maxDPI))
                        Text("\(Int(dpi)) DPI").monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                }
            }
            if let stages = device.state.stages {
                ForEach(stages.values.indices, id: \.self) { i in
                    LabeledContent {
                        HStack {
                            TextField("DPI", value: Binding(get: { Int(stages.values[i]) }, set: { v in
                                var next = stages
                                next.values[i] = UInt16(min(max(v, 100), device.product.maxDPI))
                                apply(next)
                            }), format: .number.grouping(.never)).labelsHidden().frame(width: 80).multilineTextAlignment(.trailing)
                            Button("Remove", systemImage: "minus.circle") {
                                var values = stages.values
                                values.remove(at: i)
                                apply(DPIStages(values: values, active: stages.active > i ? stages.active - 1 : stages.active, firstID: stages.firstID))
                            }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(stages.values.count == 1)
                        }
                    } label: {
                        Button {
                            var next = stages
                            next.active = i
                            apply(next)
                        } label: {
                            Label("Stage \(i + 1)", systemImage: stages.active == i ? "largecircle.fill.circle" : "circle")
                        }.buttonStyle(.plain)
                    }
                }
                Button("Add Stage") {
                    var next = stages
                    next.values.append(stages.values.last ?? 1600)
                    apply(next)
                }.disabled(stages.values.count >= 5)
            }
            if let rate = device.state.pollingRate {
                Picker("Polling rate", selection: Binding(get: { rate }, set: { hz in
                    device.state.pollingRate = hz
                    device.change("polling") { try $0.setPollingRate(hz) }
                })) { ForEach([125, 500, 1000], id: \.self) { Text("\($0) Hz").tag($0) } }.pickerStyle(.segmented)
            }
            if let now = device.state.liftOff {
                Picker(selection: Binding(get: { now }, set: { choice in
                    device.state.liftOff = choice
                    device.change("lift-off") { try $0.setLiftOff(choice) }
                })) { ForEach(LiftOff.allCases, id: \.self) { Text($0.title).tag($0) } } label: {
                    Text("Lift-off distance"); Text("How far you can lift the mouse before the pointer stops moving.")
                }.pickerStyle(.segmented)
            }
        }
        if device.state.sleepSeconds != nil || device.state.lowPower != nil {
            Section("Battery") {
                if let seconds = device.state.sleepSeconds {
                    Stepper(value: Binding(get: { max(1, seconds / 60) }, set: { minutes in
                        device.state.sleepSeconds = minutes * 60
                        device.change("sleep", delay: 0.2) { try $0.setSleep(seconds: minutes * 60) }
                    }), in: 1...15) { LabeledContent("Sleep after", value: seconds < 120 ? "1 minute" : "\(seconds / 60) minutes") }
                }
                if let percent = device.state.lowPower {
                    Stepper(value: Binding(get: { percent }, set: { next in
                        device.state.lowPower = next
                        device.change("low power", delay: 0.2) { try $0.setLowPower(percent: next) }
                    }), in: 5...100, step: 5) { LabeledContent("Save power below", value: "\(percent)%") }
                }
            }
        }
    }

    private func apply(_ stages: DPIStages) {
        device.state.stages = stages
        device.state.dpi = stages.values[stages.active]
        device.change("stages", delay: 0.1) { try $0.setStages(stages) }
    }
}

struct WheelSection: View {
    @ObservedObject var device: DeviceModel
    var body: some View {
        Section {
            row("Free spin", "Scrolls without clicks.", .freeSpin, \.freeSpin)
            row("Acceleration", "Scrolls further the faster you spin.", .acceleration, \.wheelAcceleration)
            row("Smart-Reel", "Switches to free spin when you flick the wheel.", .smartReel, \.smartReel)
        }
    }
    private func row(_ title: String, _ help: String, _ setting: Command.Wheel, _ path: WritableKeyPath<DeviceState, Bool?>) -> some View {
        Toggle(isOn: Binding(get: { device.state[keyPath: path] ?? false }, set: { on in
            device.state[keyPath: path] = on
            device.change(title) { try $0.setWheel(setting, on) }
        })) { Text(title); Text(help) }.disabled(device.state[keyPath: path] == nil)
    }
}
