import Foundation
import Testing
@testable import RazerKit

@Suite struct DeviceTests {
    func make(_ pid: UInt16) throws -> (RazerDevice, SimulatedTransport) {
        let t = SimulatedTransport(pid: pid)
        let usb = USBDevice(registryID: 1, pid: pid, name: "x", location: 1, hidInterfaces: [3])
        return (try RazerDevice(usb: usb, transport: t), t)
    }

    @Test func catalogKnowsTheTargetDevices() {
        #expect(Catalog.products.count == catalogTable.split(separator: "\n").count, "every line of the table is understood")
        let keyboard = Catalog.product(0x024E)
        #expect(keyboard.name == "BlackWidow V3" && keyboard.interface == 3 && keyboard.hasGameMode)
        #expect(keyboard.zones == [Zone(led: .backlight, transaction: 0x3F, extended: true)])
        let mouse = Catalog.product(0x0099)
        #expect(mouse.name == "Basilisk V3" && mouse.maxDPI == 26000 && mouse.hasWheelSettings)
        #expect(mouse.zones.map(\.led) == [.all, .logo, .scrollWheel])
        #expect(mouse.stagesTransaction == 0xFF && mouse.pollingTransaction == 0x1F)
        #expect(Catalog.product(0x0542).isSeirenV2)
        #expect(Catalog.product(0xFFFE, usbName: "Razer New Thing").name == "New Thing")
    }

    @Test func everySettableProductHasAnInterface() {
        for p in Catalog.products.values where !p.zones.isEmpty || p.dpiTransaction != nil { #expect(p.interface != nil, "\(p.name)") }
        // Settings are put back in this order, and "all lights" changes the rest.
        for p in Catalog.products.values { #expect(p.zones.dropFirst().allSatisfy { $0.led != .all }, "\(p.name)") }
    }

    @Test func mouseRoundTrip() throws {
        let (mouse, _) = try make(0x0099)
        try mouse.setDPI(3200)
        try mouse.setPollingRate(500)
        try mouse.setWheel(.smartReel, true)
        try mouse.setStages(DPIStages(values: [400, 1200], active: 1, firstID: 1))
        try mouse.setBrightness(percent: 40, on: [mouse.product.zones[1]])
        let s = mouse.readState()
        #expect(s.dpi == 3200 && s.pollingRate == 500 && s.smartReel == true)
        #expect(s.stages == DPIStages(values: [400, 1200], active: 1, firstID: 1))
        #expect(s.brightness[.logo] == 40 && s.brightness[.scrollWheel] == 100 && s.firmware == "2.00")
    }

    @Test func dpiStaysInRange() throws {
        let (mouse, _) = try make(0x0099)
        try mouse.setDPI(60000)
        #expect(mouse.readState().dpi == 26000)
        #expect(throws: RazerError.unsupported) { try mouse.setStages(DPIStages(values: [50], active: 0)) }
    }

    @Test func microphoneRoundTrip() throws {
        let (mic, _) = try make(0x0542)
        try mic.setMic(.volume, 200)
        try mic.setMic(.mute, 1)
        try mic.setMic(.highPass, 1)
        let s = mic.readState()
        #expect(s.micVolume == 100 && s.micMuted == true && s.highPass == true && s.limiter == false)
        #expect(throws: RazerError.unsupported) { try mic.setDPI(800) }
    }

    /// A real V2 Pro stalls the level and mute requests.
    @Test func microphoneKeepsWorkingWhenItRefusesSettings() throws {
        let (mic, t) = try make(0x0542)
        t.micSettings = [3, 4]
        try mic.setMic(.limiter, 1)
        let s = mic.readState()
        #expect(s.limiter == true && s.highPass == false && s.micVolume == nil && s.micMuted == nil)
        #expect(throws: RazerError.unsupported) { try mic.setMic(.mute, 1) }
    }

    @Test func microphoneAsksAgainWhenAnotherProgramInterferes() throws {
        let (mic, t) = try make(0x0542)
        try mic.setMic(.highPass, 1)
        t.replacedMicReplies = 3
        #expect(mic.readState().highPass == true)
        t.replacedMicReplies = 100
        #expect(throws: RazerError.noReply) { try mic.setMic(.limiter, 1) }
    }

    @Test func keyGridSendsEveryRowThenShowsIt() throws {
        let (keyboard, t) = try make(0x024E)
        try keyboard.showKeys(Array(repeating: Array(repeating: .green, count: 22), count: 6))
        #expect(t.log.count == 7)
        #expect(t.log.prefix(6).map { $0[10] } == [0, 1, 2, 3, 4, 5])
        #expect(Array(t.log[6][6..<11]) == [0x0F, 0x02, 0, 0, 0x08])
        #expect(throws: RazerError.unsupported) { try keyboard.showKeys([[.green]]) }
    }

    @Test func effectsReadBackAsTheyWereSet() throws {
        let (keyboard, _) = try make(0x024E)
        #expect(keyboard.readState().effects == [.backlight: .spectrum()])
        let red = RGB(255, 0, 0), blue = RGB(0, 0, 255)
        for e: Effect in [.off, .solid(red), .wave(reversed: false), .wave(reversed: true), .breathing([]), .breathing([red]),
                          .breathing([red, blue]), .reactive(blue, speed: 3), .starlight([], speed: 1), .starlight([red, blue], speed: 2)] {
            try keyboard.set(e, on: keyboard.product.zones)
            #expect(keyboard.readState().effects[.backlight] == e)
        }
    }

    @Test func oneRefusedZoneDoesNotStopTheRest() throws {
        let (mouse, t) = try make(0x0099)
        t.refusesLED = .all
        try mouse.setBrightness(percent: 20, on: mouse.product.zones)
        let s = mouse.readState()
        #expect(s.brightness[.logo] == 20 && s.brightness[.scrollWheel] == 20 && s.brightness[.all] == nil)
        #expect(throws: RazerError.unsupported) { try mouse.set(.off, on: [mouse.product.zones[0]]) }
        t.unplugged = true
        #expect(throws: RazerError.disconnected) { try mouse.set(.off, on: mouse.product.zones) }
    }

    @Test func handlesBusyBadAndMissingReplies() throws {
        let (mouse, t) = try make(0x0099)
        t.busyReplies = 3
        try mouse.setDPI(800)
        t.corrupt = true
        #expect(throws: RazerError.noReply) { try mouse.setDPI(900) }
        t.corrupt = false
        t.refuses = [0x0F]
        #expect(throws: RazerError.unsupported) { try mouse.set(.spectrum(), on: mouse.product.zones) }
        t.unplugged = true
        #expect(throws: RazerError.disconnected) { try mouse.setDPI(800) }
        #expect(mouse.readState() == DeviceState())
    }
}

@Test func audioModelsMatchOnlyRazer() {
    #expect(AudioSystem.razerPID(model: "Razer Seiren V2 Pro:1532:0542") == 0x0542)
    #expect(AudioSystem.razerPID(model: "Other Mic:046D:0542") == nil)
    #expect(AudioSystem.razerPID(model: "AppleUSB") == nil)
}

@Suite struct ProfileTests {
    func device(_ pid: UInt16) -> RazerDevice { SimulatedTransport.device(pid: pid, id: UInt64(pid)).learned() }

    @Test func aProfilePutsEverythingBack() throws {
        let mouse = device(0x00AA), zones = mouse.product.zones
        try mouse.set(.wave(reversed: true), on: zones)
        try mouse.setBrightness(percent: 40, on: zones)
        try mouse.setStages(DPIStages(values: [400, 1200], active: 1, firstID: 1))
        try mouse.setPollingRate(500)
        try mouse.setWheel(.smartReel, true)
        let before = mouse.readState()
        let saved = try JSONDecoder().decode(DeviceSettings.self, from: JSONEncoder().encode(DeviceSettings(before)))
        try mouse.set(.off, on: zones)
        try mouse.setBrightness(percent: 90, on: zones)
        try mouse.setStages(DPIStages(values: [9000], active: 0, firstID: 1))
        try mouse.setPollingRate(1000)
        try mouse.setWheel(.smartReel, false)
        #expect(mouse.readState() != before)
        try mouse.apply(saved)
        #expect(mouse.readState() == before)
    }

    @Test func aRefusedSettingDoesNotStopTheRest() throws {
        let t = SimulatedTransport(pid: 0x00AA)
        let mouse = try RazerDevice(usb: USBDevice(registryID: 1, pid: 0x00AA, name: "x", location: 1, hidInterfaces: [3]), transport: t)
        t.refuses = [0x0F]
        var s = DeviceSettings()
        s.effects = ["4": .off]
        s.pollingRate = 125
        #expect(throws: RazerError.unsupported) { try mouse.apply(s) }
        #expect(mouse.readState().pollingRate == 125)
    }

    @Test func settingsForAnotherDeviceAreIgnored() throws {
        let keyboard = device(0x024E), before = keyboard.readState()
        var s = DeviceSettings()
        (s.stages, s.pollingRate, s.smartReel, s.micVolume) = (DPIStages(values: [800], active: 0), 125, true, 3)
        try keyboard.apply(s)
        #expect(keyboard.readState() == before)
    }

    @Test func aProfileFileCannotSendNonsense() throws {
        let mouse = device(0x00AA), before = mouse.readState()
        let text = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"x","apps":["com.example"],"devices":{"00AA":{"effects":{},"brightness":{},"stages":{"values":[1,2,3,4,5,6,7],"active":300,"firstID":250},"assignments":{"14":{"function":200,"data":[1,2,3,4,5,6,7,8,9]},"1":{"function":0,"data":[]},"zz":{"function":0,"data":[]}}}}}"#
        let profile = try Profile(file: Data(text.utf8))
        #expect(profile.apps.isEmpty)
        #expect(throws: RazerError.unsupported) { try mouse.apply(profile.devices["00AA"]!) }
        #expect(mouse.readState() == before)
        #expect(try mouse.readAssignments().isEmpty)
        #expect(throws: (any Error).self) { try Profile(file: Data("{}".utf8)) }
    }

    @Test func onlySensibleJobsReachADevice() throws {
        let mouse = device(0x00AA), keyboard = device(0x024E)
        let refused = [Assignment(0x06, [5, 0, 0, 0, 0]), Assignment(0x06, [5, 0xFF, 0xFF, 0xFF, 0xFF]), Assignment(0x03, [0, 1, 1]), Assignment(0x01, [77]), Assignment(0x02, [0])]
        for a in refused { #expect(throws: RazerError.unsupported) { try mouse.assign(a, to: Control(15)) } }
        #expect(throws: RazerError.unsupported) { try keyboard.assign(.nextStage, to: Control(30)) }
        for a in Assignment.choices.flatMap(\.items) + [.off] { #expect(a.isSafe(for: mouse.product), "\(a.title)") }
        for id in mouse.product.buttons { #expect(mouse.standard(Control(id))!.isSafe(for: mouse.product)) }
        for id in KeyboardKey.all { #expect(keyboard.standard(Control(id))!.isSafe(for: keyboard.product)) }
    }

    @Test func olderModelsAreOfferedOnlyWhatTheyTake() throws {
        // A Naga Epic Chroma's lights need a command Serpentine doesn't know.
        let naga = Catalog.product(0x003E), blackWidow = Catalog.product(0x0203)
        #expect(!naga.hasEffects && naga.effects(for: naga.zones).isEmpty)
        #expect(throws: RazerError.unsupported) { try device(0x003E).set(.off, on: naga.zones) }
        #expect(blackWidow.effects(for: blackWidow.zones) == [.off, .solid, .spectrum, .wave, .breathing, .reactive])
    }

    @Test func puttingSettingsBackWritesOnlyWhatDiffers() throws {
        let t = SimulatedTransport(pid: 0x00AA)
        let usb = USBDevice(registryID: 1, pid: 0x00AA, name: "x", location: 1, hidInterfaces: [3])
        let mouse = try RazerDevice(usb: usb, transport: t).learned()
        let now = DeviceSettings(mouse.readState(), assignments: try mouse.readAssignments())
        let earlier = t.log.count
        try mouse.apply(now)
        #expect(t.log.count > earlier)
        for sent in t.log[earlier...] {
            let asks = sent[7] & 0x80 != 0
            let showsWithoutStoring = sent[6] == 0x0F && sent[7] == 0x02 && sent[8] == 0
            #expect(asks || showsWithoutStoring)
        }
    }

    @Test func oneLightKeepsItsOwnEffectNextToAllLights() throws {
        let mouse = device(0x00AA)
        var s = DeviceSettings()
        s.effects = ["0": .breathing([.green]), "1": .reactive(.green, speed: 2)]
        for _ in 1...2 {
            try mouse.apply(s)
            #expect(mouse.readState().effects == [.logo: .breathing([.green]), .underglow: .breathing([.green]), .scrollWheel: .reactive(.green, speed: 2)])
        }
    }

    @Test func unlistedLightsAreReachedThroughAllLights() throws {
        // Without asking the mouse about its lights, its underglow isn't known.
        let usb = USBDevice(registryID: 1, pid: 0x00AA, name: "x", location: 1, hidInterfaces: [3])
        let t = SimulatedTransport(pid: 0x00AA)
        let mouse = try RazerDevice(usb: usb, transport: t)
        var s = DeviceSettings()
        s.effects = ["0": .breathing([.green]), "1": .reactive(.green, speed: 2)]
        for _ in 1...2 {
            try mouse.apply(s)
            #expect(mouse.learned().readState().effects == [.logo: .breathing([.green]), .underglow: .breathing([.green]), .scrollWheel: .reactive(.green, speed: 2)])
        }
    }

    @Test func buttonsWithoutAKnownFactoryJobAreLeftAlone() {
        var other = Catalog.products[0x00AA]!
        other.model = 0x0084
        other.buttons = [1, 2, 4, 14, 96]
        let mouse = RazerDevice(device(0x00AA), product: other)
        #expect(mouse.remappable == [Control(2), Control(2, shifted: true), Control(4), Control(4, shifted: true)])
    }

    @Test func oneRefusedButtonDoesNotStopTheRest() throws {
        let mouse = device(0x00AA)
        try mouse.assign(.off, to: Control(15))
        #expect(throws: RazerError.unsupported) { try mouse.apply(assignments: [Control(4): Assignment(0x03, [1]), Control(5): .hypershift]) }
        #expect(try mouse.readAssignments() == [Control(5): .hypershift])
    }

    @Test func keyColoursOfTheWrongShapeAreIgnored() throws {
        let keyboard = device(0x024E)
        var s = DeviceSettings()
        s.effects = ["5": .solid(.green)]
        for rows in [[], [[RGB.black]], Array(repeating: [RGB.black], count: 6)] {
            s.keys = rows
            #expect(!keyboard.product.fits(rows))
            try keyboard.apply(s)
            #expect(keyboard.readState().effects == [.backlight: .solid(.green)])
        }
    }

    @Test func aSharedProfileLeavesOutYourApps() throws {
        var p = Profile(name: "Mine")
        p.apps = ["com.example.game"]
        #expect(!String(decoding: try p.file(), as: UTF8.self).contains("example"))
    }

    /// Every model with a cable and a receiver, not only the one tested here.
    @Test func everyReceiverCopesWithASleepingDevice() throws {
        let receivers = Catalog.products.values.filter { $0.variant == "Receiver" && $0.hasSettings }
        #expect(receivers.count > 30 && receivers.allSatisfy(\.canBeAway))
        for p in receivers {
            let t = SimulatedTransport(pid: p.pid)
            let device = try RazerDevice(usb: USBDevice(registryID: 1, pid: p.pid, name: "x", location: 1, hidInterfaces: [0]), transport: t)
            t.asleep = true
            #expect(!device.answers(), "\(p.name)")
            t.asleep = false
            #expect(device.answers() && device.learned().readState() != DeviceState(), "\(p.name)")
        }
    }

    @Test func aRefusalStillCountsAsAnAnswer() throws {
        let t = SimulatedTransport(pid: 0x00AB)
        let mouse = try RazerDevice(usb: USBDevice(registryID: 1, pid: 0x00AB, name: "x", location: 1, hidInterfaces: [0]), transport: t)
        t.refuses = [0x00]
        #expect(mouse.answers())
    }

    @Test func cableAndReceiverShareAModel() {
        #expect(Catalog.product(0x00AA).model == Catalog.product(0x00AB).model)
        #expect(Set(Look.allCases.map(\.title)).count == Look.allCases.count)
    }
}

@Suite struct CapabilityTests {
    func make(_ pid: UInt16, actingAs: UInt16? = nil) throws -> (RazerDevice, SimulatedTransport) {
        let t = SimulatedTransport(pid: pid, actingAs: actingAs)
        return (try RazerDevice(usb: USBDevice(registryID: 1, pid: pid, name: "Razer New Thing", location: 1, hidInterfaces: [0, 3]), transport: t), t)
    }

    @Test func devicesDescribeTheirLights() throws {
        let mouse = try make(0x00AA).0.learned()
        #expect(mouse.product.zones.map(\.led) == [.all, .logo, .scrollWheel, .underglow])
        #expect(mouse.product.lights[.underglow]?.columns == 11)
        #expect(mouse.product.effects(for: mouse.product.zones) == [.off, .solid, .spectrum, .wave, .breathing, .reactive])
        let keyboard = try make(0x024E).0.learned()
        #expect(keyboard.product.grid?.columns == 22 && keyboard.product.effects(for: keyboard.product.zones) == Effect.Kind.allCases)
    }

    @Test func anUnknownMouseIsWorkedOut() throws {
        let (raw, t) = try make(0xFFF0, actingAs: 0x00AA)
        #expect(raw.product.family == "Unknown" && !raw.product.hasSettings)
        let mouse = raw.learned()
        #expect(mouse.product.family == "Mouse" && mouse.product.zones.map(\.led) == [.scrollWheel, .logo, .underglow])
        #expect(mouse.product.batteryTransaction != nil && mouse.product.hasWheelSettings)
        // Only questions may be sent while finding out.
        #expect(t.log.allSatisfy { RazerPacket(bytes: $0)!.command & 0x80 != 0 })
        try mouse.setDPI(1200)
        #expect(mouse.readState().dpi == 1200)
    }

    @Test func aDeviceThatRefusesIsLeftAlone() throws {
        let (raw, t) = try make(0xFFF0, actingAs: 0x00AA)
        t.refuses = [0x00, 0x02, 0x04, 0x07, 0x0B, 0x0F]
        #expect(raw.learned().product.hasSettings == false)
    }

    @Test func buttonsChangeAndGoBack() throws {
        let mouse = try make(0x00AA).0.learned()
        #expect(try mouse.readAssignments().isEmpty)
        try mouse.assign(.media(0xE2), to: Control(14))
        try mouse.assign(.key(0x06, modifiers: 8), to: Control(4, shifted: true))
        #expect(try mouse.readAssignments() == [Control(14): .media(0xE2), Control(4, shifted: true): .key(0x06, modifiers: 8)])
        try mouse.assign(nil, to: Control(14))
        #expect(try mouse.readAssignments().count == 1)
        try mouse.apply(assignments: [Control(5): .off])
        #expect(try mouse.readAssignments() == [Control(5): .off])
        #expect(throws: RazerError.unsupported) { try mouse.assign(.off, to: Control(MouseButton.left)) }
    }

    @Test func keysChangeAndGoBack() throws {
        let keyboard = try make(0x024E).0.learned()
        try keyboard.assign(.key(0x29), to: Control(30))
        #expect(try keyboard.readAssignments() == [Control(30): .key(0x29)])
        try keyboard.apply(assignments: [:])
        #expect(try keyboard.readAssignments().isEmpty)
        #expect(throws: RazerError.unsupported) { try keyboard.assign(.off, to: Control(59)) }   // Fn
    }

    @Test func mouseExtrasRoundTrip() throws {
        let (raw, t) = try make(0x00AA)
        let mouse = raw.learned()
        #expect(mouse.readState().liftOff == .standard && mouse.readState().sleepSeconds == 300 && mouse.readState().lowPower == 30)
        for choice in LiftOff.allCases.reversed() { try mouse.setLiftOff(choice); #expect(mouse.readState().liftOff == choice) }
        try mouse.setSleep(seconds: 5000)
        try mouse.setLowPower(percent: 15)
        #expect(mouse.readState().sleepSeconds == 900 && mouse.readState().lowPower == 15)
        // The levels the app offers read back as they were set, and Razer's own value survives.
        for percent in stride(from: 5, through: 100, by: 5) { try mouse.setLowPower(percent: percent); #expect(mouse.readState().lowPower == percent) }
        try mouse.setLowPower(percent: 30)
        #expect(t.log.last { $0[6] == 0x07 && $0[7] == 0x01 }?[8] == 0x4C)
    }

    @Test func restingLightsKeepsWhatIsStored() throws {
        let (raw, t) = try make(0x024E)
        let keyboard = raw.learned()
        try keyboard.set(.solid(.green), on: keyboard.product.zones)
        let before = keyboard.readState()
        keyboard.rest()
        #expect(t.showing[5] == 0 && keyboard.readState() == before)
        keyboard.wake(keys: nil)
        #expect(t.showing[5] == 1)
    }

    @Test func namesReadWell() {
        #expect(Assignment.key(0x06, modifiers: 8).title == "Copy ⌘C")
        #expect(Assignment.sensitivityClutch(800).title == "Hold for 800 DPI")
        #expect(KeyboardKey.name(44) == "Left Shift" && KeyboardKey.name(31) == "A" && KeyboardKey.at(row: 3, column: 2) == 31)
        #expect(KeyNames.usage(macKeyCode: 0) == 0x04 && KeyNames.usage(macKeyCode: 53) == 0x29 && KeyNames.usage(macKeyCode: 126) == 0x52 && KeyNames.usage(macKeyCode: 122) == 0x3A)
        #expect(Assignment.choices.flatMap(\.items).allSatisfy { $0.title != "Built-in function" })
    }
}
