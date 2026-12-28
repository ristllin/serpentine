import CoreAudio
import Foundation

/// Everything the app shows about a device's current settings.
public struct DeviceState: Equatable, Sendable {
    public var firmware: String?
    public var brightness: [LED: Int] = [:]   // percent
    public var effects: [LED: Effect] = [:]
    public var dpi: UInt16?
    public var stages: DPIStages?
    public var pollingRate: Int?
    public var freeSpin: Bool?
    public var wheelAcceleration: Bool?
    public var smartReel: Bool?
    public var liftOff: LiftOff?
    /// How long a wireless mouse waits before it sleeps.
    public var sleepSeconds: Int?
    /// Battery percentage at which it starts saving power.
    public var lowPower: Int?
    public var gameMode: Bool?
    public var battery: Int?
    public var charging: Bool?
    public var micVolume: Int?
    public var micMuted: Bool?
    public var highPass: Bool?
    public var limiter: Bool?
    public init() {}
}

/// One connected device. Calls block while the device answers, so use them
/// from a background queue; each device handles one request at a time.
public final class RazerDevice: @unchecked Sendable {
    public let usb: USBDevice
    public let product: Product
    public let isSimulated: Bool
    private let transport: ReportTransport
    private let lock: NSRecursiveLock

    public init(usb: USBDevice, transport: ReportTransport? = nil) throws {
        self.usb = usb
        product = Catalog.product(usb.pid, usbName: usb.name)
        isSimulated = transport is SimulatedTransport
        lock = NSRecursiveLock()
        self.transport = try transport ?? USBTransport(registryID: usb.registryID)
    }

    init(_ other: RazerDevice, product: Product) {
        (usb, transport, isSimulated, lock) = (other.usb, other.transport, other.isSimulated, other.lock)
        self.product = product
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    @discardableResult
    func send(_ packet: RazerPacket, _ transaction: UInt8) throws -> RazerPacket {
        guard let interface = product.interface else { throw RazerError.unsupported }
        return try locked { try PacketChannel(transport: transport, interface: interface).exchange(packet, transaction: transaction) }
    }

    private func seiren() throws -> SeirenChannel {
        guard product.isSeirenV2, let interface = usb.hidInterfaces.first else { throw RazerError.unsupported }
        return SeirenChannel(transport: transport, interface: interface)
    }

    /// False if nothing comes back. A receiver stays connected while its mouse
    /// or keyboard sleeps, so being listed by macOS doesn't mean it can answer.
    public func answers() -> Bool {
        guard product.interface != nil, product.hasSettings, !product.isSeirenV2 else { return true }
        do { try send(Command.firmware, product.baseTransaction) } catch { return error as? RazerError != .noReply }
        return true
    }

    // MARK: Finding out what it can do

    /// Asks the device which lights, effects and buttons it has. For one that
    /// isn't in the table, it also works out how to talk to it. Only questions
    /// are sent, never settings, so a device that doesn't understand them just
    /// refuses. Returns a device that knows the answers.
    public func learned() -> RazerDevice {
        locked {
            var p = product
            if p.interface == nil {
                guard p.family == "Unknown", let found = findAddress() else { return self }
                p = found
            }
            guard !p.isMicrophone else { return self }
            let device = RazerDevice(self, product: p)
            device.askAboutLights(&p)
            if let tx = p.dpiTransaction {
                if let r = try? device.send(Command.getButtons, tx) {
                    p.buttons = r.arguments.dropFirst().prefix(Int(min(r.arguments[0], 40))).filter { $0 != 0 }
                }
                // Only the simple modes; a mat calibration is left alone.
                if let r = try? device.send(Command.getLiftOff, tx) { p.hasLiftOff = r.arguments[2] == 1 }
            }
            return RazerDevice(self, product: p)
        }
    }

    private func findAddress() -> Product? {
        for interface in usb.hidInterfaces.prefix(4) {
            for tx in [UInt8(0x1F), 0x3F, 0xFF] {
                let channel = PacketChannel(transport: transport, interface: interface)
                func answers(_ packet: RazerPacket) -> RazerPacket? { try? channel.exchange(packet, transaction: tx) }
                guard answers(Command.firmware) != nil else { continue }
                var p = product
                p.interface = interface
                p.zones = [Zone(led: .all, transaction: tx, extended: true)]   // replaced by the device's own list
                if answers(Command.getDPI) != nil {
                    p.family = "Mouse"
                    p.dpiTransaction = tx
                    let stages = answers(Command.getStages).flatMap(DPIStages.init(reply:))
                    if stages != nil { p.stagesTransaction = tx }
                    // Its real limit is unknown, so stay with what it uses itself.
                    p.maxDPI = min(50_000, max(6400, Int(stages?.values.max() ?? 0)))
                    p.hasWheelSettings = answers(Command.getWheel(.smartReel)) != nil
                }
                if let r = answers(Command.getPolling), [1, 2, 8].contains(r.arguments[0]) { p.pollingTransaction = tx }
                if let r = answers(Command.battery), r.arguments[1] > 0 { p.batteryTransaction = tx }
                return p
            }
        }
        return nil
    }

    private func askAboutLights(_ p: inout Product) {
        guard let first = p.zones.first(where: \.extended) else { return }
        // A device missing from the table has only a placeholder light so far.
        let isNew = Catalog.products[p.pid] == nil
        defer { if isNew { p.zones.removeAll { $0.led == .all } } }
        guard let r = try? send(Command.getLights, first.transaction) else { return }
        // Five bytes for each light: number, two we don't use, rows, columns.
        for i in stride(from: 0, to: 75, by: 5) {
            let a = r.arguments[i..<(i + 5)].map { $0 }
            guard a[3] > 0, a[4] > 0, let led = LED(rawValue: a[0]) else { break }
            guard let e = try? send(Command.getSupportedEffects(led: a[0]), first.transaction), e.arguments[0] == a[0] else { continue }
            var effects = Set(e.arguments[1..<20].compactMap(Effect.Kind.init(code:)))
            // The Basilisk V3 Pro runs a wave although it doesn't list it.
            if p.model == 0x00AA { effects.insert(.wave) }
            p.lights[led] = Light(rows: Int(a[3]), columns: Int(a[4]), effects: effects)
            if !p.zones.contains(where: { $0.led == led }) { p.zones.append(Zone(led: led, transaction: first.transaction, extended: true)) }
        }
        if isNew, p.family == "Unknown", p.lights.values.contains(where: { $0.rows > 1 }) { p.family = "Keyboard" }
    }

    // MARK: Reading

    /// Reads every setting the device supports. Settings it won't report stay nil.
    public func readState() -> DeviceState {
        let sound = sound
        let volume = sound.flatMap { AudioSystem.volume($0, input: true) }.map { Int(($0 * 100).rounded()) }
        let muted = sound.flatMap { AudioSystem.muted($0, input: true) }
        return readDevice(micVolume: volume, micMuted: muted)
    }

    /// The device's microphone as macOS sees it.
    private var sound: AudioDeviceID? {
        isSimulated ? nil : AudioSystem.endpoints().first { $0.pid == usb.pid && $0.inputChannels > 0 }?.id
    }

    private func readDevice(micVolume: Int?, micMuted: Bool?) -> DeviceState {
        locked {
            var s = DeviceState()
            if product.isSeirenV2, let mic = try? seiren() {
                s.micVolume = micVolume ?? (try? mic.read(.volume)).map(Int.init)
                s.micMuted = micMuted ?? (try? mic.read(.mute)).map { $0 == 1 }
                s.highPass = (try? mic.read(.highPass)).map { $0 == 1 }
                s.limiter = (try? mic.read(.limiter)).map { $0 == 1 }
                return s
            }
            guard product.hasSettings else { return s }
            if let r = try? send(Command.firmware, product.baseTransaction) {
                s.firmware = "\(r.arguments[0]).\(String(format: "%02d", r.arguments[1]))"
            }
            for zone in product.zones {
                if let r = try? send(Command.getBrightness(led: zone.led, extended: zone.extended), zone.transaction) {
                    s.brightness[zone.led] = Int((Double(r.arguments[2]) / 2.55).rounded())
                }
                s.effects[zone.led] = storedEffect(zone)
            }
            if let tx = product.dpiTransaction, let r = try? send(Command.getDPI, tx) {
                s.dpi = UInt16(r.arguments[1]) << 8 | UInt16(r.arguments[2])
            }
            if let tx = product.stagesTransaction, let r = try? send(Command.getStages, tx) {
                s.stages = DPIStages(reply: r)
            }
            if let tx = product.pollingTransaction, let r = try? send(Command.getPolling, tx), r.arguments[0] > 0 {
                s.pollingRate = 1000 / Int(r.arguments[0])
            }
            if product.hasWheelSettings, let tx = product.dpiTransaction {
                func flag(_ w: Command.Wheel) -> Bool? { (try? send(Command.getWheel(w), tx)).map { $0.arguments[1] == 1 } }
                s.freeSpin = flag(.freeSpin)
                s.wheelAcceleration = flag(.acceleration)
                s.smartReel = flag(.smartReel)
            }
            if product.hasLiftOff, let tx = product.dpiTransaction, let on = try? send(Command.getTracking, tx),
               let r = try? send(Command.getLiftOff, tx), r.arguments[2] == 1 {
                s.liftOff = on.arguments[2] == 0 ? .standard : [.low, .medium, .high][Int(min(r.arguments[3], 2))]
            }
            if let tx = product.sleepTransaction, let r = try? send(Command.getSleep, tx) {
                s.sleepSeconds = Int(r.arguments[0]) << 8 | Int(r.arguments[1])
            }
            if let tx = product.lowPowerTransaction, let r = try? send(Command.getLowPower, tx) {
                s.lowPower = Int((Double(r.arguments[0]) / 2.55).rounded())
            }
            if product.hasGameMode { s.gameMode = (try? send(Command.getGameMode, 0xFF)).map { $0.arguments[2] == 1 } }
            if let tx = product.batteryTransaction {
                s.battery = (try? send(Command.battery, tx)).map { Int((Double($0.arguments[1]) / 2.55).rounded()) }
                s.charging = (try? send(Command.charging, tx)).map { $0.arguments[1] == 1 }
            }
            return s
        }
    }

    // MARK: Lighting

    public func set(_ effect: Effect, on zones: [Zone]) throws {
        try eachZone(zones) {
            guard product.takesEffects($0) else { throw RazerError.unsupported }
            try send(Command.effect(effect, led: $0.led, extended: $0.extended), $0.transaction)
        }
    }
    public func setBrightness(percent: Int, on zones: [Zone]) throws {
        let raw = UInt8((Double(min(max(percent, 0), 100)) * 2.55).rounded())
        try eachZone(zones) { try send(Command.setBrightness(raw, led: $0.led, extended: $0.extended), $0.transaction) }
    }
    /// Models differ in which zones they accept, so one refusal doesn't stop
    /// the others. Fails only if no zone changed, or the device went away.
    private func eachZone(_ zones: [Zone], _ body: (Zone) throws -> Void) throws {
        var changed = false, refusal: RazerError = .unsupported
        for zone in zones {
            do { try body(zone); changed = true } catch let error as RazerError where error == .unsupported || error == .rejected {
                refusal = error
            }
        }
        if !changed { throw refusal }
    }
    /// Shows one colour per key. `rows` must match the product's grid.
    public func showKeys(_ rows: [[RGB]]) throws {
        guard product.fits(rows), let light = product.zones.first(where: { $0.led == .backlight && $0.extended }) else { throw RazerError.unsupported }
        try locked {
            for (i, row) in rows.enumerated() { try send(Command.frameRow(UInt8(i), from: 0, row), light.transaction) }
            try send(Command.showFrame, light.transaction)
        }
    }

    /// Turns the lights off until `wake`, without changing what's stored.
    /// A light whose stored effect can't be read stays on, because it couldn't
    /// be put back.
    public func rest() { showForNow { _ in .off } }
    public func wake(keys: [[RGB]]?) {
        if let keys { try? showKeys(keys) } else { showForNow { $0 } }
    }
    private func showForNow(_ change: (Effect) -> Effect) {
        for z in product.zones where z.extended && z.led != .all {
            guard let stored = storedEffect(z) else { continue }
            _ = try? send(Command.effect(change(stored), led: z.led, extended: true, temporary: true), z.transaction)
        }
    }
    private func storedEffect(_ z: Zone) -> Effect? {
        guard z.extended, let r = try? send(Command.getEffect(led: z.led), z.transaction), r.arguments[1] == z.led.rawValue else { return nil }
        return Effect(reply: r)
    }

    // MARK: Buttons and keys

    /// Only buttons whose factory job is known, so that it can be put back.
    public var remappable: [Control] {
        if product.canRemapKeys { return KeyboardKey.all.map { Control($0) } }
        return product.buttons.map { Control($0) }.filter { $0.id != MouseButton.left && standard($0) != nil }
            .flatMap { [$0, Control($0.id, shifted: true)] }
    }
    public func standard(_ c: Control) -> Assignment? {
        product.canRemapKeys ? KeyboardKey.standard(c.id) : MouseButton.standard(c.id, model: product.model)
    }

    /// Every button or key that isn't doing its factory job.
    public func readAssignments() throws -> [Control: Assignment] {
        try locked {
            var out: [Control: Assignment] = [:]
            for c in remappable {
                let now = try assignment(c)
                if now != standard(c) { out[c] = now }
            }
            return out
        }
    }
    private func assignment(_ c: Control, slot: UInt8 = Command.store) throws -> Assignment {
        let r = try send(Command.getAssignment(c, slot: slot, keyboard: product.canRemapKeys), buttonTransaction)
        guard r.arguments[1] == c.id else { throw RazerError.mismatch("button") }
        return Assignment(r.arguments[3], Array(r.arguments[5..<(5 + Int(min(r.arguments[4], 5)))]))
    }
    private var buttonTransaction: UInt8 { product.dpiTransaction ?? 0x1F }

    /// Gives a button or key a job; nil puts its factory one back.
    public func assign(_ new: Assignment?, to c: Control) throws {
        guard remappable.contains(c), let a = new ?? standard(c), a.isSafe(for: product) else { throw RazerError.unsupported }
        try locked {
            // The stored copy first, then the one in use now.
            for slot in [Command.store, 0] {
                try send(Command.setAssignment(a, for: c, slot: slot, keyboard: product.canRemapKeys), buttonTransaction)
                guard try assignment(c, slot: slot) == a else { throw RazerError.mismatch("button") }
            }
        }
    }
    /// Makes the whole layout match `wanted`, changing only what differs.
    public func apply(assignments wanted: [Control: Assignment]) throws {
        let now = try readAssignments()
        var problem: Error?
        for c in Set(now.keys).union(wanted.keys).sorted() where now[c] != wanted[c] && remappable.contains(c) {
            // One refusal must not leave the rest half changed.
            do { try assign(wanted[c], to: c) } catch { problem = problem ?? error }
        }
        if let problem { throw problem }
    }

    // MARK: Mouse

    public func setDPI(_ dpi: UInt16) throws {
        guard let tx = product.dpiTransaction else { throw RazerError.unsupported }
        let value = min(max(dpi, 100), UInt16(clamping: product.maxDPI))
        try send(Command.setDPI(x: value, y: value), tx)
        let r = try send(Command.getDPI, tx)
        guard UInt16(r.arguments[1]) << 8 | UInt16(r.arguments[2]) == value else { throw RazerError.mismatch("DPI") }
    }
    public func setStages(_ stages: DPIStages) throws {
        guard let tx = product.stagesTransaction, (1...5).contains(stages.values.count),
              stages.values.indices.contains(stages.active), stages.firstID <= 1,
              stages.values.allSatisfy({ (100...max(100, product.maxDPI)).contains(Int($0)) })
        else { throw RazerError.unsupported }
        try send(Command.setStages(stages), tx)
        guard DPIStages(reply: try send(Command.getStages, tx)) == stages else { throw RazerError.mismatch("DPI stages") }
    }
    public func setPollingRate(_ hz: Int) throws {
        guard let tx = product.pollingTransaction, let packet = Command.setPolling(hz) else { throw RazerError.unsupported }
        try send(packet, tx)
        guard try send(Command.getPolling, tx).arguments[0] == UInt8(1000 / hz) else { throw RazerError.mismatch("polling rate") }
    }
    public func setWheel(_ setting: Command.Wheel, _ on: Bool) throws {
        guard product.hasWheelSettings, let tx = product.dpiTransaction else { throw RazerError.unsupported }
        try send(Command.setWheel(setting, on), tx)
    }

    public func setLiftOff(_ choice: LiftOff) throws {
        guard product.hasLiftOff, let tx = product.dpiTransaction else { throw RazerError.unsupported }
        if let level = [LiftOff.low, .medium, .high].firstIndex(of: choice) {
            try send(Command.setTracking(true), tx)
            try send(Command.setLiftOff(UInt8(level)), tx)
        } else {
            try send(Command.setLiftOff(0), tx)
            try send(Command.setTracking(false), tx)
        }
    }
    /// One to fifteen minutes.
    public func setSleep(seconds: Int) throws {
        guard let tx = product.sleepTransaction else { throw RazerError.unsupported }
        let value = UInt16(min(max(seconds, 60), 900))
        try send(Command.setSleep(value), tx)
        let r = try send(Command.getSleep, tx)
        guard UInt16(r.arguments[0]) << 8 | UInt16(r.arguments[1]) == value else { throw RazerError.mismatch("sleep timer") }
    }
    public func setLowPower(percent: Int) throws {
        guard let tx = product.lowPowerTransaction else { throw RazerError.unsupported }
        let raw = UInt8(min(max(percent, 5), 100) * 255 / 100)   // rounded down, as Razer does
        try send(Command.setLowPower(raw), tx)
        guard try send(Command.getLowPower, tx).arguments[0] == raw else { throw RazerError.mismatch("low power") }
    }

    // MARK: Saved settings

    /// Puts saved settings back, writing only what differs, because a device's
    /// memory wears out. One refused setting doesn't stop the rest; the first
    /// problem is thrown once everything has been tried.
    public func apply(_ s: DeviceSettings) throws {
        var now = readState()
        var problem: Error?
        func attempt(_ body: () throws -> Void) { do { try body() } catch { problem = problem ?? error } }
        let keys = s.keys.flatMap { product.fits($0) ? $0 : nil }
        // A device that lists its lights is set light by light. On others, "all
        // lights" may be the only way to reach some of them. It comes first and
        // changes the rest, so what was read about them no longer counts.
        let listed = !product.lights.isEmpty && product.zones.count > 1
        for z in product.zones where !(listed && z.led == .all) {
            if let b = s.brightness["\(z.led.rawValue)"] ?? (listed ? s.brightness["0"] : nil), b != now.brightness[z.led] {
                attempt { try setBrightness(percent: b, on: [z]) }
                if z.led == .all { now.brightness = [:] }
            }
            guard keys == nil, let e = s.effect(z.led) ?? (listed ? s.effect(.all) : nil) else { continue }
            if e == now.effects[z.led] {
                // Already stored, but something else may be showing.
                attempt { try send(Command.effect(e, led: z.led, extended: true, temporary: true), z.transaction) }
            } else {
                attempt { try set(e, on: [z]) }
                if z.led == .all { now.effects = [:] }
            }
        }
        if let keys { attempt { try showKeys(keys) } }
        if let v = s.stages, v != now.stages, product.stagesTransaction != nil { attempt { try setStages(v) } }
        if let v = s.pollingRate, v != now.pollingRate, product.pollingTransaction != nil { attempt { try setPollingRate(v) } }
        if product.hasWheelSettings {
            for (setting, value, old) in [(Command.Wheel.freeSpin, s.freeSpin, now.freeSpin), (.acceleration, s.wheelAcceleration, now.wheelAcceleration),
                                          (.smartReel, s.smartReel, now.smartReel)] {
                if let value, value != old { attempt { try setWheel(setting, value) } }
            }
        }
        if let v = s.liftOff, v != now.liftOff, product.hasLiftOff { attempt { try setLiftOff(v) } }
        if let v = s.sleepSeconds, v != now.sleepSeconds, product.sleepTransaction != nil { attempt { try setSleep(seconds: v) } }
        if let v = s.lowPower, v != now.lowPower, product.lowPowerTransaction != nil { attempt { try setLowPower(percent: v) } }
        if let v = s.assignments, !remappable.isEmpty {
            let wanted = v.compactMap { key, a in Control(key: key).map { ($0, a) } }
            attempt { try apply(assignments: Dictionary(wanted, uniquingKeysWith: { a, _ in a })) }
        }
        if product.isSeirenV2 {
            if let v = s.micVolume, v != now.micVolume { attempt { try setMic(.volume, UInt8(clamping: v)) } }
            if let v = s.highPass, v != now.highPass { attempt { try setMic(.highPass, v ? 1 : 0) } }
            if let v = s.limiter, v != now.limiter { attempt { try setMic(.limiter, v ? 1 : 0) } }
        }
        if let problem { throw problem }
    }

    // MARK: Keyboard and microphone

    public func setGameMode(_ on: Bool) throws {
        guard product.hasGameMode else { throw RazerError.unsupported }
        try send(Command.setGameMode(on), 0xFF)
    }
    public func setMic(_ setting: SeirenReport.Setting, _ value: UInt8) throws {
        if let id = sound {
            switch setting {
            case .volume where AudioSystem.volume(id, input: true) != nil:
                let wanted = Float(min(value, 100)) / 100
                guard AudioSystem.setVolume(id, input: true, wanted), let now = AudioSystem.volume(id, input: true),
                      abs(now - wanted) < 0.02 else { throw RazerError.mismatch(setting.title) }
                return
            case .mute where AudioSystem.muted(id, input: true) != nil:
                guard AudioSystem.setMuted(id, input: true, value != 0), AudioSystem.muted(id, input: true) == (value != 0)
                else { throw RazerError.mismatch(setting.title) }
                return
            default: break
            }
        }
        try locked { try seiren().write(setting, value) }
    }
}
