import Foundation
import RazerKit

let usage = """
serpentine-cli: settings for Razer devices

  list                              connected devices
  info [PID]                        current settings
  doctor                            why a device might not show up
  effect PID off|spectrum|wave|breathing|static|reactive|ripple|starlight [RRGGBB]
  brightness PID 0-100
  dpi PID 100-MAX
  polling PID 125|500|1000
  sleep PID MINUTES                 1-15, for wireless mice
  liftoff PID standard|low|medium|high
  buttons PID                       buttons and keys that don't do their factory job
  mic PID level|mute|highpass|limiter VALUE   (level 0-100, others on|off)
  mic PID monitor on|off            hear yourself in the mic's headphone socket
  mic PID monitorlevel 0-100        how loud you hear yourself

PID is the four-digit product ID from `list`.
Add --simulate to use pretend devices instead of real ones.
"""

struct Failure: LocalizedError { var errorDescription: String?; init(_ m: String) { errorDescription = m } }

var args = Array(CommandLine.arguments.dropFirst())
let simulate = args.contains("--simulate")
args.removeAll { $0 == "--simulate" }

func devices() -> [RazerDevice] {
    if simulate { return [0x0542, 0x024E, 0x00AA].enumerated().map { SimulatedTransport.device(pid: $1, id: UInt64($0 + 1)).learned() } }
    return Discovery.devices().compactMap { usb in
        do { return try RazerDevice(usb: usb).learned() } catch {
            print("\(usb.name): \(error.localizedDescription)")
            return nil
        }
    }
}
func find(_ text: String?) throws -> RazerDevice {
    guard let text, let pid = UInt16(text, radix: 16) else { throw Failure("Give a product ID such as 024E.") }
    guard let d = devices().first(where: { $0.usb.pid == pid }) else { throw Failure("No device \(text) is connected.") }
    guard d.answers() else { throw Failure(silent(d)) }
    return d
}
func silent(_ d: RazerDevice) -> String {
    d.product.canBeAway ? "The \(d.product.family.lowercased()) is asleep, switched off or out of range. Move it or press a button, then try again."
        : RazerError.noReply.localizedDescription
}
func id(_ d: RazerDevice) -> String { String(format: "%04X", d.usb.pid) }
func onOff(_ b: Bool) -> String { b ? "on" : "off" }
func name(_ e: Effect) -> String {
    switch e {
    case .solid(let c), .reactive(let c, _), .ripple(let c): "\(e.kind.title) \(c.hex)"
    case .breathing(let l), .starlight(let l, _): ([e.kind.title] + l.map(\.hex)).joined(separator: " ")
    case .off, .spectrum, .wave: e.kind.title
    }
}

func describe(_ d: RazerDevice) {
    print("\(id(d))  \(d.product.fullName)\(d.isSimulated ? "  (simulated)" : "")")
    guard d.answers() else { return print("      \(silent(d))") }
    let s = d.readState()
    func line(_ label: String, _ value: String?) { if let value { print("      \(label): \(value)") } }
    line("Firmware", s.firmware)
    for z in d.product.zones {
        line("\(z.led.title) effect", s.effects[z.led].map(name))
        line("\(z.led.title) brightness", s.brightness[z.led].map { "\($0)%" })
    }
    line("DPI", s.dpi.map(String.init))
    line("DPI stages", s.stages.map { st in st.values.enumerated().map { $0 == st.active ? "[\($1)]" : "\($1)" }.joined(separator: " ") })
    line("Polling rate", s.pollingRate.map { "\($0) Hz" })
    line("Free-spin wheel", s.freeSpin.map(onOff))
    line("Wheel acceleration", s.wheelAcceleration.map(onOff))
    line("Smart-Reel", s.smartReel.map(onOff))
    line("Lift-off", s.liftOff?.title)
    line("Sleeps after", s.sleepSeconds.map { "\($0 / 60) min" })
    line("Low-power mode below", s.lowPower.map { "\($0)%" })
    line("Game mode light", s.gameMode.map(onOff))
    line("Battery", s.battery.map { "\($0)%" })
    line("Microphone level", s.micVolume.map { "\($0)%" })
    line("Muted", s.micMuted.map(onOff))
    line("High-pass filter", s.highPass.map(onOff))
    line("Limiter", s.limiter.map(onOff))
    if !d.isSimulated, let a = AudioSystem.endpoints().first(where: { $0.pid == d.usb.pid }) {
        line("Sample rate", AudioSystem.sampleRate(a.id).map { "\(Int($0)) Hz" })
        line("Headphone volume", AudioSystem.volume(a.id, input: false).map { "\(Int(($0 * 100).rounded()))%" })
        line("Hear yourself", AudioSystem.monitoring(a.id).map(onOff))
        line("Your voice in headphones", AudioSystem.monitorVolume(a.id).map { "\(Int(($0 * 100).rounded()))%" })
    }
    if s == DeviceState() { print("      No settings could be read.") }
}

func doctor() {
    let found = Discovery.devices()
    print(found.isEmpty ? "No Razer devices are visible to macOS." : "Razer devices visible to macOS:")
    for d in found {
        print("  \(String(format: "%04X", d.pid))  \(d.name)  HID interfaces \(d.hidInterfaces)  "
              + (Catalog.products[d.pid] == nil ? "not in the device table" : "in the device table"))
    }
    for a in AudioSystem.endpoints() {
        print("  Sound: \(a.name), \(a.inputChannels) in, \(a.outputChannels) out, \(AudioSystem.sampleRate(a.id).map { "\(Int($0)) Hz" } ?? "?")"
              + (AudioSystem.monitoring(a.id).map { ", hear yourself \(onOff($0))" } ?? "")
              + (AudioSystem.monitorVolume(a.id).map { " at \(Int(($0 * 100).rounded()))%" } ?? ""))
    }
    for hub in Discovery.hubsMissingUSB2() {
        print("""

        "\(hub)" is only half connected: its USB 3 side works, but its USB 2 side is missing.
        Keyboards, mice and microphones use USB 2, so anything plugged into it is invisible.
        Unplug the hub's cable from the Mac, turn the plug over and reconnect it.
        If that doesn't help, try a different hub or cable.
        """)
    }
}

func run() throws {
    switch args.first {
    case "list":
        let all = devices()
        if all.isEmpty { print("No Razer devices found. Try `doctor`.") }
        for d in all { print("\(id(d))  \(d.product.fullName)\(d.isSimulated ? "  (simulated)" : "")") }
    case "info": try args.count > 1 ? describe(find(args[1])) : devices().forEach(describe)
    case "doctor": doctor()
    case "effect" where args.count >= 3:
        let d = try find(args[1])
        guard let c = args.count > 3 ? RGB(hex: args[3]) : .green else { throw Failure("Write colours as RRGGBB, for example 44D62C.") }
        let effects: [String: Effect] = ["off": .off, "spectrum": .spectrum(), "wave": .wave(reversed: false), "static": .solid(c),
                                         "breathing": .breathing([c]), "reactive": .reactive(c, speed: 2), "starlight": .starlight([c], speed: 2), "ripple": .ripple(c)]
        guard let effect = effects[args[2]] else { throw Failure("Unknown effect “\(args[2])”.") }
        guard !d.product.zones.isEmpty else { throw RazerError.unsupported }
        try d.set(effect, on: d.product.zones)
        print("Done.")
    case "brightness" where args.count == 3:
        let d = try find(args[1])
        guard let v = Int(args[2]), (0...100).contains(v) else { throw Failure("Brightness goes from 0 to 100.") }
        guard !d.product.zones.isEmpty else { throw RazerError.unsupported }
        try d.setBrightness(percent: v, on: d.product.zones)
        print("Done.")
    case "dpi" where args.count == 3:
        let d = try find(args[1])
        guard let v = UInt16(args[2]), v >= 100, Int(v) <= d.product.maxDPI else { throw Failure("DPI goes from 100 to \(d.product.maxDPI).") }
        try d.setDPI(v)
        print("DPI is now \(v).")
    case "polling" where args.count == 3:
        guard let hz = Int(args[2]) else { throw Failure("Use 125, 500 or 1000.") }
        try find(args[1]).setPollingRate(hz)
        print("Polling rate is now \(hz) Hz.")
    case "sleep" where args.count == 3:
        guard let minutes = Int(args[2]), (1...15).contains(minutes) else { throw Failure("Use 1 to 15 minutes.") }
        try find(args[1]).setSleep(seconds: minutes * 60)
        print("Done.")
    case "liftoff" where args.count == 3:
        guard let choice = LiftOff(rawValue: args[2]) else { throw Failure("Use standard, low, medium or high.") }
        try find(args[1]).setLiftOff(choice)
        print("Done.")
    case "buttons" where args.count == 2:
        let d = try find(args[1])
        guard !d.remappable.isEmpty else { throw RazerError.unsupported }
        let changed = try d.readAssignments()
        if changed.isEmpty { print("Everything does its factory job.") }
        for (c, a) in changed.sorted(by: { $0.key < $1.key }) {
            print("\(d.product.canRemapKeys ? KeyboardKey.name(c.id) : MouseButton.name(c.id))\(c.shifted ? " with Hypershift" : ""): \(a.title)")
        }
    case "mic" where args.count == 4 && args[2].hasPrefix("monitor"):
        let pid = try find(args[1]).product.pid
        guard let audio = AudioSystem.endpoints().first(where: { $0.pid == pid }) else { throw Failure("macOS hasn't set this microphone up for sound yet.") }
        let done: Bool
        if args[2] == "monitor", let on = ["on": true, "off": false][args[3]] {
            done = AudioSystem.setMonitoring(audio.id, on)
        } else if args[2] == "monitorlevel", let v = Float(args[3]), (0...100).contains(v) {
            done = AudioSystem.setMonitorVolume(audio.id, v / 100)
        } else { throw Failure("Use monitor on, monitor off, or monitorlevel 0 to 100.") }
        guard done else { throw Failure("This microphone doesn't offer that control.") }
        print("Done.")
    case "mic" where args.count == 4:
        let names: [String: SeirenReport.Setting] = ["level": .volume, "mute": .mute, "highpass": .highPass, "limiter": .limiter]
        guard let s = names[args[2]] else { throw Failure("Use level, mute, highpass or limiter.") }
        guard let v = s == .volume ? UInt8(args[3]).flatMap({ $0 <= 100 ? $0 : nil }) : ["on": 1, "off": 0][args[3]]
        else { throw Failure(s == .volume ? "The level goes from 0 to 100." : "Use on or off.") }
        try find(args[1]).setMic(s, v)
        print("Done.")
    case nil, "help", "--help", "-h": print(usage)
    default: print(usage); exit(64)
    }
}
do { try run() } catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
