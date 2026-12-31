import XCTest
@testable import EOSWebcamKit

final class SettingsTests: XCTestCase {
    func testLabels() {
        XCTAssertEqual(CameraProperty.iso.label(0), "Auto")
        XCTAssertEqual(CameraProperty.iso.label(0x48), "100")
        XCTAssertEqual(CameraProperty.iso.label(0x60), "800")
        XCTAssertEqual(CameraProperty.iso.label(0x80), "12800")
        XCTAssertEqual(CameraProperty.aperture.label(0x30), "f/5.6")
        XCTAssertEqual(CameraProperty.shutter.label(0x0C), "Bulb")
        XCTAssertEqual(CameraProperty.shutter.label(0x68), "1/60")
        XCTAssertEqual(CameraProperty.shutter.label(0x70), "1/125")
        XCTAssertEqual(CameraProperty.shutter.label(0x98), "1/4000")
        XCTAssertEqual(CameraProperty.kelvin.label(5200), "5200 K")
        XCTAssertEqual(CameraProperty.iso.label(0xAB), "0xAB")
    }
    func testShutterMenuHidesSpeedsTooSlowForVideo() {
        XCTAssertEqual(CameraProperty.shutter.choices(from: [0x0C, 0x10, 0x5D, 0x60, 0x68], current: 0x60), [0x60, 0x68])
        XCTAssertEqual(CameraProperty.shutter.choices(from: [0x0C, 0x5D, 0x68], current: 0x5D), [0x5D, 0x68])
        XCTAssertEqual(CameraProperty.iso.choices(from: [0, 0x48], current: 0), [0, 0x48])
    }
    func testPresetSkipsUnavailable() {
        let p = Preset(name: "x", camera: [0xD101: 0x18, 0xD103: 0x60, 0xD102: 0x68], adjust: .init(), framing: .init())
        let plan = p.plan(allowed: [0xD101: [0x2B], 0xD103: [0, 0x60]])
        XCTAssertEqual(plan.write.map(\.1), [0x60])
        XCTAssertEqual(plan.skipped, [.aperture, .shutter])
    }
    func testCallPreset() {
        let c = Preset.call(allowed: [0xD101: [0x2B, 0x30]]).camera
        XCTAssertEqual(c, [0xD101: 0x2B, 0xD102: 0x68, 0xD103: 0, 0xD1C9: 1])
    }
    func testDefaultsCoverEveryControl() {
        let d = Preset.defaults(allowed: [0xD101: [0x2B, 0x30]])
        XCTAssertEqual(d.camera, [0xD101: 0x2B, 0xD102: 0x68, 0xD103: 0, 0xD109: 0, 0xD110: 0x87, 0xD1C9: 1])
        XCTAssertEqual(d.adjust, ImageAdjust()); XCTAssertEqual(d.framing, Framing())
    }
    func testCinematicKeepsYourExposureAndFraming() {
        var a = ImageAdjust(); a.exposure = 1; var f = Framing(); f.zoom = 1.5; f.mirrorPreview = false
        let c = Preset.cinematic(allowed: [0xD101: [0x2B]], adjust: a, framing: f)
        XCTAssertEqual(c.camera, [0xD101: 0x2B, 0xD102: 0x65, 0xD103: 0, 0xD1C9: 1])
        XCTAssertEqual(c.adjust.exposure, 1); XCTAssertEqual(c.framing.zoom, 1.5); XCTAssertFalse(c.framing.mirrorPreview)
        XCTAssertEqual(c.framing.rate, 24); XCTAssertTrue(c.framing.bars); XCTAssertGreaterThan(c.adjust.film, 0)
    }
    func testStoreRoundTrip() {
        let name = "eos-test-\(UUID())"; let d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        var a = ImageAdjust(); a.warmth = 0.3; var f = Framing(); f.zoom = 2; f.rate = 24
        let s = SettingsStore(d); XCTAssertEqual(s.adjust, ImageAdjust())
        s.adjust = a; s.framing = f; s.presets = [Preset(name: "Desk", camera: [0xD103: 0x60], adjust: a, framing: f)]
        let t = SettingsStore(d)
        XCTAssertEqual(t.adjust, a); XCTAssertEqual(t.framing, f); XCTAssertEqual(t.presets, s.presets)
        d.set(Data([1, 2]), forKey: "adjust"); XCTAssertEqual(SettingsStore(d).adjust, ImageAdjust())
    }
}

final class UndoTests: XCTestCase {
    func testRestoresOnlyWhatAutoChangedAndYouHaventTouched() {
        var u = AutoUndo()
        u.record(.iso, from: 0x60, to: 0); u.record(.shutter, from: 0x70, to: 0x68); u.record(.aperture, from: 0x40, to: 0x40)
        u.recordExposure(from: 0.2, to: 0.65)
        let r = u.restore(current: [0xD103: 0x58, 0xD102: 0x68, 0xD101: 0x40], exposure: 0.65)
        XCTAssertEqual(r.camera, [0xD102: 0x70]); XCTAssertEqual(r.exposure, 0.2)
        XCTAssertNil(u.restore(current: [:], exposure: 0.9).exposure)
    }
    func testSecondAutoKeepsTheOriginal() {
        var u = AutoUndo(); XCTAssertTrue(u.isEmpty)
        u.record(.shutter, from: 0x70, to: 0x68); u.record(.shutter, from: 0x68, to: 0x60)
        u.recordExposure(from: 0.2, to: 0.5); u.recordExposure(from: 0.5, to: 0.7)
        let r = u.restore(current: [0xD102: 0x60], exposure: 0.7)
        XCTAssertEqual(r.camera, [0xD102: 0x70]); XCTAssertEqual(r.exposure, 0.2)
    }
    func testAutoAfterAManualChangeUndoesToThatChange() {
        var u = AutoUndo()
        u.record(.shutter, from: 0x70, to: 0x68); u.record(.shutter, from: 0x78, to: 0x60)
        XCTAssertEqual(u.restore(current: [0xD102: 0x60], exposure: 0).camera, [0xD102: 0x78])
    }
    func testOlderSavedDataStillLoads() throws {
        let f = try JSONDecoder().decode(Framing.self, from: Data(#"{"zoom":2}"#.utf8))
        XCTAssertEqual(f.zoom, 2); XCTAssertEqual(f.rate, 30)
        XCTAssertEqual(try JSONDecoder().decode(ImageAdjust.self, from: Data(#"{"warmth":0.5}"#.utf8)).warmth, 0.5)
    }
}
