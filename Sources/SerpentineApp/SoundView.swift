import RazerKit
import SwiftUI

struct MicrophoneSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    @ObservedObject var meter: LevelMeter
    @State private var isDefault = false
    @State private var rate = 0.0
    @State private var rates: [Double] = []
    @State private var headphones: Double?
    @State private var monitoring: Bool?
    @State private var monitorVolume: Double?

    var body: some View {
        Section {
            if let audio = device.audio, audio.inputChannels > 0 {
                LabeledContent("Test") {
                    HStack {
                        ProgressView(value: Double(meter.level)).tint(meter.level > 0.97 ? .red : .green).frame(width: 220)
                        Button(meter.isRunning ? "Stop" : "Start") { meter.isRunning ? meter.stop() : meter.start(audio) }
                    }
                }
                if let problem = meter.problem { Text(problem).foregroundStyle(.red) }
                Toggle("Use as this Mac’s microphone", isOn: Binding(get: { isDefault }, set: { on in
                    if on { AudioSystem.setDefaultInput(audio.id) }
                    load()
                })).disabled(isDefault)
            }
            if let level = device.state.micVolume {
                Slider(value: Binding(get: { Double(level) }, set: { v in
                    device.state.micVolume = Int(v)
                    device.change("volume", delay: 0.08) { try $0.setMic(.volume, UInt8(v)) }
                }), in: 0...100) { Text("Level") }
            }
            if let muted = device.state.micMuted {
                Toggle("Mute", isOn: Binding(get: { muted }, set: { model.setMuted($0, on: device) }))
            }
            toggle("High-pass filter", "Cuts low rumble such as desk bumps and fans.", .highPass, \.highPass)
            toggle("Limiter", "Stops loud sounds from distorting.", .limiter, \.limiter)
            if let audio = device.audio {
                if rates.count > 1, rates.contains(rate) {
                    Picker("Sample rate", selection: Binding(get: { rate }, set: { r in
                        AudioSystem.setSampleRate(audio.id, r)
                        rate = r
                    })) { ForEach(rates, id: \.self) { Text("\(($0 / 1000).formatted()) kHz").tag($0) } }
                }
                if let volume = headphones {
                    Slider(value: Binding(get: { volume }, set: { v in
                        headphones = v
                        AudioSystem.setVolume(audio.id, input: false, Float(v))
                    }), in: 0...1) { Text("Headphone volume") }
                }
                if let on = monitoring {
                    Toggle(isOn: Binding(get: { on }, set: { next in
                        AudioSystem.setMonitoring(audio.id, next)
                        monitoring = AudioSystem.monitoring(audio.id)
                    })) { Text("Hear yourself"); Text("Plays your voice through headphones plugged into the microphone.") }
                }
                if let volume = monitorVolume {
                    Slider(value: Binding(get: { volume }, set: { v in
                        monitorVolume = v
                        AudioSystem.setMonitorVolume(audio.id, Float(v))
                    }), in: 0...1) { Text("Your voice in headphones") }.disabled(monitoring == false)
                }
            } else if !device.device.isSimulated {
                Text("macOS hasn’t set this microphone up for sound yet.").foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: load)
        .onChange(of: device.audio) { meter.stop(); load() }
        .onChange(of: device.soundRevision) { load() }
        .onDisappear { meter.stop() }
    }

    @ViewBuilder private func toggle(_ title: String, _ help: String, _ setting: SeirenReport.Setting,
                                     _ path: WritableKeyPath<DeviceState, Bool?>) -> some View {
        if let on = device.state[keyPath: path] {
            Toggle(isOn: Binding(get: { on }, set: { next in
                device.state[keyPath: path] = next
                device.change(title) { try $0.setMic(setting, next ? 1 : 0) }
            })) { Text(title); Text(help) }
        }
    }

    private func load() {
        guard let audio = device.audio else { return }
        isDefault = AudioSystem.defaultInput == audio.id
        rate = AudioSystem.sampleRate(audio.id) ?? 0
        rates = AudioSystem.sampleRates(audio.id)
        headphones = audio.outputChannels > 0 ? AudioSystem.volume(audio.id, input: false).map(Double.init) : nil
        monitoring = AudioSystem.monitoring(audio.id)
        monitorVolume = AudioSystem.monitorVolume(audio.id).map(Double.init)
    }
}
