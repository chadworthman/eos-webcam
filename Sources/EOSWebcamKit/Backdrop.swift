import CoreImage
import Vision

/// Finds the person and blurs everything else, like a faster lens would.
final class Backdrop {
    // Kept between frames: Vision uses the last few to steady the outline.
    private let request: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let handler = VNSequenceRequestHandler()

    /// Finding the person needs far less detail than the picture has, and a small copy takes a third less time.
    private let small: CVPixelBuffer? = {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, 512, 288, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
        return b
    }()

    /// `amount` runs 0...1. With nobody in view the whole picture blurs.
    func blur(_ i: CIImage, _ amount: Double, using ctx: CIContext) -> CIImage {
        guard amount > 0, let small else { return i }
        let e = i.extent
        ctx.render(i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: 512 / e.width, y: 288 / e.height)), to: small)
        guard (try? handler.perform([request], on: small)) != nil, let found = request.results?.first else { return i }
        return Self.blur(i, amount, person: CIImage(cvPixelBuffer: found.pixelBuffer))
    }

    static func blur(_ i: CIImage, _ amount: Double, person small: CIImage) -> CIImage {
        let e = i.extent
        let mask = small.transformed(by: CGAffineTransform(scaleX: e.width / small.extent.width, y: e.height / small.extent.height))
        // Cut the person out first, so their outline doesn't glow into the room, then fill the gap from what's around it.
        let clear = CIImage(color: .clear).cropped(to: e)
        let room = clear.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: i, kCIInputMaskImageKey: mask])
        // Blurred at half size: there is no fine detail left to lose.
        let radius = amount * e.width / 100
        let soft = room.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)).clampedToExtent().applyingFilter("CIDiscBlur", parameters: [kCIInputRadiusKey: radius])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius / 4])
            .transformed(by: CGAffineTransform(scaleX: 2, y: 2)).cropped(to: e).unpremultiplyingAlpha().settingAlphaOne(in: e)
        return i.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: soft, kCIInputMaskImageKey: mask]).cropped(to: e)
    }
}
