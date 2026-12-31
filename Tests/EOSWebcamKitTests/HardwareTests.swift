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
}
