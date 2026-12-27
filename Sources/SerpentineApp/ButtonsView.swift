import RazerKit
import SwiftUI

/// What each mouse button does.
struct ButtonsSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    @Binding var picked: UInt8?
    @State private var shifted = false

    private var usesHypershift: Bool { device.assignments?.values.contains(.hypershift) == true }

    var body: some View {
        Section {
            Picker("Layer", selection: $shifted) {
                Text("Normal").tag(false)
                Text("With Hypershift held").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ForEach(device.device.remappable.filter { !$0.shifted }.map(\.id), id: \.self) { id in
                AssignmentRow(device: device, control: Control(id, shifted: shifted), name: MouseButton.name(id))
                    .onHover { picked = $0 ? id : picked == id ? nil : picked }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("The mouse stores these itself, so they keep working when Serpentine isn’t running.")
                if shifted, !usesHypershift { Text("To use this layer, give one button “Hold for Hypershift” on the Normal layer.").foregroundStyle(.orange) }
            }.foregroundStyle(.secondary)
        }
        ResetRow(device: device, title: "Restore Factory Buttons")
    }
}

/// What the key picked in the drawing above does.
struct RemapSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    var picked: UInt8?

    /// The keys where a Mac keyboard has Option and Command the other way round.
    private static let macLayout: [Control: Assignment] = [
        Control(127): .key(0, modifiers: 0x04), Control(60): .key(0, modifiers: 0x08), Control(62): .key(0, modifiers: 0x80),
    ]
    private var isMacLayout: Bool { Self.macLayout.allSatisfy { device.assignments?[$0.key] == $0.value } }

    var body: some View {
        Section {
            if let picked {
                AssignmentRow(device: device, control: Control(picked), name: "\(KeyboardKey.name(picked)) key")
            } else { Text("Click a key in the picture to change what it does.").foregroundStyle(.secondary) }
            Toggle(isOn: Binding(get: { isMacLayout }, set: { on in
                for (c, a) in Self.macLayout { model.assign(on ? a : nil, to: [c], on: device) }
            })) { Text("Mac layout"); Text("Swaps Option and Command, so they sit where a Mac keyboard has them.") }
        } footer: { Text("Changed keys are green. The keyboard stores them itself, so they keep working when Serpentine isn’t running.").foregroundStyle(.secondary) }
        if let changed = device.assignments, !changed.isEmpty {
            Section("Changed keys") {
                ForEach(changed.keys.sorted(), id: \.self) { c in AssignmentRow(device: device, control: c, name: "\(KeyboardKey.name(c.id)) key") }
            }
        }
        ResetRow(device: device, title: "Restore Factory Keys")
    }
}

private struct ResetRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    let title: String
    @State private var confirming = false

    var body: some View {
        Section { Button("\(title)…") { confirming = true }.disabled(device.assignments?.isEmpty != false) }
            .confirmationDialog("\(title)?", isPresented: $confirming) {
                Button("Restore", role: .destructive) { model.resetAssignments(on: device) }
            }
    }
}

struct AssignmentRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var device: DeviceModel
    let control: Control
    let name: String
    @State private var recording = false

    private var now: Assignment? { device.assignments?[control] ?? device.device.standard(control) }

    var body: some View {
        LabeledContent {
            Menu(now?.title ?? "Unknown") {
                if let standard = device.device.standard(control) {
                    Button("Factory setting (\(standard.title))") { model.assign(nil, to: [control], on: device) }
                }
                Button("Key or Shortcut…") { recording = true }
                Button(Assignment.off.title) { model.assign(.off, to: [control], on: device) }
                Divider()
                ForEach(groups, id: \.title) { group in
                    Menu(group.title) {
                        ForEach(group.items, id: \.self) { a in Button(a.title) { model.assign(a, to: [control], on: device) } }
                    }
                }
            }
            .fixedSize().disabled(device.assignments == nil)
            .popover(isPresented: $recording) {
                KeyRecorder { a in
                    recording = false
                    if let a { model.assign(a, to: [control], on: device) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name)
                if device.assignments?[control] != nil { Circle().fill(RGB.green.color).frame(width: 6, height: 6).accessibilityLabel("Changed") }
            }
        }
    }

    /// Mouse-only jobs make no sense on a keyboard.
    private var groups: [(title: String, items: [Assignment])] {
        Assignment.choices.filter { !device.product.canRemapKeys || !["Sensitivity", "Device"].contains($0.title) }
    }
}

/// Waits for a key press and turns it into something a device can store.
struct KeyRecorder: View {
    let done: (Assignment?) -> Void
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "keyboard").font(.title)
            Text("Press a key or shortcut")
            Button("Cancel") { done(nil) }
        }
        .padding(24)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard let usage = KeyNames.usage(macKeyCode: event.keyCode) else { return nil }
                let held: [(NSEvent.ModifierFlags, UInt8)] = [(.control, 1), (.shift, 2), (.option, 4), (.command, 8)]
                done(.key(usage, modifiers: held.reduce(0) { event.modifierFlags.contains($1.0) ? $0 | $1.1 : $0 }))
                return nil
            }
        }
        .onDisappear { monitor.map(NSEvent.removeMonitor) }
    }
}
