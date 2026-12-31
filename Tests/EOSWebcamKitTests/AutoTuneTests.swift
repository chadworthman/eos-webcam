import XCTest
import CoreImage
@testable import EOSWebcamKit

final class AutoTuneTests: XCTestCase {
    func jpeg(edge: CGFloat, centre: CGFloat) -> Data {
        func fill(_ v: CGFloat, _ r: CGRect) -> CIImage { CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: r) }
        let i = fill(centre, CGRect(x: 320, y: 160, width: 320, height: 320)).composited(over: fill(edge, CGRect(x: 0, y: 0, width: 960, height: 640)))
        return CIContext().jpegRepresentation(of: i, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
    }
    func testMeasuresTheMiddle() throws {
        let r = try XCTUnwrap(AutoTune.measure(jpeg(edge: 1, centre: 0.25)))
        XCTAssertFalse(r.face); XCTAssertEqual(r.brightness, 0.25, accuracy: 0.03)
        XCTAssertNil(AutoTune.measure(Data([1, 2, 3])))
    }
    func testStops() {
        XCTAssertEqual(AutoTune.stops(.init(brightness: 0.46, face: false)), 0, accuracy: 0.01)
        XCTAssertGreaterThan(AutoTune.stops(.init(brightness: 0.2, face: false)), 1)
        XCTAssertLessThan(AutoTune.stops(.init(brightness: 0.8, face: false)), -1)
        XCTAssertTrue(AutoTune.stops(.init(brightness: 0, face: false)).isFinite)
    }
    func testShutter() {
        let all: [UInt32] = [0x0C, 0x58, 0x60, 0x63, 0x65, 0x68, 0x70, 0x78]
        XCTAssertEqual(AutoTune.shutter(from: 0x68, stops: 0.2, allowed: all), 0x68)
        XCTAssertEqual(AutoTune.shutter(from: 0x68, stops: 1, allowed: all), 0x60)
        XCTAssertEqual(AutoTune.shutter(from: 0x68, stops: 5, allowed: all), 0x60, "never slower than 1/30")
        XCTAssertEqual(AutoTune.shutter(from: 0x68, stops: -2, allowed: all), 0x78)
        XCTAssertEqual(AutoTune.shutter(from: 0x68, stops: -2, allowed: []), 0x68)
    }
    func testTrimReachesTarget() throws {
        let j = jpeg(edge: 0.35, centre: 0.35); let r = try XCTUnwrap(AutoTune.measure(j))
        var a = ImageAdjust(); a.exposure = AutoTune.trim(AutoTune.stops(r)); XCTAssertGreaterThan(a.exposure, 0)
        let b = try XCTUnwrap(Pipeline().render(jpeg: j, adjust: a, framing: .init()))
        XCTAssertEqual(try XCTUnwrap(AutoTune.brightness(CIImage(cvPixelBuffer: b), in: CGRect(x: 600, y: 300, width: 600, height: 400))), 0.46, accuracy: 0.04)
        XCTAssertEqual(AutoTune.trim(9), 1); XCTAssertEqual(AutoTune.trim(-9), -1)
    }
}
