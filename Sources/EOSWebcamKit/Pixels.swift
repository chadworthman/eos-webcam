import CoreVideo

/// Redraws the picture like a mid-90s 32-bit console game: big pixels, few colours, ordered dithering.
/// The real thing used 5 bits a channel. 4 makes the dithering survive call compression.
enum Pixels {
    static let width = 128, height = 72
    private static let size = Pipeline.width / width
    /// The 4x4 pattern the PlayStation adds before cutting down its colours.
    private static let pattern = [-4, 0, -3, 1, 2, -2, 3, -1, -3, 1, -4, 0, 3, -1, 2, -2]

    static func shade(_ v: UInt8, x: Int, y: Int) -> UInt8 {
        UInt8(min(255, max(0, Int(v) + pattern[(y & 3) * 4 + (x & 3)] * 2)) / 16 * 17)
    }

    /// `rgba` is `width` x `height`, top row first.
    static func draw(_ rgba: [UInt8], into b: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let base = CVPixelBufferGetBaseAddress(b)!, stride = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<height {
            let row = base + y * size * stride
            let out = row.assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let i = (y * width + x) * 4
                func c(_ k: Int) -> UInt32 { UInt32(shade(rgba[i + k], x: x, y: y)) }
                let px = 0xFF00_0000 | c(0) << 16 | c(1) << 8 | c(2)
                for n in 0..<size { out[x * size + n] = px }
            }
            for n in 1..<size { memcpy(row + n * stride, row, Pipeline.width * 4) }
        }
    }
}
