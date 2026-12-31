import CoreImage
import Foundation
import Vision

/// Judges how bright the picture is where it matters, and works out what to change.
public enum AutoTune {
    public struct Reading: Equatable, Sendable {
        public var brightness: Double, face: Bool
        public init(brightness: Double, face: Bool) { self.brightness = brightness; self.face = face }
    }
    private static let ctx = CIContext()

    /// Uses the largest face if there is one, otherwise the middle of the frame.
    public static func measure(_ jpeg: Data) -> Reading? {
        guard let i = CIImage(data: jpeg), i.extent.width > 1 else { return nil }
        let e = i.extent
        let find = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(ciImage: i).perform([find])
        let face = find.results?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
        let area = face.map { VNImageRectForNormalizedRect($0.insetBy(dx: $0.width * 0.15, dy: $0.height * 0.15), Int(e.width), Int(e.height)) }
            ?? CGRect(x: e.width * 0.35, y: e.height * 0.3, width: e.width * 0.3, height: e.height * 0.4)
        return brightness(i, in: area).map { Reading(brightness: $0, face: face != nil) }
    }

    static func brightness(_ i: CIImage, in r: CGRect) -> Double? {
        let avg = i.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var p = [UInt8](repeating: 0, count: 4)
        ctx.render(avg, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (0.2126 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.0722 * Double(p[2])) / 255
    }

    /// Stops of light the picture is short of (positive) or over (negative).
    public static func stops(_ r: Reading) -> Double {
        2.2 * log2((r.face ? 0.54 : 0.46) / max(0.01, r.brightness))
    }

    /// Codes run 8 per stop; higher is faster. Never goes slower than 1/30, so the frame rate holds.
    public static func shutter(from now: UInt32, stops: Double, allowed: [UInt32]) -> UInt32 {
        guard abs(stops) > 0.4 else { return now }
        let want = Double(now) - stops * 8
        return allowed.filter { $0 >= 0x60 }.min { abs(Double($0) - want) < abs(Double($1) - want) } ?? now
    }

    /// Finishing touch made on the Mac. Kept to one stop, as more brings out noise.
    public static func trim(_ stops: Double) -> Double { (min(1, max(-1, stops)) * 20).rounded() / 20 }
}
