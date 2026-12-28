import Foundation

/// One light zone and how to address it.
public struct Zone: Hashable, Sendable, Identifiable {
    public var led: LED
    public var transaction: UInt8
    public var extended: Bool
    public var id: LED { led }
}

/// One light as the device describes it.
public struct Light: Hashable, Sendable {
    public var rows: Int
    public var columns: Int
    public var effects: Set<Effect.Kind>
}

/// What the device table knows about a USB product ID.
public struct Product: Hashable, Sendable {
    public var pid: UInt16
    /// The same for a mouse's cable, wireless receiver and Bluetooth IDs.
    public var model: UInt16
    public var variant = ""
    public var family: String
    public var name: String
    /// USB interface that accepts settings.
    public var interface: UInt16?
    public var zones: [Zone] = []
    public var maxDPI: Int = 0
    public var dpiTransaction: UInt8?
    public var stagesTransaction: UInt8?
    public var pollingTransaction: UInt8?
    public var batteryTransaction: UInt8?
    public var sleepTransaction: UInt8?
    public var lowPowerTransaction: UInt8?
    public var hasWheelSettings = false
    public var hasGameMode = false

    public var fullName: String { "Razer \(name)" }
    /// Runs on a battery or through a wireless receiver, so it can be asleep or
    /// out of reach while its USB side is connected.
    public var canBeAway: Bool { variant == "Receiver" || batteryTransaction != nil }
    public var isSeirenV2: Bool { pid == 0x0542 || pid == 0x0543 }
    public var isMicrophone: Bool { family == "Microphone" }
    /// What the device itself says about each light, once it has been asked.
    public var lights: [LED: Light] = [:]
    /// Buttons the mouse says can be changed.
    public var buttons: [UInt8] = []
    public var hasLiftOff = false
    /// Light grid for per-key colours, on keyboards laid out like the drawing.
    public var grid: (rows: Int, columns: Int)? {
        let size = lights[.backlight].map { ($0.rows, $0.columns) } ?? (pid == 0x024E ? (6, 22) : (0, 0))
        return family == "Keyboard" && size == (6, 22) ? size : nil
    }
    /// Whether these key colours have the shape this keyboard needs.
    public func fits(_ rows: [[RGB]]) -> Bool {
        guard let grid else { return false }
        return rows.count == grid.rows && rows.allSatisfy { $0.count == grid.columns }
    }
    /// Keys are numbered by position, checked on the BlackWidow V3 only.
    public var canRemapKeys: Bool { pid == 0x024E }

    /// Older models with one light that takes the standard effect command. On
    /// the rest, only brightness can be changed.
    private static let standardEffects: Set<UInt16> = [
        0x0046, 0x004C, 0x0203, 0x0204, 0x0207, 0x0208, 0x0209, 0x0211, 0x0214, 0x0216, 0x0217, 0x021A, 0x0221, 0x0C00,
    ]
    public func takesEffects(_ zone: Zone) -> Bool {
        zone.extended || zone.led == .backlight && Self.standardEffects.contains(pid)
    }
    /// Effects every one of these lights can show, going by what the device
    /// says or, if it doesn't say, by what its kind usually can.
    public func effects(for zones: [Zone]) -> [Effect.Kind] {
        let zones = zones.filter(takesEffects)
        guard !zones.isEmpty else { return [] }
        let known = zones.compactMap { lights[$0.led]?.effects }
        return Effect.Kind.allCases.filter { kind in
            if !known.isEmpty { return known.allSatisfy { $0.contains(kind) } }
            return kind != .ripple && (kind != .starlight || zones.allSatisfy(\.extended))
        }
    }
    /// Whether any light can do more than change its brightness.
    public var hasEffects: Bool { zones.contains(where: takesEffects) }
    /// Transaction ID for identity requests such as firmware version.
    public var baseTransaction: UInt8 {
        zones.first?.transaction ?? dpiTransaction ?? pollingTransaction ?? 0xFF
    }
    public var hasSettings: Bool { !zones.isEmpty || dpiTransaction != nil || isSeirenV2 }
}

public enum Catalog {
    public static let vendor: UInt16 = 0x1532
    public static let products: [UInt16: Product] = {
        var out: [UInt16: Product] = [:]
        for line in catalogTable.split(separator: "\n") {
            if let p = parse(line) { out[p.pid] = p }
        }
        return out
    }()

    public static func product(_ pid: UInt16, usbName: String? = nil) -> Product {
        if let known = products[pid] { return known }
        let name = (usbName ?? "device \(String(format: "%04X", pid))")
            .replacingOccurrences(of: "Razer ", with: "")
        return Product(pid: pid, model: pid, family: "Unknown", name: name)
    }

    static func hex(_ s: some StringProtocol) -> UInt8? { s.count == 2 ? UInt8(s, radix: 16) : nil }

    /// `E3F05`: extended or standard commands, transaction 3F, light 05.
    static func zone(_ s: some StringProtocol) -> Zone? {
        guard s.count == 5, let kind = s.first, kind == "E" || kind == "S",
              let tx = hex(s.dropFirst().prefix(2)), let raw = hex(s.suffix(2)), let led = LED(rawValue: raw)
        else { return nil }
        return Zone(led: led, transaction: tx, extended: kind == "E")
    }

    static func parse(_ line: some StringProtocol) -> Product? {
        let c = String(line).components(separatedBy: "\t")
        guard c.count == 12, let pid = UInt16(c[0], radix: 16) else { return nil }
        var p = Product(pid: pid, model: UInt16(c[1], radix: 16) ?? pid, variant: c[2], family: c[3], name: c[11])
        // "1/2" means interface 1 on macOS and Linux, 2 on Windows.
        p.interface = c[4].split(separator: "/").first.flatMap { UInt16($0) }
        p.maxDPI = Int(c[5]) ?? 0
        if p.maxDPI > 0 { p.dpiTransaction = hex(c[6]) }
        if let z = zone(c[6]) { p.zones.append(z) }
        // Rates above 1000 Hz ("1F/8000") use a different command; leave them out.
        if !c[7].contains("/") { p.pollingTransaction = hex(c[7].hasPrefix("P") ? String(c[7].dropFirst()) : c[7]) }
        p.batteryTransaction = hex(c[8])
        for option in c[10].split(separator: ",") {
            if option.hasPrefix("led="), let z = zone(option.dropFirst(4)) { p.zones.append(z) }
            if option.hasPrefix("stages=") { p.stagesTransaction = hex(option.dropFirst(7)) }
            if option.hasPrefix("sleep=") { p.sleepTransaction = hex(option.dropFirst(6)) }
            if option.hasPrefix("threshold=") { p.lowPowerTransaction = hex(option.dropFirst(10)) }
            if option == "scroll" { p.hasWheelSettings = true }
            if option == "game" { p.hasGameMode = true }
        }
        if p.stagesTransaction == 0 { p.stagesTransaction = p.dpiTransaction }
        // Newer mice that only list a lighting transaction light up as one zone.
        if p.zones.isEmpty, p.family == "Mouse", let tx = hex(c[9]) {
            p.zones = [Zone(led: .all, transaction: tx, extended: true)]
        }
        if p.interface == nil { p.zones = []; p.dpiTransaction = nil }
        return p
    }
}
