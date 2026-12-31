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

/// A whole-picture restyle. Only one at a time.
public enum Effect: Equatable, Sendable { case none, pixels, terminal(title: String, status: String) }

public final class Pipeline {
    public static let width = 1920, height = 1080
    /// Leaves a 2.39:1 picture.
    static let barHeight = 138
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private lazy var terminal = Terminal()
    private lazy var backdrop = Backdrop()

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

    public func render(jpeg: Data, adjust a: ImageAdjust, framing f: Framing, effect: Effect = .none) -> CVPixelBuffer? {
        guard let src = CIImage(data: jpeg), src.extent.width > 1, src.extent.height > 1, let out = buffer() else { return nil }
        let r = Crop.rect(source: src.extent.size, zoom: f.zoom, panX: f.panX, panY: f.panY)
        var i = backdrop.blur(src, a.blur, using: ctx).clampedToExtent()
        if a.exposure != 0 { i = i.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure]) }
        if a.warmth != 0 {
            i = i.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + a.warmth * 2500, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        }
        if a.saturation != 0 { i = i.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + a.saturation]) }
        if a.contrast != 0 { i = Self.contrast(i, 1 + a.contrast * 0.4) }
        if a.film > 0, !a.isMono { i = Self.grade(i, a.film) }
        if a.sharpen > 0 { i = i.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.5, kCIInputIntensityKey: a.sharpen * 1.5]) }
        i = i.cropped(to: r.insetBy(dx: -8, dy: -8)).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
        // Shrinks to an exact grid and reads it back, for effects drawn by hand.
        func grid(_ C: Int, _ R: Int) -> [UInt8] {
            let sy = Double(R) / r.height, sx = Double(C) / r.width
            let small = i.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy])
            var px = [UInt8](repeating: 0, count: C * R * 4)
            ctx.render(small, toBitmap: &px, rowBytes: C * 4, bounds: CGRect(x: 0, y: 0, width: C, height: R), format: .RGBA8, colorSpace: Self.sRGB)
            return px
        }
        switch effect {
        case .none: break
        case .pixels:
            i = Self.contrast(i.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.4]), 1.08)
            Pixels.draw(grid(Pixels.width, Pixels.height), into: out)
            return out
        case let .terminal(title, status):
            terminal.draw(grid(Terminal.columns, Terminal.rows), title: title, status: status, mono: a.isMono, into: out)
            return out
        }
        i = i
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: Double(Self.width) / r.width])
        let full = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        if a.film > 0 {
            i = i.cropped(to: full).applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: full.midX, y: full.midY), kCIInputRadiusKey: 1000, kCIInputIntensityKey: a.film * 0.7, "inputFalloff": 0.6])
        }
        if f.bars { i = i.cropped(to: full.insetBy(dx: 0, dy: Double(Self.barHeight))).composited(over: CIImage(color: .black).cropped(to: full)) }
        ctx.render(i, to: out, bounds: CGRect(x: 0, y: 0, width: Self.width, height: Self.height), colorSpace: Self.sRGB)
        return out
    }

    /// Core Image works in linear light, where a small contrast boost turns shadows black. This works on tones as seen.
    private static func contrast(_ i: CIImage, _ k: Double) -> CIImage {
        i.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: k])
            .applyingFilter("CISRGBToneCurveToLinear")
    }

    /// Cools shadows and warms highlights. Black, mid-grey and white stay neutral.
    private static func grade(_ i: CIImage, _ amount: Double) -> CIImage {
        func curve(_ k: Double) -> CIVector { CIVector(x: 0, y: 1 - 2 * k, z: 6 * k, w: -4 * k) }
        return i.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorPolynomial", parameters: [
            "inputRedCoefficients": curve(0.28 * amount), "inputGreenCoefficients": curve(0.04 * amount),
            "inputBlueCoefficients": curve(-0.28 * amount)]).applyingFilter("CISRGBToneCurveToLinear")
    }

    private func fill(_ i: CIImage) -> CVPixelBuffer? {
        guard let b = buffer() else { return nil }
        ctx.render(i, to: b, bounds: CGRect(x: 0, y: 0, width: Self.width, height: Self.height), colorSpace: Self.sRGB)
        return b
    }

    public func mix(_ a: CVPixelBuffer, _ b: CVPixelBuffer, _ level: Double) -> CVPixelBuffer? {
        fill(CIImage(cvPixelBuffer: a).applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: CIImage(cvPixelBuffer: b), kCIInputTimeKey: level]))
    }

    /// The last picture, heavily blurred and dimmed, with a countdown on top.
    public func awayCard(behind: CVPixelBuffer?, text: String) -> CVPixelBuffer? {
        let full = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        let back = behind.map {
            CIImage(cvPixelBuffer: $0).clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 70])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.6]).cropped(to: full)
        } ?? CIImage(color: CIColor(red: 0.17, green: 0.18, blue: 0.21)).cropped(to: full)
        guard let b = fill(back) else { return nil }
        write(on: b) {
            func centred(_ s: String, _ font: NSFont, _ colour: NSColor, _ y: Double) {
                let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour])
                a.draw(at: NSPoint(x: (Double(Self.width) - a.size().width) / 2, y: y))
            }
            centred("Be right back", .systemFont(ofSize: 60, weight: .medium), NSColor(white: 0.88, alpha: 1), 640)
            centred(text, .monospacedDigitSystemFont(ofSize: 190, weight: .semibold), NSColor(srgbRed: 0.97, green: 0.6, blue: 0.29, alpha: 1), 390)
        }
        return b
    }

    private func write(on b: CVPixelBuffer, _ body: () -> Void) {
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Self.width, height: Self.height, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: Self.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        body()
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
