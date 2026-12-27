#if DEBUG
import RazerKit
import SwiftUI

/// Development aid: `Serpentine --snapshots DIR` draws each demo device's
/// screen to a PNG and quits. It draws only its own views.
@MainActor
enum Snapshots {
    static var folder: String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--snapshots"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static func run(_ folder: String) {
        let app = AppModel(demoOnly: true)
        Task {
            // Wait for every device to answer, for up to 20 seconds.
            for _ in 0..<100 where app.devices.contains(where: \.isLoading) { try? await Task.sleep(for: .milliseconds(200)) }
            let empty = AppModel(demoOnly: true)
            empty.devices = []
            empty.brokenHubs = ["USB Hub"]
            app.saveProfile(named: "Work")
            var views: [(String, AnyView, CGSize)] = [
                ("window-empty", AnyView(ContentView().environmentObject(empty)), CGSize(width: 1040, height: 760)),
                ("settings", AnyView(SettingsView().environmentObject(app)), CGSize(width: 460, height: 460)),
                ("profile", AnyView(ProfileView(profile: app.settings.profiles[0]).environmentObject(app)), CGSize(width: 760, height: 760)),
            ]
            for d in app.devices {
                for tab in DeviceView.tabs(d) {
                    views.append(("\(String(format: "%04X", d.product.pid))-\(tab.rawValue.replacing(" ", with: "-"))",
                                  AnyView(DeviceView(device: d, tab: tab).environmentObject(app)), CGSize(width: 760, height: 900)))
                }
            }
            for (name, view, size) in views { await draw(view.preferredColorScheme(.dark), size, to: "\(folder)/\(name).png") }
            exit(0)
        }
    }

    private static func draw(_ content: some View, _ size: CGSize, to path: String) async {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: content)
        window.setContentSize(size)
        window.setFrameOrigin(CGPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(500))
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        window.orderOut(nil)
    }
}
#endif
