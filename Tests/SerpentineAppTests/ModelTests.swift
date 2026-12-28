import Foundation
import Testing
@testable import RazerKit
@testable import SerpentineApp

/// Runs the app's logic on pretend devices, without touching saved settings.
@MainActor @Suite struct ModelTests {
    func loaded() async throws -> AppModel {
        let app = AppModel(demoOnly: true)
        try await until { !app.devices.contains(where: \.isLoading) }
        return app
    }
    func until(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done())
    }
    func mouse(_ app: AppModel) throws -> DeviceModel { try #require(app.devices.first { $0.product.pid == 0x00AA }) }

    @Test func switchingWithAnAppPutsEverythingBack() async throws {
        let app = try await loaded(), mouse = try mouse(app)
        let light = mouse.state.effects
        app.assign(.off, to: [Control(4)], on: mouse)
        app.setEffect(.solid(.green), zones: mouse.product.zones, on: mouse)
        let game = app.saveProfile(named: "Game")
        app.settings.profiles[0].apps = ["com.example.game"]
        app.assign(nil, to: [Control(4)], on: mouse)
        for (led, e) in light { app.setEffect(e, zones: mouse.product.zones.filter { $0.led == led }, on: mouse) }
        app.settings.activeProfile = nil

        app.frontApp("com.example.game")
        #expect(app.settings.activeProfile == game.id && app.settings.beforeSwitch != nil)
        try await until { mouse.assignments == [Control(4): .off] && mouse.device.readState().effects.values.allSatisfy { $0 == .solid(.green) } }

        app.frontApp("com.example.notes")
        #expect(app.settings.activeProfile == nil && app.settings.beforeSwitch == nil)
        try await until { mouse.assignments == [:] && mouse.device.readState().effects == light && mouse.state.effects == light }
    }

    @Test func aProfileChosenByHandStays() async throws {
        let app = try await loaded()
        app.saveProfile(named: "Game")
        let work = app.saveProfile(named: "Work")
        app.settings.profiles[0].apps = ["com.example.game"]
        app.frontApp("com.example.game")
        app.apply(work)
        app.frontApp("com.example.notes")
        #expect(app.settings.activeProfile == work.id)
    }

    @Test func quittingSendsTheLastChangeFirst() async throws {
        let app = try await loaded(), mouse = try mouse(app)
        mouse.change("sleep", delay: 60) { try $0.setSleep(seconds: 600) }
        app.finish()
        #expect(mouse.device.readState().sleepSeconds == 600)
    }

    @Test func aProfileWinsOverAnOlderChange() async throws {
        let app = try await loaded(), mouse = try mouse(app)
        let work = app.saveProfile(named: "Work")
        mouse.change("sleep", delay: 0.05) { try $0.setSleep(seconds: 600) }
        app.apply(work)
        app.finish()
        try await Task.sleep(for: .milliseconds(100))
        #expect(mouse.device.readState().sleepSeconds == 300)
    }

    struct Weak { weak var device: DeviceModel? }
    @Test func devicesAreLetGoWhenUnplugged() async throws {
        let app = try await loaded()
        app.setBrightness(40, zones: app.devices[1].product.zones, on: app.devices[1])
        let old = app.devices.map { Weak(device: $0) }
        try await Task.sleep(for: .milliseconds(200))
        app.devices = []
        app.selection = nil
        try await until { old.allSatisfy { $0.device == nil } }
    }

    @Test func aRefusedChangeShowsWhatTheDeviceHas() async throws {
        let app = try await loaded(), mouse = try mouse(app)
        app.assign(Assignment(0x03, [1]), to: [Control(4)], on: mouse)
        try await until { mouse.message != nil && mouse.assignments == [:] }
    }

    @Test func aSilentDeviceKeepsItsPlaceInAProfile() async throws {
        let app = try await loaded(), mouse = try mouse(app)
        let saved = app.saveProfile(named: "Work").devices
        mouse.state = DeviceState()   // as when a wireless mouse is asleep
        app.updateProfile(app.settings.profiles[0].id)
        #expect(app.settings.profiles[0].devices["demo-00AA"] == saved["demo-00AA"])
    }

    func receiver() throws -> (DeviceModel, SimulatedTransport) {
        DeviceModel.checkInterval = 0.05
        let t = SimulatedTransport(pid: 0x00AB)
        let usb = USBDevice(registryID: 9, pid: 0x00AB, name: "x", location: 9, hidInterfaces: [0])
        return (DeviceModel(try RazerDevice(usb: usb, transport: t)), t)
    }

    @Test func aMouseAsleepWhenItConnectsIsSetUpOnceItWakes() async throws {
        let (mouse, t) = try receiver()
        t.asleep = true
        var ready = 0
        mouse.start { ready += 1 }
        try await until { mouse.isAway && !mouse.isLoading }
        #expect(ready == 0 && mouse.message == nil)
        t.asleep = false
        try await until { !mouse.isAway && mouse.state.dpi == 1600 && mouse.assignments != nil }
        #expect(ready == 1 && !mouse.product.buttons.isEmpty && mouse.product.zones.contains { $0.led == .underglow })
    }

    @Test func changesMadeWhileAsleepAreSentOnWaking() async throws {
        let (mouse, t) = try receiver()
        mouse.start {}
        try await until { mouse.state.dpi == 1600 && mouse.assignments != nil }
        t.asleep = true
        for dpi in [UInt16(800), 2400] {
            mouse.state.dpi = dpi
            mouse.change("dpi") { try $0.setDPI(dpi) }
        }
        try await until { mouse.isAway }
        #expect(mouse.message == nil && mouse.state.dpi == 2400)
        t.asleep = false
        try await until { !mouse.isAway && mouse.device.readState().dpi == 2400 && mouse.state.dpi == 2400 }
    }

    @Test func soundIsShownInPercentAndDecibels() {
        #expect(ValueText.sound(0.2878, decibels: 9.68) == "29% · +9.7 dB")
        #expect(ValueText.sound(0.59, decibels: -17.41) == "59% · −17.4 dB")
        #expect(ValueText.sound(0.5, decibels: -0.01) == "50% · 0.0 dB")
        #expect(ValueText.sound(1, decibels: nil) == "100%")
        #expect(ValueText.reactive(3) == "1.5 s")
    }

    @Test func settingsFromAnOlderVersionStillOpen() throws {
        let old = #"{"lighting":{"00AA":{"brightness":{"4":40},"effects":{"4":{"spectrum":{}},"1":{"wave":{"reversed":true}}}}},"reapplyOnConnect":false}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(s.lighting["00AA"]?.effects == ["4": .spectrum(), "1": .wave(reversed: true)] && !s.reapplyOnConnect && s.profiles.isEmpty)
    }
}
