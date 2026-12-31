import XCTest
import CoreImage
@testable import EOSWebcamKit

final class SceneTests: XCTestCase {
    let cells = Terminal.columns * Terminal.rows
    func testTerminalLayout() {
        let t = Terminal.text(luma: [UInt8](repeating: 0, count: cells), title: "R100", status: "24 fps")
        XCTAssertEqual(t.count, 36); XCTAssertTrue(t.allSatisfy { $0.count == 128 })
        XCTAssertEqual(t[0].first, "╭"); XCTAssertEqual(t[0].last, "╮"); XCTAssertEqual(t[35].first, "╰"); XCTAssertEqual(t[35].last, "╯")
        XCTAssertTrue(String(t[0]).contains(" R100 ")); XCTAssertTrue(String(t[35]).contains(" 24 fps "))
        XCTAssertEqual(t[10][5], " ")
        XCTAssertEqual(Terminal.text(luma: [UInt8](repeating: 255, count: cells), title: "", status: "")[10][5], "@")
    }
    func testLongStatusIsCut() {
        let t = Terminal.text(luma: [UInt8](repeating: 0, count: cells), title: "x", status: String(repeating: "s", count: 500))
        XCTAssertEqual(t[35].count, 128); XCTAssertEqual(t[35].last, "╯")
    }
    func jpeg(_ v: CGFloat) -> Data {
        CIContext().jpegRepresentation(of: CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(x: 0, y: 0, width: 960, height: 640)),
                                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
    }
    func mean(_ b: CVPixelBuffer) -> Double { AutoTune.brightness(CIImage(cvPixelBuffer: b), in: CGRect(x: 400, y: 300, width: 1000, height: 500)) ?? -1 }
    func testTerminalRender() throws {
        let p = Pipeline()
        let bright = try XCTUnwrap(p.render(jpeg: jpeg(0.9), adjust: .init(), framing: .init(), effect: .terminal(title: "R100", status: "24 fps")))
        let dark = try XCTUnwrap(p.render(jpeg: jpeg(0), adjust: .init(), framing: .init(), effect: .terminal(title: "R100", status: "24 fps")))
        XCTAssertEqual(CVPixelBufferGetWidth(bright), 1920)
        XCTAssertGreaterThan(mean(bright), mean(dark) + 0.2)
    }
    func testTerminalSpeed() throws {
        let p = Pipeline(), j = jpeg(0.7); _ = p.render(jpeg: j, adjust: .init(), framing: .init(), effect: .terminal(title: "R100", status: "x"))
        let t = Date(); for _ in 0..<30 { _ = p.render(jpeg: j, adjust: .init(), framing: .init(), effect: .terminal(title: "R100", status: "x")) }
        print(String(format: "SPEED terminal %.1f ms", -t.timeIntervalSinceNow * 1000 / 30))
    }
    func testCountdown() {
        XCTAssertEqual(Away.countdown(272), "4:32"); XCTAssertEqual(Away.countdown(59.2), "1:00"); XCTAssertEqual(Away.countdown(5), "0:05")
        XCTAssertEqual(Away.countdown(0), "Any moment"); XCTAssertEqual(Away.countdown(-90), "Any moment")
    }
    func testFade() {
        var a = Away(start: 100, until: 400)
        XCTAssertEqual(a.level(100), 0); XCTAssertEqual(a.level(100.3), 0.5, accuracy: 0.01); XCTAssertEqual(a.level(200), 1)
        a.leaving = 200
        XCTAssertEqual(a.level(200), 1); XCTAssertEqual(a.level(200.3), 0.5, accuracy: 0.01); XCTAssertEqual(a.level(201), 0)
        XCTAssertFalse(a.finished(200.3)); XCTAssertTrue(a.finished(201))
        var quick = Away(start: 100, until: 400); quick.leaving = 100.3
        XCTAssertEqual(quick.level(100.3), 0.5, accuracy: 0.01, "coming back early must not jump")
    }
    func testAwayCard() throws {
        let p = Pipeline(); let live = try XCTUnwrap(p.render(jpeg: jpeg(0.8), adjust: .init(), framing: .init()))
        let card = try XCTUnwrap(p.awayCard(behind: live, text: "4:32"))
        XCTAssertLessThan(mean(card), mean(live)); XCTAssertNotNil(p.awayCard(behind: nil, text: "4:32"))
        let half = try XCTUnwrap(p.mix(live, card, 0.5))
        XCTAssertLessThan(mean(half), mean(live)); XCTAssertGreaterThan(mean(half), mean(card))
    }

    func testGainLiftsDimRoomsOnly() {
        func px(_ v: UInt8) -> [UInt8] { [UInt8](repeating: v, count: cells * 4) }
        XCTAssertEqual(Terminal.gain(px(240)), 1); XCTAssertEqual(Terminal.gain(px(100)), 2.35, accuracy: 0.01)
        XCTAssertEqual(Terminal.gain(px(10)), 3); XCTAssertEqual(Terminal.gain(px(0)), 3)
        var lamp = px(100); for i in 0..<200 { lamp[i] = 255 }
        XCTAssertEqual(Terminal.gain(lamp), 2.35, accuracy: 0.01, "one small lamp shouldn't count")
    }

    func testPixelsAreBlocksOfFewColours() throws {
        XCTAssertEqual(Pixels.shade(255, x: 2, y: 1), 255); XCTAssertEqual(Pixels.shade(0, x: 0, y: 0), 0)
        XCTAssertNotEqual(Pixels.shade(127, x: 0, y: 0), Pixels.shade(127, x: 2, y: 1), "dithering mixes two shades")
        for v in 0...255 { let s = Int(Pixels.shade(UInt8(v), x: 1, y: 0)); XCTAssertEqual(s % 17, 0) }
        let grad = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 960, y: 0),
            "inputColor0": CIColor.black, "inputColor1": CIColor.white])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 960, height: 640))
        let j = CIContext().jpegRepresentation(of: grad, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let b = try XCTUnwrap(Pipeline().render(jpeg: j, adjust: .init(), framing: .init(), effect: .pixels))
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(b)!, rb = CVPixelBufferGetBytesPerRow(b)
        func at(_ x: Int, _ y: Int) -> UInt32 { (base + y * rb + x * 4).load(as: UInt32.self) }
        for (x, y) in [(0, 0), (600, 300), (1905, 1065)] {
            for d in 0..<15 { XCTAssertEqual(at(x + d, y + 14), at(x, y)); XCTAssertEqual(at(x + 14, y + d), at(x, y)) }
        }
        XCTAssertLessThan(at(6, 540) & 255, 60); XCTAssertGreaterThan(at(1900, 540) & 255, 200)
    }
}
