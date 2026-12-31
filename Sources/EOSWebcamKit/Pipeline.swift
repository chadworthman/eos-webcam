import AppKit
import CoreImage
import CoreVideo

public enum Crop {
    public static func rect(source s: CGSize, zoom: Double, panX: Double, panY: Double) -> CGRect {
        let full = min(s.width, s.height * 16 / 9)
        let w = full / max(1, zoom), h = w * 9 / 16
        func clamp(_ v: Double) -> Double { min(1, max(-1, v)) }
        return CGRect(x: (s.width - w) / 2 * (1 + clamp(panX)), y: (s.height - h) / 2 * (1 + clamp(panY)), width: w, height: h)
    }

    /// Drag is a fraction of the preview size, right and up positive. The picture follows the pointer.
    public static func pan(from p: CGPoint, drag: CGSize, source s: CGSize, zoom: Double) -> CGPoint {
        let r = rect(source: s, zoom: zoom, panX: 0, panY: 0)
        func move(_ v: Double, _ frac: Double, _ size: Double, _ total: Double) -> Double {
            let room = (total - size) / 2
            return room < 0.5 ? 0 : min(1, max(-1, v - frac * size / room))
        }
        return CGPoint(x: move(p.x, drag.width, r.width, s.width), y: move(p.y, drag.height, r.height, s.height))
    }
}

/// Lowers the frame rate by dropping frames, keeping the spacing as even as the source allows.
public struct RateGate {
    let rate: Int
    private var next = -Double.infinity
    public init(rate: Int) { self.rate = rate }
    public mutating func admit(_ t: Double) -> Bool {
        if rate >= 30 { return true }
        guard t + 0.008 >= next else { return false }
        let step = 1 / Double(rate)
        next = t - next > step ? t + step : next + step
        return true
    }
}

public final class Pipeline {
    public static let width = 1920, height = 1080
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?

    public init() {
        let a: [CFString: Any] = [
            kCVPixelBufferWidthKey: Self.width, kCVPixelBufferHeightKey: Self.height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](), kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
    }

    private func buffer() -> CVPixelBuffer? {
        guard let pool else { return nil }
        var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); return b
    }

    public func render(jpeg: Data, adjust a: ImageAdjust, framing f: Framing) -> CVPixelBuffer? {
        guard let src = CIImage(data: jpeg), src.extent.width > 1, src.extent.height > 1, let out = buffer() else { return nil }
        let r = Crop.rect(source: src.extent.size, zoom: f.zoom, panX: f.panX, panY: f.panY)
        var i = src.clampedToExtent()
        if a.exposure != 0 { i = i.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure]) }
        if a.warmth != 0 {
            i = i.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + a.warmth * 2500, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        }
        if a.contrast != 0 || a.saturation != 0 {
            i = i.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1 + a.contrast * 0.4, kCIInputSaturationKey: 1 + a.saturation])
        }
        if a.sharpen > 0 { i = i.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.5, kCIInputIntensityKey: a.sharpen * 1.5]) }
        i = i.cropped(to: r.insetBy(dx: -8, dy: -8))
            .transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: Double(Self.width) / r.width])
        ctx.render(i, to: out, bounds: CGRect(x: 0, y: 0, width: Self.width, height: Self.height), colorSpace: Self.sRGB)
        return out
    }

    /// Plain message shown to callers when there's no picture.
    public func card(_ text: String) -> CVPixelBuffer? {
        guard let b = buffer() else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Self.width, height: Self.height, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: Self.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.setFillColor(CGColor(srgbRed: 0.17, green: 0.18, blue: 0.21, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 56, weight: .medium), .foregroundColor: NSColor(white: 0.85, alpha: 1)])
        s.draw(at: NSPoint(x: (Double(Self.width) - s.size().width) / 2, y: (Double(Self.height) - s.size().height) / 2))
        return b
    }
}
