import RazerKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: $opensAtLogin).onChange(of: opensAtLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister(); problem = nil } catch {
                        problem = error.localizedDescription
                        opensAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Toggle(isOn: $model.settings.reapplyOnConnect) {
                    Text("Restore lighting when a device connects")
                    Text("Puts back the last lighting you chose here.")
                }
                Toggle(isOn: $model.settings.hidesDockIcon) {
                    Text("Only show in the menu bar")
                    Text("Hides the Dock icon. Open the window from the menu bar.")
                }.onChange(of: model.settings.hidesDockIcon) { _, hide in
                    NSApp.setActivationPolicy(hide ? .accessory : .regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                Toggle("Show demo devices", isOn: $model.showDemo)
            }
            Section("Turn lights off") {
                Toggle("When the display sleeps", isOn: $model.settings.restWithDisplay)
                Picker("When nobody’s at the Mac", selection: $model.settings.restAfter) {
                    Text("Never").tag(Int?.none)
                    ForEach([1, 5, 10, 30], id: \.self) { Text($0 == 1 ? "After 1 minute" : "After \($0) minutes").tag(Int?.some($0)) }
                }
            }
        }
        .formStyle(.grouped).frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }
}
