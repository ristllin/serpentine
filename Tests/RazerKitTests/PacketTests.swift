import Foundation
import Testing
@testable import RazerKit

@Suite struct PacketTests {
    @Test func layoutAndChecksum() {
        let bytes = Command.effect(.solid(RGB(0x44, 0xD6, 0x2C)), led: .backlight, extended: true).with(transaction: 0x3F).bytes
        #expect(bytes.count == 90)
        #expect(Array(bytes[0..<17]) == [0, 0x3F, 0, 0, 0, 0x09, 0x0F, 0x02, 1, 5, 1, 0, 0, 1, 0x44, 0xD6, 0x2C])
        #expect(bytes[88] == bytes[2..<88].reduce(0, ^))
    }
    @Test func rejectsDamagedReplies() {
        var bytes = Command.firmware.bytes
        #expect(RazerPacket(bytes: bytes) != nil)
        bytes[20] ^= 1
        #expect(RazerPacket(bytes: bytes) == nil)
        #expect(RazerPacket(bytes: Array(bytes.dropLast())) == nil)
    }
    @Test func effectEncodings() {
        func args(_ e: Effect, _ n: Int) -> [UInt8] { Array(Command.effect(e, led: .all, extended: true).arguments.prefix(n)) }
        let a = RGB(1, 2, 3), b = RGB(4, 5, 6)
        #expect(args(.off, 3) == [1, 0, 0])
        #expect(args(.spectrum(), 5) == [1, 0, 3, 1, 0x28])
        #expect(args(.wave(reversed: false), 5) == [1, 0, 4, 1, 0x28])
        #expect(args(.breathing([]), 6) == [1, 0, 2, 0, 0, 0])
        #expect(args(.breathing([a]), 9) == [1, 0, 2, 1, 0, 1, 1, 2, 3])
        #expect(args(.breathing([a, b]), 12) == [1, 0, 2, 2, 0, 2, 1, 2, 3, 4, 5, 6])
        #expect(args(.reactive(a, speed: 9), 9) == [1, 0, 5, 0, 4, 1, 1, 2, 3])
        #expect(args(.starlight([a, b], speed: 2), 12) == [1, 0, 7, 0, 2, 2, 1, 2, 3, 4, 5, 6])
        #expect(Command.effect(.breathing([a, b]), led: .all, extended: true).size == 0x0C)
        #expect(Command.effect(.solid(a), led: .logo, extended: false).arguments.prefix(4) == [6, 1, 2, 3])
    }
    @Test func pollingAndFrames() {
        #expect(Command.setPolling(500)?.arguments[0] == 2)
        #expect(Command.setPolling(8000) == nil)
        let row = Command.frameRow(2, from: 0, Array(repeating: RGB(9, 8, 7), count: 22))
        #expect(row.arguments.prefix(8) == [0, 0, 2, 0, 21, 9, 8, 7] && row.size == 0x47)
    }
    @Test func seirenReports() {
        #expect(SeirenReport.read(.volume) == [0xF0, 0x10, 0x01, 0, 0, 0, 0, 0xFF])
        #expect(SeirenReport.write(.mute, 1) == [0xF0, 0, 2, 1, 0, 0, 0, 0x0D])
        // Replies from a real V2 Pro with the filter on and the limiter off.
        #expect(SeirenReport.value(in: [0xF0, 0x20, 3, 1, 0, 0, 0, 0xFD], for: .highPass) == 1)
        #expect(SeirenReport.value(in: [0xF0, 0x20, 4, 0, 0, 0, 0, 0xFC], for: .limiter) == 0)
        #expect(SeirenReport.value(in: [0xF0, 0x20, 3, 1, 0, 0, 0, 0xFD], for: .mute) == nil)
    }

    @Test func effectsSurviveAFile() throws {
        let all: [Effect] = [.off, .solid(.green), .spectrum(rate: 9), .wave(reversed: true, rate: 9), .breathing([]), .breathing([.green, .black]),
                             .reactive(.green, speed: 3), .starlight([.green], speed: 1), .ripple(.green)]
        #expect(try JSONDecoder().decode([Effect].self, from: JSONEncoder().encode(all)) == all)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Effect.self, from: Data("{}".utf8)) }
    }
}
