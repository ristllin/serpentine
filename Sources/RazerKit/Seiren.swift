import Foundation

/// Seiren V2 Pro and V2 X controls: 8-byte reports with ID F0.
///
///     F0 · 10 to read, 00 to write, 20 in replies · setting · value · 00 00 00 · checksum
///
/// The checksum makes all eight bytes add up to a multiple of 256. Replies
/// repeat the request's checksum, so theirs doesn't add up.
///
/// A real V2 Pro (firmware 10.16) refuses `volume` and `mute` here, although
/// published notes list them. `RazerDevice` uses macOS's sound controls first.
public enum SeirenReport {
    public enum Setting: UInt8, CaseIterable, Sendable {
        case volume = 0x01, mute = 0x02, highPass = 0x03, limiter = 0x04
        public var title: String {
            switch self {
            case .volume: "microphone level"
            case .mute: "mute"
            case .highPass: "high-pass filter"
            case .limiter: "limiter"
            }
        }
    }
    static let id: UInt8 = 0xF0
    static let length = 8
    static let output = UInt16(0x02) << 8 | UInt16(id)
    static let input = UInt16(0x01) << 8 | UInt16(id)

    static func sealed(_ head: [UInt8]) -> [UInt8] {
        let body = head + [UInt8](repeating: 0, count: 7 - head.count)
        return body + [0 &- body.reduce(0, &+)]
    }
    public static func read(_ s: Setting) -> [UInt8] { sealed([id, 0x10, s.rawValue, 0]) }
    public static func write(_ s: Setting, _ value: UInt8) -> [UInt8] { sealed([id, 0x00, s.rawValue, value]) }
    public static func value(in reply: [UInt8], for s: Setting) -> UInt8? {
        guard reply.count == length, reply[0] == id, reply[1] == 0x20, reply[2] == s.rawValue else { return nil }
        return reply[3]
    }
}

public final class SeirenChannel {
    let transport: ReportTransport
    let interface: UInt16
    public init(transport: ReportTransport, interface: UInt16) {
        self.transport = transport
        self.interface = interface
    }

    /// The microphone holds one reply at a time. If another program asks for
    /// something in between, its reply replaces ours, so ask again.
    public func read(_ setting: SeirenReport.Setting) throws -> UInt8 {
        for request in 0..<6 {
            try transport.setReport(value: SeirenReport.output, interface: interface, data: SeirenReport.read(setting))
            for _ in 0..<2 {
                // Waits differ so two programs don't stay in step.
                Thread.sleep(forTimeInterval: transport.settleTime * Double(2 + request + Int.random(in: 0...3)))
                let raw = try transport.getReport(value: SeirenReport.input, interface: interface, length: SeirenReport.length)
                if let value = SeirenReport.value(in: raw, for: setting) { return value }
            }
        }
        throw RazerError.noReply
    }

    public func write(_ setting: SeirenReport.Setting, _ value: UInt8) throws {
        let value = setting == .volume ? min(value, 100) : min(value, 1)
        try transport.setReport(value: SeirenReport.output, interface: interface, data: SeirenReport.write(setting, value))
        Thread.sleep(forTimeInterval: transport.settleTime * 7)
        guard try read(setting) == value else { throw RazerError.mismatch(setting.title) }
    }
}
