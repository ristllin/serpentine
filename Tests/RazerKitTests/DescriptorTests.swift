import Foundation
import Testing
@testable import RazerKit

/// Report descriptors that macOS logged from real devices, checked against
/// the report IDs and sizes this library sends.
@Suite struct DescriptorTests {
    enum Kind: UInt8 { case input = 0x80, output = 0x90, feature = 0xB0 }

    /// Bytes in one report, not counting its ID.
    func size(_ base64: String, id wanted: UInt8, _ kind: Kind) throws -> Int {
        let d = [UInt8](try #require(Data(base64Encoded: base64)))
        var i = 0, id = 0, width = 0, count = 0, bits = 0
        while i < d.count {
            let length = [0, 1, 2, 4][Int(d[i] & 3)], tag = d[i] & 0xFC
            let value = d[(i + 1)..<(i + 1 + length)].reversed().reduce(0) { $0 << 8 | Int($1) }
            switch tag {
            case 0x84: id = value
            case 0x74: width = value
            case 0x94: count = value
            case kind.rawValue where id == Int(wanted): bits += width * count
            default: break
            }
            i += 1 + length
        }
        return bits / 8
    }

    @Test func seirenV2Pro() throws {
        let d = "BQwJAaEBhQEVACUBCQB1AZUCgQYJ6QnqlQKBBgkAlQSBBgkAdQiVDoEGCQCVD5EChfB1CJUHgQMJAJUHkQLA"
        #expect(try size(d, id: SeirenReport.id, .output) + 1 == SeirenReport.length)
        #expect(try size(d, id: SeirenReport.id, .input) + 1 == SeirenReport.length)
    }
    @Test func basiliskV3Pro() throws {
        let d = "BQEJAqEBCQGhAAUJGQEpBRUAJQF1AZUFgQJ1AZULgQMFDAo4AhWBJX91CJUBgQYFAQk4FYElf3UIlQGBBgkwCTEWAIAm/391EJUCgQbABgD/CQIVACUBdQiVWrEBwA=="
        #expect(try size(d, id: 0, .feature) == Command.firmware.bytes.count)
        #expect(Catalog.product(0x00AA).interface == 0)
    }
}
