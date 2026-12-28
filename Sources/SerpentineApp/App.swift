import RazerKit
import SwiftUI

@main
struct SerpentineApp: App {
    @StateObject private var model = AppModel.shared

    init() {
        #if DEBUG
        if let folder = Snapshots.folder { DispatchQueue.main.async { Snapshots.run(folder) } }
        #endif
        // macOS reopens a colour picker left open at quit, but then it's no
        // longer connected to a colour in the app.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() } }
        }
        if AppModel.shared.settings.hidesDockIcon { DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) } }
    }

    var body: some Scene {
        Window("Serpentine", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 600)
                .preferredColorScheme(.dark)   // the previews need a dark room
        }
        .defaultSize(width: 1040, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan for Devices") { model.rescan() }.keyboardShortcut("r")
                Toggle("Show Demo Devices", isOn: $model.showDemo)
            }
        }
        Settings { SettingsView().environmentObject(model) }
        MenuBarExtra { MenuContent().environmentObject(model) } label: {
            if let mic = model.microphone { MenuIcon(mic: mic) } else { Image(systemName: "lightspectrum.horizontal").accessibilityLabel("Serpentine") }
        }
    }
}

/// These two watch the device itself, so they follow its own mute button.
private struct MenuIcon: View {
    @ObservedObject var mic: DeviceModel
    var body: some View {
        let muted = mic.state.micMuted == true
        Image(systemName: muted ? "mic.slash.fill" : "lightspectrum.horizontal").accessibilityLabel(muted ? "Serpentine, microphone muted" : "Serpentine")
    }
}
private struct MuteButton: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var mic: DeviceModel
    var body: some View {
        let muted = mic.state.micMuted == true
        Button(muted ? "Unmute Microphone" : "Mute Microphone") { model.setMuted(!muted, on: mic) }
    }
}
private struct BatteryLine: View {
    @ObservedObject var device: DeviceModel
    var body: some View {
        if let battery = device.state.battery {
            Text("\(device.product.name): \(battery)%" + (device.state.charging == true ? ", charging" : ""))
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.devices.isEmpty { Text("No Razer devices connected") }
        ForEach(model.devices) { BatteryLine(device: $0) }
        if let mic = model.microphone {
            MuteButton(mic: mic)
            Divider()
        }
        ForEach(model.devices.filter(\.product.hasEffects)) { d in
            Menu(d.product.name) {
                ForEach(Look.allCases) { look in Button(look.title) { model.apply(look, on: d) } }
                Divider()
                Button("Spectrum") { model.setEffect(.spectrum(), zones: d.product.zones, on: d) }
                Button("Wave") { model.setEffect(.wave(reversed: false), zones: d.product.zones, on: d) }
                Button("Green") { model.setEffect(.solid(.green), zones: d.product.zones, on: d) }
                Button("White") { model.setEffect(.solid(RGB(255, 255, 255)), zones: d.product.zones, on: d) }
                Button("Off") { model.setEffect(.off, zones: d.product.zones, on: d) }
            }
        }
        if !model.settings.profiles.isEmpty {
            Divider()
            ForEach(model.settings.profiles) { p in
                Toggle(p.name, isOn: Binding(get: { model.settings.activeProfile == p.id }, set: { _ in model.apply(p) }))
            }
        }
        Divider()
        Button("Open Serpentine…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var naming = false
    @State private var newName = ""
    @State private var importing = false
    @State private var importProblem = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Section("Devices") {
                    ForEach(model.devices) { DeviceRow(device: $0).tag(SidebarItem.device($0.id)) }
                }
                Section("Profiles") {
                    ForEach(model.settings.profiles) { p in
                        Label(p.name, systemImage: model.settings.activeProfile == p.id ? "checkmark.circle.fill" : "circle.dashed")
                            .tag(SidebarItem.profile(p.id))
                            .contextMenu {
                                Button("Use Profile") { model.apply(p) }
                                Button("Delete Profile", role: .destructive) { model.deleteProfile(p.id) }
                            }
                    }
                    Button("Save Current Setup…", systemImage: "plus") { naming = true }
                        .buttonStyle(.plain).foregroundStyle(.secondary).disabled(model.devices.isEmpty)
                    Button("Open Profile File…", systemImage: "square.and.arrow.down") { importing = true }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { open($0) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .alert("Save Current Setup", isPresented: $naming) {
                TextField("Profile name", text: $newName)
                Button("Save") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    model.selection = .profile(model.saveProfile(named: name.isEmpty ? "My setup" : name).id)
                    newName = ""
                }
                Button("Cancel", role: .cancel) { newName = "" }
            } message: { Text("Keeps the lighting and settings of every connected device, so you can switch back to them later.") }
            .alert("That file isn’t a Serpentine profile", isPresented: $importProblem) {}
            .safeAreaInset(edge: .bottom) {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            VStack(spacing: 0) {
                if case .device(let id) = model.selection, let d = model.devices.first(where: { $0.id == id }) {
                    DeviceView(device: d).id(id)
                } else if case .profile(let id) = model.selection, let p = model.settings.profiles.first(where: { $0.id == id }) {
                    ProfileView(profile: p).id(id)
                } else {
                    // A half-connected hub only matters while something is missing.
                    if let hub = model.brokenHubs.first { HubWarning(hub: hub) }
                    ContentUnavailableView {
                        Label("No Razer devices", systemImage: "cable.connector")
                    } description: {
                        Text("Plug in a Razer mouse, keyboard or microphone and it will appear here.")
                    } actions: {
                        Button("Show Demo Devices") { model.showDemo = true }
                    }
                }
            }
        }
    }
}

extension ContentView {
    private func open(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        guard let profile = try? Profile(file: Data(contentsOf: url)) else { importProblem = true; return }
        model.selection = .profile(model.addProfile(profile, named: profile.name))
    }
}

struct DeviceRow: View {
    @ObservedObject var device: DeviceModel
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(device.product.name)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: device.product.symbol) }
    }
    private var status: String {
        if device.device.isSimulated { return "Demo" }
        if device.isAway { return device.product.canBeAway ? "Asleep or out of range" : "Not answering" }
        if let b = device.state.battery { return "\(b)%" + (device.state.charging == true ? ", charging" : "") }
        if let muted = device.state.micMuted { return muted ? "Muted" : "On" }
        return device.product.family
    }
}

struct HubWarning: View {
    let hub: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(hub)” is only half connected").fontWeight(.semibold)
                Text("Its USB 2 side is missing, so keyboards, mice and microphones plugged into it can’t be seen. Unplug the hub from the Mac, turn the plug over and reconnect it. If this warning stays, try a different hub or cable.")
                    .foregroundStyle(.secondary)   // no fixedSize: it asks for a huge height and pushes the window's content out of view
            }
            Spacer(minLength: 0)
        }
        .font(.callout).padding(12).background(.yellow.opacity(0.12))
    }
}

extension Product {
    var symbol: String {
        switch family {
        case "Mouse": "computermouse"
        case "Keyboard", "Keypad": "keyboard"
        case "Microphone": "mic"
        case "Audio", "Earbuds": "headphones"
        case "Speaker": "hifispeaker"
        case "Laptop": "laptopcomputer"
        case "Gamepad": "gamecontroller"
        case "Camera": "web.camera"
        case "Mouse mat": "rectangle"
        default: "cable.connector"
        }
    }
}
