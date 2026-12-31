import Foundation

/// All zero means untouched. Exposure is in stops; the rest run -1...1 (sharpen, film and blur 0...1).
public struct ImageAdjust: Codable, Equatable, Sendable {
    public var exposure = 0.0, contrast = 0.0, saturation = 0.0, warmth = 0.0, sharpen = 0.0, film = 0.0, blur = 0.0
    /// Saturation all the way down.
    public var isMono: Bool { saturation <= -0.99 }
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? 0 }
        exposure = try v(.exposure); contrast = try v(.contrast); saturation = try v(.saturation)
        warmth = try v(.warmth); sharpen = try v(.sharpen); film = try v(.film); blur = try v(.blur)
    }
}

/// Pan runs -1...1 across whatever room the crop leaves.
public struct Framing: Codable, Equatable, Sendable {
    public var zoom = 1.0, panX = 0.0, panY = 0.0, mirrorPreview = true, rate = 30, bars = false
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        panX = try c.decodeIfPresent(Double.self, forKey: .panX) ?? 0
        panY = try c.decodeIfPresent(Double.self, forKey: .panY) ?? 0
        mirrorPreview = try c.decodeIfPresent(Bool.self, forKey: .mirrorPreview) ?? true
        rate = try c.decodeIfPresent(Int.self, forKey: .rate) ?? 30
        bars = try c.decodeIfPresent(Bool.self, forKey: .bars) ?? false
    }
}

public struct Preset: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var camera: [UInt32: UInt32]
    public var adjust: ImageAdjust
    public var framing: Framing
    public var id: String { name }

    public init(name: String, camera: [UInt32: UInt32], adjust: ImageAdjust, framing: Framing) {
        self.name = name; self.camera = camera; self.adjust = adjust; self.framing = framing
    }

    /// Splits the preset into what this lens and mode accept, and what they don't.
    public func plan(allowed: [UInt32: [UInt32]]) -> (write: [(CameraProperty, UInt32)], skipped: [CameraProperty]) {
        var write = [(CameraProperty, UInt32)](), skipped = [CameraProperty]()
        for p in CameraProperty.allCases.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let v = camera[p.rawValue] else { continue }
            if p == .kelvin, let wb = camera[CameraProperty.whiteBalance.rawValue], wb != 9 { continue }
            if allowed[p.rawValue]?.contains(v) == true { write.append((p, v)) } else { skipped.append(p) }
        }
        return (write, skipped)
    }

    /// 1/60, widest aperture, auto ISO, continuous focus.
    public static func call(allowed: [UInt32: [UInt32]]) -> Preset {
        var c: [UInt32: UInt32] = [0xD102: 0x68, 0xD103: 0, 0xD1C9: 1]
        c[0xD101] = allowed[0xD101]?.min()
        return Preset(name: "Call", camera: c, adjust: .init(), framing: .init())
    }

    /// Film motion (24 fps at 1/50), widest aperture, graded colour, blurred background, widescreen. Keeps the user's exposure, sharpening and framing.
    public static func cinematic(allowed: [UInt32: [UInt32]], adjust: ImageAdjust, framing: Framing) -> Preset {
        var p = call(allowed: allowed); p.name = "Cinematic"
        p.camera[CameraProperty.shutter.rawValue] = 0x65
        p.adjust = adjust; p.framing = framing
        p.adjust.film = 0.7; p.adjust.contrast = 0.1; p.adjust.saturation = -0.1; p.adjust.warmth = 0.05; p.adjust.blur = 0.5
        p.framing.rate = 24; p.framing.bars = true
        return p
    }

    /// Everything back to standard: the Call settings, plus auto white balance and picture style.
    public static func defaults(allowed: [UInt32: [UInt32]]) -> Preset {
        var p = call(allowed: allowed); p.name = "Default"
        p.camera[CameraProperty.whiteBalance.rawValue] = 0; p.camera[CameraProperty.style.rawValue] = 0x87
        return p
    }
}

public final class SettingsStore {
    private let d: UserDefaults
    public init(_ d: UserDefaults = .standard) { self.d = d }
    private func get<T: Decodable>(_ k: String, _ fallback: T) -> T {
        d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
    }
    private func set<T: Encodable>(_ k: String, _ v: T) { d.set(try? JSONEncoder().encode(v), forKey: k) }
    public var adjust: ImageAdjust { get { get("adjust", .init()) } set { set("adjust", newValue) } }
    public var framing: Framing { get { get("framing", .init()) } set { set("framing", newValue) } }
    public var presets: [Preset] { get { get("presets", []) } set { set("presets", newValue) } }
}
