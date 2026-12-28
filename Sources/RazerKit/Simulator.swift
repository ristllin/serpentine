import Foundation

/// Answers like a real device, for tests and for trying the app without one.
/// It follows the documented protocol, so it can't prove real hardware agrees.
public final class SimulatedTransport: ReportTransport {
    public let settleTime: TimeInterval = 0
    let product: Product
    private var memory: [String: [UInt8]] = [:]
    private var reply = [UInt8](repeating: 0, count: RazerPacket.length)
    private var micReply = [UInt8](repeating: 0, count: 8)
    private var mic: [UInt8: UInt8] = [1: 70, 2: 0, 3: 0, 4: 0]
    public private(set) var log: [[UInt8]] = []
    /// The effect number each light is showing right now.
    public private(set) var showing: [UInt8: UInt8] = [:]
    /// Test hooks.
    public var busyReplies = 0
    public var corrupt = false
    public var unplugged = false
    /// As a wireless receiver answers while its mouse sleeps.
    public var asleep = false
    public var refuses: Set<UInt8> = []   // command classes answered with "unsupported"
    public var refusesLED: LED?
    /// How many microphone replies another program's request replaces.
    public var replacedMicReplies = 0
    /// A real V2 Pro accepts only 3 and 4. The demo answers all four, standing
    /// in for the level and mute controls that macOS provides.
    public var micSettings: Set<UInt8> = [1, 2, 3, 4]

    /// `actingAs` makes an unknown product ID behave like a known device.
    public init(pid: UInt16, actingAs: UInt16? = nil) {
        product = Catalog.product(actingAs ?? pid)
        let isMouse = product.dpiTransaction != nil
        // What a real BlackWidow V3 and Basilisk V3 Pro say about themselves.
        if isMouse {
            memory["15.0"] = [1, 0x19, 3, 1, 1, 4, 0x19, 3, 1, 1, 0x0A, 0x19, 3, 1, 11]
            for led in [UInt8(1), 4, 0x0A] { memory["15.1.\(led)"] = [led, 0, 1, 2, 3, 5, 8] }
            memory["2.4"] = [13, 1, 2, 3, 4, 5, 52, 53, 96, 14, 15, 106, 9, 10]
            for (id, a) in MouseButton.common.merging(MouseButton.basiliskV3Pro, uniquingKeysWith: { a, _ in a }) { store(a, id) }
            memory["11.3"] = [0, 4, 0]
            memory["11.11"] = [0, 4, 1, 0]
            memory["7.3"] = [1, 0x2C]
            memory["7.1"] = [0x4C]
            for led in [LED.logo, .scrollWheel, .underglow] {
                memory["15.4.\(led.rawValue)"] = [1, led.rawValue, 0xFF]
                memory["15.2.\(led.rawValue)"] = [1, led.rawValue, 0x03]
            }
        } else {
            memory["15.0"] = [5, 0x19, 3, 6, 22]
            memory["15.1.5"] = [5, 0, 1, 2, 3, 4, 5, 6, 7, 8]
            for id in KeyboardKey.all { store(KeyboardKey.standard(id)!, id) }
        }
        memory["4.5"] = [1, 0x06, 0x40, 0x06, 0x40]                       // 1600 DPI
        let stages = DPIStages(values: [800, 1600, 3200], active: 1)
        memory["4.6"] = Command.setStages(stages).arguments
        memory["0.5"] = [1]
        memory["7.0"] = [0, 0xC8]
        for zone in product.zones {
            let prefix = zone.extended ? "15.4" : "3.3"
            memory["\(prefix).\(zone.led.rawValue)"] = [1, zone.led.rawValue, 0xFF]
            memory["15.2.\(zone.led.rawValue)"] = [1, zone.led.rawValue, 0x03]   // spectrum
        }
    }

    private func store(_ a: Assignment, _ id: UInt8) {
        for command in ["12", "13"] {
            for shifted in [UInt8(0), 1] {
                for slot in [UInt8(0), 1] {
                    memory["2.\(command).\(id).\(shifted).\(slot)"] = [slot, id, shifted, a.function, UInt8(a.data.count)] + a.data
                }
            }
        }
    }

    public static func device(pid: UInt16, id: UInt64) -> RazerDevice {
        let name = Catalog.product(pid).fullName
        let usb = USBDevice(registryID: id, pid: pid, name: name, location: UInt32(id), hidInterfaces: [3])
        return try! RazerDevice(usb: usb, transport: SimulatedTransport(pid: pid))
    }

    public func setReport(value: UInt16, interface: UInt16, data: [UInt8]) throws {
        if unplugged { throw RazerError.disconnected }
        log.append(data)
        if value == SeirenReport.output { return try answerMic(data) }
        guard value == 0x0300, interface == product.interface, let request = RazerPacket(bytes: data) else { return }
        reply = answer(request).bytes
    }

    public func getReport(value: UInt16, interface: UInt16, length: Int) throws -> [UInt8] {
        if unplugged { throw RazerError.disconnected }
        if value == SeirenReport.input { return micReply }
        var out = reply
        if busyReplies > 0 { busyReplies -= 1; out[0] = RazerPacket.Status.busy.rawValue }
        if corrupt { out[88] ^= 0xFF }
        return out
    }

    private func answerMic(_ data: [UInt8]) throws {
        guard data.count == 8, data[0] == SeirenReport.id, data.reduce(0, &+) == 0 else { return }
        guard micSettings.contains(data[2]) else { throw RazerError.unsupported }
        if data[1] == 0x10 {
            micReply = [data[0], 0x20, data[2], mic[data[2]] ?? 0, 0, 0, 0, data[7]]
            if replacedMicReplies > 0 { replacedMicReplies -= 1; micReply[2] = data[2] == 3 ? 4 : 3 }
        } else {
            mic[data[2]] = data[3]
        }
    }

    private func answer(_ request: RazerPacket) -> RazerPacket {
        var r = request
        r.status = RazerPacket.Status.success.rawValue
        if asleep { r.status = RazerPacket.Status.timeout.rawValue; return r }
        let refusedLED = request.commandClass == 0x0F && refusesLED.map { $0.rawValue == request.arguments[1] } == true
        if refuses.contains(request.commandClass) || refusedLED { r.status = RazerPacket.Status.unsupported.rawValue; return r }
        let command = request.command & 0x7F, args = request.arguments
        // Brightness, lights and wheel settings are stored separately.
        let perLight = request.commandClass == 0x0F && (command == 0x02 || command == 0x04) || request.commandClass == 0x03 && command != 0x0A
        var key = "\(request.commandClass).\(command)" + (perLight ? ".\(args[1])" : "")
        if request.commandClass == 0x0F && command == 0x01 { key += ".\(args[0])" }
        if request.commandClass == 0x02 && (command == 0x0C || command == 0x0D) { key += ".\(args[1]).\(args[2]).\(args[0])" }
        // Changes for now only: shown, but not what a read of the stored setting returns.
        if request.commandClass == 0x0F, command == 0x02, args[0] == 0, args[2] != 8 { showing[args[1]] = args[2]; return r }
        if perLight, request.command == 0x02 { showing[args[1]] = args[2] }
        // As on real mice, "all lights" sets every light and can't be read.
        if perLight, request.commandClass == 0x0F, args[1] == LED.all.rawValue, product.zones.count > 1 {
            if request.command & 0x80 != 0 { r.status = RazerPacket.Status.unsupported.rawValue; return r }
            for led in [LED.logo, .scrollWheel, .underglow].map(\.rawValue) {
                memory["15.\(command).\(led)"] = [args[0], led] + args[2..<Int(max(request.size, 3))]
            }
        } else if request.command & 0x80 == 0 {
            memory[key] = Array(args.prefix(Int(request.size)))
        } else {
            let stored = key == "0.1" ? [2, 0] : memory[key] ?? Array(args.prefix(3))
            r.arguments = stored + [UInt8](repeating: 0, count: 80 - stored.count)
        }
        return r
    }
}
