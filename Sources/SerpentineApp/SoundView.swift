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
    /// What macOS reports in decibels, and the slider position it belongs to.
    @State private var decibels: [Part: (position: Double, value: Double)] = [:]
    private enum Part { case level, headphones, monitor }
    private static let textWidth: CGFloat = 120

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
                ValueSlider(title: "Level", value: Binding(get: { Double(level) }, set: { v in
                    device.state.micVolume = Int(v.rounded())
                    device.change("volume", delay: 0.08) { try $0.setMic(.volume, UInt8(v.rounded())) }
                }), range: 0...100, text: text(.level, Double(level) / 100), width: Self.textWidth)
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
                    ValueSlider(title: "Headphone volume", value: Binding(get: { volume }, set: { v in
                        headphones = v
                        AudioSystem.setVolume(audio.id, input: false, Float(v))
                    }), range: 0...1, text: text(.headphones, volume), width: Self.textWidth)
                }
                if let on = monitoring {
                    Toggle(isOn: Binding(get: { on }, set: { next in
                        AudioSystem.setMonitoring(audio.id, next)
                        monitoring = AudioSystem.monitoring(audio.id)
                    })) { Text("Hear yourself"); Text("Plays your voice through headphones plugged into the microphone.") }
                }
                if let volume = monitorVolume {
                    ValueSlider(title: "Your voice in headphones", value: Binding(get: { volume }, set: { v in
                        monitorVolume = v
                        AudioSystem.setMonitorVolume(audio.id, Float(v))
                    }), range: 0...1, text: text(.monitor, volume), width: Self.textWidth).disabled(monitoring == false)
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

    /// Leaves the decibels out while a slider is moving, until they're read again.
    private func text(_ part: Part, _ position: Double) -> String {
        let known = decibels[part].flatMap { abs($0.position - position) < 0.0101 ? $0.value : nil }
        return ValueText.sound(position, decibels: known)
    }

    private func load() {
        guard let audio = device.audio else { return }
        isDefault = AudioSystem.defaultInput == audio.id
        rate = AudioSystem.sampleRate(audio.id) ?? 0
        rates = AudioSystem.sampleRates(audio.id)
        headphones = audio.outputChannels > 0 ? AudioSystem.volume(audio.id, input: false).map(Double.init) : nil
        monitoring = AudioSystem.monitoring(audio.id)
        monitorVolume = AudioSystem.monitorVolume(audio.id).map(Double.init)
        func note(_ part: Part, _ position: Float?, _ value: Float?) {
            decibels[part] = position.flatMap { p in value.map { (Double(p), Double($0)) } }
        }
        note(.level, AudioSystem.volume(audio.id, input: true), AudioSystem.decibels(audio.id, input: true))
        note(.headphones, AudioSystem.volume(audio.id, input: false), AudioSystem.decibels(audio.id, input: false))
        note(.monitor, AudioSystem.monitorVolume(audio.id), AudioSystem.monitorDecibels(audio.id))
    }
}
