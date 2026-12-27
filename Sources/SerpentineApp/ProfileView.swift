import RazerKit
import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject var model: AppModel
    let profile: Profile
    @State private var name = ""
    @State private var choosingApp = false
    @State private var confirmingDelete = false
    @State private var exporting = false

    private var index: Int? { model.settings.profiles.firstIndex { $0.id == profile.id } }
    private var isActive: Bool { model.settings.activeProfile == profile.id }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name).onSubmit(rename)
                LabeledContent(isActive ? "In use" : "Not in use") {
                    HStack {
                        Button("Update from Devices") { model.updateProfile(profile.id) }
                            .help("Replace this profile with how your connected devices are set up now")
                        Button("Use Profile") { model.apply(profile) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            Section {
                ForEach(profile.apps, id: \.self) { id in
                    LabeledContent {
                        Button("Remove", systemImage: "minus.circle") { edit { $0.apps.removeAll { $0 == id } } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    } label: { AppLabel(bundleID: id) }
                }
                Button("Add App…") { choosingApp = true }
                    .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.application]) { result in
                        guard let id = (try? result.get()).flatMap(Bundle.init(url:))?.bundleIdentifier, !profile.apps.contains(id) else { return }
                        // An app can only switch to one profile.
                        for i in model.settings.profiles.indices { model.settings.profiles[i].apps.removeAll { $0 == id } }
                        edit { $0.apps.append(id) }
                    }
                    .fileDialogDefaultDirectory(URL(filePath: "/Applications"))
            } header: { Text("Switch automatically") } footer: {
                Text("Uses this profile while one of these apps is in front, then goes back to the one before it. Serpentine has to be running.")
                    .foregroundStyle(.secondary)
            }
            Section("What it sets") {
                ForEach(profile.devices.keys.sorted(), id: \.self) { key in
                    LabeledContent(title(key)) { Text(summary(profile.devices[key]!, key)).multilineTextAlignment(.trailing) }
                }
            }
            Section {
                HStack {
                    Button("Make a Copy") { model.selection = .profile(model.addProfile(profile, named: "\(profile.name) copy")) }
                    Button("Export…") { exporting = true }
                    Spacer()
                    Button("Delete Profile…", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).background(Backdrop(glow: RGB.green.color))
        .navigationTitle(profile.name)
        .onAppear { name = profile.name }
        .onDisappear(perform: rename)
        .fileExporter(isPresented: $exporting, document: ProfileFile(profile: profile), contentType: .json, defaultFilename: profile.name) { _ in }
        .confirmationDialog("Delete “\(profile.name)”?", isPresented: $confirmingDelete) {
            Button("Delete Profile", role: .destructive) { model.deleteProfile(profile.id) }
        } message: { Text("Your devices stay as they are now.") }
    }

    private func edit(_ change: (inout Profile) -> Void) { if let index { change(&model.settings.profiles[index]) } }
    private func rename() {
        let new = name.trimmingCharacters(in: .whitespaces)
        if !new.isEmpty, new != profile.name { edit { $0.name = new } }
    }

    private func title(_ key: String) -> String {
        let name = UInt16(key.suffix(4), radix: 16).map { Catalog.product($0).name } ?? key
        return key.hasPrefix("demo-") ? "\(name) (demo)" : name
    }
    private func summary(_ s: DeviceSettings, _ key: String) -> String {
        var parts: [String] = []
        if s.keys != nil { parts.append("Individual key colours") } else {
            parts += Set(s.effects.values.map(\.kind.title)).sorted()
        }
        if let a = s.assignments, !a.isEmpty {
            let thing = UInt16(key.suffix(4), radix: 16).map { Catalog.product($0).canRemapKeys } == true ? "key" : "button"
            parts.append(a.count == 1 ? "1 changed \(thing)" : "\(a.count) changed \(thing)s")
        }
        if let b = s.brightness.values.max() { parts.append("\(b)% brightness") }
        if let stages = s.stages { parts.append(stages.values.map(String.init).joined(separator: "/") + " DPI") }
        if let r = s.pollingRate { parts.append("\(r) Hz") }
        if let v = s.micVolume { parts.append("Level \(v)%") }
        if s.highPass == true { parts.append("High-pass filter") }
        if s.limiter == true { parts.append("Limiter") }
        return parts.joined(separator: ", ")
    }
}

struct ProfileFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var profile: Profile
    init(profile: Profile) { self.profile = profile }
    init(configuration: ReadConfiguration) throws { profile = try Profile(file: configuration.file.regularFileContents ?? Data()) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(regularFileWithContents: profile.file()) }
}

/// An app's icon and name, or its identifier if it's no longer installed.
struct AppLabel: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Label { Text(url.deletingPathExtension().lastPathComponent) } icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
            }
        } else { Text(bundleID) }
    }
}

/// The dark, softly lit background behind every screen.
struct Backdrop: View {
    var glow: Color
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.055, green: 0.065, blue: 0.075), Color(red: 0.025, green: 0.03, blue: 0.035)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [glow.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}
