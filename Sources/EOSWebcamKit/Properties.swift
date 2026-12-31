import Foundation

public enum CameraProperty: UInt32, CaseIterable, Sendable {
    case shutter = 0xD102, aperture = 0xD101, iso = 0xD103
    case whiteBalance = 0xD109, kelvin = 0xD10A, style = 0xD110
    case autofocus = 0xD1C9

    public var title: String {
        switch self {
        case .shutter: "Shutter"
        case .aperture: "Aperture"
        case .iso: "ISO"
        case .whiteBalance: "White bal."
        case .kelvin: "Kelvin"
        case .style: "Style"
        case .autofocus: "Focus"
        }
    }

    public func label(_ raw: UInt32) -> String {
        if self == .kelvin { return "\(raw) K" }
        return Self.names[self]?[raw] ?? "0x" + String(raw, radix: 16, uppercase: true)
    }

    /// Shutter speeds below 1/30 can't deliver 30 fps, so they're offered only if already in use.
    public func choices(from allowed: [UInt32], current: UInt32?) -> [UInt32] {
        self == .shutter ? allowed.filter { $0 >= 0x60 || $0 == current } : allowed
    }

    /// Exposure codes run in thirds of a stop: 8 per stop, at offsets 0, 3 and 5.
    private static func thirds(_ start: UInt32, _ names: String) -> [UInt32: String] {
        var out = [UInt32: String]()
        for (i, n) in names.split(separator: " ").enumerated() {
            let k = UInt32(i); out[start + (k / 3) * 8 + [0, 3, 5][Int(k % 3)]] = String(n)
        }
        return out
    }

    private static let names: [CameraProperty: [UInt32: String]] = [
        .aperture: thirds(0x08, "1.0 1.1 1.2 1.4 1.6 1.8 2.0 2.2 2.5 2.8 3.2 3.5 4.0 4.5 5.0 5.6 6.3 7.1 8.0 9.0 10 11 13 14 16 18 20 22 25 29 32")
            .mapValues { "f/" + $0 },
        .shutter: thirds(0x10, "30\" 25\" 20\" 15\" 13\" 10\" 8\" 6\" 5\" 4\" 3.2\" 2.5\" 2\" 1.6\" 1.3\" 1\" 0.8\" 0.6\" 0.5\" 0.4\" 0.3\" 1/4 1/5 1/6 1/8 1/10 1/13 1/15 1/20 1/25 1/30 1/40 1/50 1/60 1/80 1/100 1/125 1/160 1/200 1/250 1/320 1/400 1/500 1/640 1/800 1/1000 1/1250 1/1600 1/2000 1/2500 1/3200 1/4000")
            .merging([0x0C: "Bulb"]) { a, _ in a },
        .iso: thirds(0x48, "100 125 160 200 250 320 400 500 640 800 1000 1250 1600 2000 2500 3200 4000 5000 6400 8000 10000 12800")
            .merging([0: "Auto"]) { a, _ in a },
        .whiteBalance: [0: "Auto", 0x17: "Auto (white)", 1: "Daylight", 8: "Shade", 2: "Cloudy", 3: "Tungsten",
                        4: "Fluorescent", 5: "Flash", 6: "Custom", 9: "Kelvin"],
        .style: [0x87: "Auto", 0x81: "Standard", 0x82: "Portrait", 0x83: "Landscape", 0x88: "Fine detail", 0x84: "Neutral",
                 0x85: "Faithful", 0x86: "Mono", 0x21: "User 1", 0x22: "User 2", 0x23: "User 3"],
        .autofocus: [0: "Hold", 1: "Continuous"],
    ]
}
