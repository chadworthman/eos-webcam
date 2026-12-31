import XCTest
@testable import EOSWebcamKit

func bytes(_ v: UInt32...) -> Data { var d = Data(); v.forEach { d.append(le: $0) }; return d }

final class PTPTests: XCTestCase {
    func testCommandLayout() {
        XCTAssertEqual([UInt8](PTP.command(0x9114, tid: 1, [1])),
                       [0x10, 0, 0, 0, 1, 0, 0x14, 0x91, 1, 0, 0, 0, 1, 0, 0, 0])
    }
    func testPropertyWrite() {
        XCTAssertEqual(PTP.propertyWrite(0xD103, 0x60), bytes(12, 0xD103, 0x60))
    }
    func testEvents() {
        let d = bytes(16, 0xC189, 0xD103, 0x60) + bytes(28, 0xC18A, 0xD1C9, 3, 2, 0, 1) + bytes(8, 0)
        XCTAssertEqual(PTP.events(d), [.value(prop: 0xD103, value: 0x60), .allowed(prop: 0xD1C9, values: [0, 1])])
    }
    func testEmptyListMeansLocked() {
        XCTAssertEqual(PTP.events(bytes(20, 0xC18A, 0xD103, 3, 0)), [.allowed(prop: 0xD103, values: [])])
    }
    func testMalformedNeverCrashes() {
        let good = bytes(16, 0xC189, 0xD103, 0x60)
        XCTAssertEqual(PTP.events(good + bytes(0, 0xC189)).count, 1)
        XCTAssertEqual(PTP.events(good + bytes(900, 0xC189, 1)).count, 1)
        XCTAssertEqual(PTP.events(bytes(24, 0xC18A, 0xD103, 3, 0xFFFF_FFFF, 7)), [])
        for n in 0..<good.count { _ = PTP.events(good.prefix(n)); _ = PTP.jpeg(good.prefix(n)) }
        XCTAssertEqual(PTP.events((Data([9, 9, 9]) + good).dropFirst(3)).count, 1)
    }
    func testJPEG() {
        let d = bytes(12, 7, 0) + bytes(12, 1, 0xE0FF_D8FF)
        XCTAssertEqual(PTP.jpeg(d), Data([0xFF, 0xD8, 0xFF, 0xE0]))
        XCTAssertNil(PTP.jpeg(bytes(12, 7, 0)))
    }
}
