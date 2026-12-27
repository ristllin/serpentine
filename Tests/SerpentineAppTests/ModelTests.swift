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

    @Test func settingsFromAnOlderVersionStillOpen() throws {
        let old = #"{"lighting":{"00AA":{"brightness":{"4":40},"effects":{"4":{"spectrum":{}},"1":{"wave":{"reversed":true}}}}},"reapplyOnConnect":false}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(s.lighting["00AA"]?.effects == ["4": .spectrum(), "1": .wave(reversed: true)] && !s.reapplyOnConnect && s.profiles.isEmpty)
    }
}
