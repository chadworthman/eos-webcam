import XCTest
import CoreImage
@testable import EOSWebcamKit

final class PipelineTests: XCTestCase {
    let src = CGSize(width: 960, height: 640)
    func testCrop() {
        XCTAssertEqual(Crop.rect(source: src, zoom: 1, panX: 0, panY: 0), CGRect(x: 0, y: 50, width: 960, height: 540))
        XCTAssertEqual(Crop.rect(source: src, zoom: 2, panX: 0, panY: 0), CGRect(x: 240, y: 185, width: 480, height: 270))
        XCTAssertEqual(Crop.rect(source: src, zoom: 2, panX: 5, panY: -5), CGRect(x: 480, y: 0, width: 480, height: 270))
        XCTAssertEqual(Crop.rect(source: src, zoom: 0.2, panX: 0, panY: 0).width, 960)
    }
    func testDragMovesPictureWithPointer() {
        let p = Crop.pan(from: CGPoint.zero, drag: CGSize(width: 0.25, height: 0), source: src, zoom: 2)
        XCTAssertEqual(p.x, -0.5, accuracy: 0.001)
        XCTAssertEqual(Crop.pan(from: .zero, drag: CGSize(width: 0.5, height: 0), source: src, zoom: 1).x, 0)
        XCTAssertEqual(Crop.pan(from: .zero, drag: CGSize(width: -9, height: 0), source: src, zoom: 2).x, 1)
    }
    func testRateGate() {
        for rate in [30, 24, 15] {
            var g = RateGate(rate: rate); var n = 0
            for i in 0..<300 { if g.admit(Double(i) / 30 + (i % 2 == 0 ? 0.003 : -0.003)) { n += 1 } }
            XCTAssertEqual(Double(n) / 10, Double(rate), accuracy: 1)
        }
        var g = RateGate(rate: 15); XCTAssertTrue(g.admit(0)); XCTAssertTrue(g.admit(100)); XCTAssertFalse(g.admit(100.033))
    }
    func jpeg(_ v: CGFloat = 0.5) -> Data {
        let i = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(origin: .zero, size: src))
        return CIContext().jpegRepresentation(of: i, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
    }
    func centre(_ b: CVPixelBuffer) -> (b: Int, g: Int, r: Int) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self) + 540 * CVPixelBufferGetBytesPerRow(b) + 960 * 4
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
    func testRenderNeutralAndSize() throws {
        let b = try XCTUnwrap(Pipeline().render(jpeg: jpeg(), adjust: .init(), framing: .init()))
        XCTAssertEqual(CVPixelBufferGetWidth(b), 1920); XCTAssertEqual(CVPixelBufferGetHeight(b), 1080)
        let c = centre(b); for v in [c.r, c.g, c.b] { XCTAssertEqual(Double(v), 128, accuracy: 3) }
    }
    func testAdjustDirections() throws {
        let p = Pipeline(); var w = ImageAdjust(); w.warmth = 0.5; var e = ImageAdjust(); e.exposure = 1
        let warm = centre(try XCTUnwrap(p.render(jpeg: jpeg(), adjust: w, framing: .init())))
        XCTAssertGreaterThan(warm.r, warm.b + 5)
        XCTAssertGreaterThan(centre(try XCTUnwrap(p.render(jpeg: jpeg(), adjust: e, framing: .init()))).g, 160)
    }
    func testContrastKeepsShadows() throws {
        var a = ImageAdjust(); a.contrast = 0.5
        let dark = centre(try XCTUnwrap(Pipeline().render(jpeg: jpeg(0.2), adjust: a, framing: .init()))).g
        XCTAssertGreaterThan(dark, 25); XCTAssertLessThan(dark, 48)
        XCTAssertGreaterThan(centre(try XCTUnwrap(Pipeline().render(jpeg: jpeg(0.8), adjust: a, framing: .init()))).g, 210)
        // Dithering mixes shades, so judge an area rather than one pixel.
        let b = try XCTUnwrap(Pipeline().render(jpeg: jpeg(0.13), adjust: .init(), framing: .init(), effect: .pixels))
        XCTAssertGreaterThan(try XCTUnwrap(AutoTune.brightness(CIImage(cvPixelBuffer: b), in: CGRect(x: 600, y: 300, width: 600, height: 480))), 0.08)
    }
    func testFilmCoolsShadowsAndWarmsHighlights() throws {
        var a = ImageAdjust(); a.film = 1
        func see(_ v: CGFloat) throws -> (b: Int, g: Int, r: Int) { centre(try XCTUnwrap(Pipeline().render(jpeg: jpeg(v), adjust: a, framing: .init()))) }
        let dark = try see(0.25), mid = try see(0.5), bright = try see(0.78)
        XCTAssertGreaterThan(dark.b, dark.r + 10); XCTAssertGreaterThan(bright.r, bright.b + 10)
        XCTAssertLessThan(abs(mid.r - mid.b), 6)
        a.saturation = -1; let mono = try see(0.25); XCTAssertLessThan(abs(mono.r - mono.b), 4)
    }
    func testBarsLeaveWidescreen() throws {
        var f = Framing(); f.bars = true
        let b = try XCTUnwrap(Pipeline().render(jpeg: jpeg(), adjust: .init(), framing: f))
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        func row(_ y: Int) -> UInt8 { (CVPixelBufferGetBaseAddress(b)! + y * CVPixelBufferGetBytesPerRow(b) + 3840).load(as: UInt8.self) }
        XCTAssertEqual([row(0), row(136), row(1079), row(943)], [0, 0, 0, 0]); XCTAssertGreaterThan(row(140), 110); XCTAssertGreaterThan(row(939), 110)
    }
    func testBackdropKeepsThePersonAndTheirColourOutOfTheRoom() throws {
        let all = CGRect(origin: .zero, size: src), body = CGRect(x: 360, y: 0, width: 240, height: 640)
        func fill(_ r: CGFloat, _ g: CGFloat, _ rect: CGRect) -> CIImage { CIImage(color: CIColor(red: r, green: g, blue: 0)).cropped(to: rect) }
        let scene = fill(1, 0, body).composited(over: fill(0, 1, all))
        let mask = CIImage(color: .white).cropped(to: body).composited(over: CIImage(color: .black).cropped(to: all))
        let out = Backdrop.blur(scene, 1, person: mask)
        XCTAssertEqual(out.extent, all)
        func at(_ x: Int) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 4)
            CIContext().render(out, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: 320, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return p
        }
        XCTAssertGreaterThan(at(480)[0], 245); XCTAssertLessThan(at(480)[1], 10)
        XCTAssertGreaterThan(at(352)[1], 235); XCTAssertLessThan(at(352)[0], 25, "no red glow beside the person")
    }
    func testBlurWithNobodyInView() throws {
        var a = ImageAdjust(); a.blur = 1
        XCTAssertEqual(Double(centre(try XCTUnwrap(Pipeline().render(jpeg: jpeg(), adjust: a, framing: .init()))).g), 128, accuracy: 4)
    }
    func testCorruptJPEG() {
        XCTAssertNil(Pipeline().render(jpeg: Data([0xFF, 0xD8, 1, 2]), adjust: .init(), framing: .init()))
        XCTAssertNil(Pipeline().render(jpeg: Data(), adjust: .init(), framing: .init()))
    }
    func testCard() { XCTAssertNotNil(Pipeline().card("Camera disconnected")) }

    func testSaturationDownIsMonochrome() throws {
        let red = CIContext().jpegRepresentation(of: CIImage(color: CIColor(red: 0.8, green: 0.3, blue: 0.2)).cropped(to: CGRect(origin: .zero, size: src)),
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        var a = ImageAdjust(); XCTAssertFalse(a.isMono); a.saturation = -1; XCTAssertTrue(a.isMono)
        let m = centre(try XCTUnwrap(Pipeline().render(jpeg: red, adjust: a, framing: .init())))
        XCTAssertLessThan(max(m.r, m.g, m.b) - min(m.r, m.g, m.b), 4)
    }
}
