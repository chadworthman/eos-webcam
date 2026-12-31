import CoreImage
import XCTest
@testable import EOSWebcamKit

/// Needs the camera connected, on M, with the app closed: EOS_HARDWARE=1 swift test --filter HardwareTests
final class HardwareTests: XCTestCase {
    final class Box: @unchecked Sendable {
        let lock = NSLock(); var props = Camera.Properties(), frames = 0, streaming = false
        func on<T>(_ f: (Box) -> T) -> T { lock.withLock { f(self) } }
    }
    @MainActor func testEveryControlWritesAndRestores() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EOS_HARDWARE"] == "1")
        let cam = Camera(), box = Box()
        cam.onFrame = { _ in box.on { $0.frames += 1 } }
        cam.onProperties = { p in box.on { $0.props = p } }
        cam.onState = { s in if case .streaming = s { box.on { $0.streaming = true } } }
        cam.start()
        for _ in 0..<40 where box.on({ $0.frames }) < 5 { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertTrue(box.on { $0.streaming })
        let start = box.on { $0.props }
        func read(_ p: CameraProperty, is v: UInt32) async throws -> Bool {
            for _ in 0..<15 { if box.on({ $0.props.values[p.rawValue] }) == v { return true }; try await Task.sleep(for: .milliseconds(100)) }
            return false
        }
        for p in CameraProperty.allCases {
            guard let old = start.values[p.rawValue], let list = start.allowed[p.rawValue], !list.isEmpty else { print("HW \(p) not offered"); continue }
            let new = try XCTUnwrap(p.choices(from: list, current: old).first { $0 != old })
            let wrote = await cam.write(p, new); let changed = try await read(p, is: new)
            let back = await cam.write(p, old); let restored = try await read(p, is: old)
            print("HW \(p) \(p.label(old)) -> \(p.label(new)): write \(wrote) read \(changed) restore \(back && restored)")
            XCTAssertTrue(wrote && changed && back && restored, "\(p)")
        }
        let n = box.on { $0.frames }; try await Task.sleep(for: .seconds(4))
        print("HW fps", Double(box.on { $0.frames } - n) / 4)
        await cam.stop()
    }

    /// Point the camera at something with detail.
    @MainActor func testFocusPullBlursAndRecovers() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EOS_HARDWARE"] == "1")
        let cam = Camera(), box = Box(), began = Date(), ci = CIContext()
        nonisolated(unsafe) var log = [(Double, Double)]()
        cam.onFrame = { j in
            guard let i = CIImage(data: j) else { return }
            // Contrast between nearby pixels in the middle of the frame. Falls sharply when out of focus.
            let W = 480, H = 320
            var p = [UInt8](repeating: 0, count: W * H)
            ci.render(i, toBitmap: &p, rowBytes: W, bounds: CGRect(x: 240, y: 160, width: W, height: H), format: .L8,
                      colorSpace: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
            var sum = 0.0
            for y in stride(from: 4, to: H - 4, by: 2) { for x in stride(from: 4, to: W - 4, by: 2) {
                let k = y * W + x
                let v = 4 * Double(p[k]) - Double(p[k - 3]) - Double(p[k + 3]) - Double(p[k - 3 * W]) - Double(p[k + 3 * W])
                sum += v * v
            } }
            box.on { $0.frames += 1; log.append((-began.timeIntervalSinceNow, sum / Double((W - 8) * (H - 8) / 4))) }
        }
        cam.onProperties = { p in box.on { $0.props = p } }
        cam.start()
        for _ in 0..<40 where box.on({ $0.frames }) < 30 { try await Task.sleep(for: .milliseconds(250)) }
        try await Task.sleep(for: .seconds(1))
        let before = box.on { $0.props.values[0xD1C9] }, t0 = -began.timeIntervalSinceNow
        let out = await cam.pullFocus(out: true); let t1 = -began.timeIntervalSinceNow
        let twice = await cam.pullFocus(out: true)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(box.on { $0.props.values[0xD1C9] }, before, "the temporary setting must not leak out")
        let other: UInt32 = before == 1 ? 0 : 1
        _ = await cam.write(.autofocus, other); try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(box.on { $0.props.values[0xD1C9] }, other)
        _ = await cam.write(.autofocus, before ?? 1)
        let t2 = -began.timeIntervalSinceNow
        let back = await cam.pullFocus(out: false); let t3 = -began.timeIntervalSinceNow
        try await Task.sleep(for: .seconds(2.5)); let t4 = -began.timeIntervalSinceNow
        XCTAssertTrue(out && back); XCTAssertFalse(twice)
        XCTAssertEqual(box.on { $0.props.values[0xD1C9] }, before)
        await cam.stop()
        func mean(_ a: Double, _ b: Double) -> Double { let v = log.filter { $0.0 >= a && $0.0 < b }.map(\.1); return v.reduce(0, +) / Double(max(1, v.count)) }
        let sharp = mean(t0 - 0.8, t0), blurred = mean(t1 + 0.4, t2), after = mean(t4 - 0.8, t4)
        print(String(format: "HW pull sharp %.1f blurred %.1f after %.1f | out %.2fs in %.2fs fps %.1f", sharp, blurred, after, t1 - t0, t3 - t2, Double(log.filter { $0.0 >= t0 && $0.0 < t3 }.count) / (t3 - t0)))
        print("HW curve", stride(from: t0 - 0.2, to: t4, by: 0.2).map { String(format: "%.0f", mean($0, $0 + 0.2)) }.joined(separator: " "))
        try XCTSkipIf(sharp < 20, "Nothing detailed in view, so blur can't be judged")
        XCTAssertLessThan(blurred, sharp * 0.7); XCTAssertGreaterThan(after, sharp * 0.8)
    }
}
