import Foundation

/// The 90-byte report most Razer devices use for settings.
///
///     0 status · 1 transaction · 2-3 remaining · 4 protocol · 5 size
///     6 class · 7 command · 8-87 arguments · 88 checksum · 89 reserved
public struct RazerPacket: Equatable, Sendable {
    public static let length = 90
    public static let maxArguments = 80

    public enum Status: UInt8, Sendable {
        case new = 0x00, busy = 0x01, success = 0x02, failure = 0x03, timeout = 0x04, unsupported = 0x05
    }

    public var status: UInt8 = 0
    public var transaction: UInt8
    public var size: UInt8
    public var commandClass: UInt8
    public var command: UInt8
    public var arguments: [UInt8]

    public init(class commandClass: UInt8, command: UInt8, size: UInt8, arguments: [UInt8] = [],
                transaction: UInt8 = 0xFF) {
        precondition(arguments.count <= Self.maxArguments && Int(size) <= Self.maxArguments)
        self.transaction = transaction
        self.size = size
        self.commandClass = commandClass
        self.command = command
        self.arguments = arguments + [UInt8](repeating: 0, count: Self.maxArguments - arguments.count)
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count == Self.length else { return nil }
        status = bytes[0]
        transaction = bytes[1]
        size = bytes[5]
        commandClass = bytes[6]
        command = bytes[7]
        arguments = Array(bytes[8..<88])
        guard Self.checksum(bytes) == bytes[88] else { return nil }
    }

    public var bytes: [UInt8] {
        var out: [UInt8] = [status, transaction, 0, 0, 0, size, commandClass, command]
        out += arguments
        out += [0, 0]
        out[88] = Self.checksum(out)
        return out
    }

    public static func checksum(_ bytes: [UInt8]) -> UInt8 { bytes[2..<88].reduce(0, ^) }

    public func with(transaction: UInt8) -> RazerPacket {
        var copy = self
        copy.transaction = transaction
        return copy
    }

    /// Whether `reply` answers this request rather than an earlier one.
    public func isAnswered(by reply: RazerPacket) -> Bool {
        reply.commandClass == commandClass && reply.command == command
    }
}
