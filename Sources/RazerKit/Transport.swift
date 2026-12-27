import CUSB
import Foundation
import IOKit

public enum RazerError: LocalizedError, Equatable {
    case usb(Int32)
    case disconnected
    case noReply
    case unsupported
    case rejected
    case mismatch(String)

    public var errorDescription: String? {
        switch self {
        case .usb(let code): "USB error 0x\(String(UInt32(bitPattern: code), radix: 16, uppercase: true))"
        case .disconnected: "The device was unplugged."
        case .noReply: "The device didn’t answer. Unplug it, plug it back in and try again."
        case .unsupported: "This device doesn’t support that setting."
        case .rejected: "The device refused that setting."
        case .mismatch(let what): "The device kept a different value for \(what)."
        }
    }
}

/// Sends and receives HID reports over the device's control endpoint.
public protocol ReportTransport: AnyObject {
    func setReport(value: UInt16, interface: UInt16, data: [UInt8]) throws
    func getReport(value: UInt16, interface: UInt16, length: Int) throws -> [UInt8]
    /// How long the device needs between a request and its reply.
    var settleTime: TimeInterval { get }
}

public final class USBTransport: ReportTransport {
    private var handle: OpaquePointer?
    public let settleTime: TimeInterval = 0.004

    public init(registryID: UInt64) throws {
        try Self.check(cusb_open(registryID, &handle))
    }
    deinit { cusb_close(handle) }

    private static func check(_ code: Int32) throws {
        guard code != 0 else { return }
        let gone = [kIOReturnNoDevice, kIOReturnNotAttached, kIOReturnNotResponding]
        if gone.contains(code) { throw RazerError.disconnected }
        // Devices stall the request (kIOUSBPipeStalled) for settings they don't have.
        throw UInt32(bitPattern: code) == 0xE000404F ? RazerError.unsupported : RazerError.usb(code)
    }

    public func setReport(value: UInt16, interface: UInt16, data: [UInt8]) throws {
        var data = data
        try Self.check(cusb_control(handle, 0x21, 0x09, value, interface, &data, UInt16(data.count), 500, nil))
    }

    public func getReport(value: UInt16, interface: UInt16, length: Int) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: length), got: UInt32 = 0
        try Self.check(cusb_control(handle, 0xA1, 0x01, value, interface, &data, UInt16(length), 500, &got))
        return Array(data.prefix(Int(got)))
    }
}

/// The 90-byte settings protocol on top of a transport.
public final class PacketChannel {
    let transport: ReportTransport
    let interface: UInt16
    static let feature: UInt16 = 0x0300

    public init(transport: ReportTransport, interface: UInt16) {
        self.transport = transport
        self.interface = interface
    }

    @discardableResult
    public func exchange(_ packet: RazerPacket, transaction: UInt8) throws -> RazerPacket {
        let request = packet.with(transaction: transaction)
        try transport.setReport(value: Self.feature, interface: interface, data: request.bytes)
        for attempt in 0..<8 {
            Thread.sleep(forTimeInterval: transport.settleTime * Double(attempt + 1))
            let raw = try transport.getReport(value: Self.feature, interface: interface, length: RazerPacket.length)
            guard let reply = RazerPacket(bytes: raw), request.isAnswered(by: reply) else { continue }
            switch RazerPacket.Status(rawValue: reply.status) {
            case .success: return reply
            case .unsupported: throw RazerError.unsupported
            case .failure: throw RazerError.rejected
            case .timeout: throw RazerError.noReply   // a sleeping wireless device
            case .new, .busy, nil: continue
            }
        }
        throw RazerError.noReply
    }
}
