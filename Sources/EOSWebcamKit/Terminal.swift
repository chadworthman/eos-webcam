import AppKit
import CoreText

/// Redraws the picture as coloured text in a box, terminal style.
final class Terminal {
    static let columns = 128, rows = 36
    private static let cellW = Pipeline.width / columns, cellH = Pipeline.height / rows
    private static let ramp = Array(" .,:;i1tfLCG08@")
    private static let ink: (UInt8, UInt8, UInt8) = (225, 229, 236)
    private var gain = 1.0
    private var glyphs = [Character: [UInt8]]()

    static func text(luma: [UInt8], title: String, status: String) -> [[Character]] {
        var t = (0..<rows).map { r in (0..<columns).map { c in ramp[Int(luma[r * columns + c]) * (ramp.count - 1) / 255] } }
        func edge(_ l: Character, _ s: String, _ r: Character) -> [Character] {
            let label = s.isEmpty ? [] : Array(" " + s.prefix(columns - 8) + " ")
            return [l, "─"] + label + Array(repeating: "─", count: columns - 3 - label.count) + [r]
        }
        t[0] = edge("╭", title, "╮"); t[rows - 1] = edge("╰", status, "╯")
        for r in 1..<(rows - 1) { t[r][0] = "│"; t[r][columns - 1] = "│" }
        return t
    }

    /// How much to brighten so that dim rooms still use the full range of characters. Ignores the brightest 3%.
    static func gain(_ rgba: [UInt8]) -> Double {
        var seen = [Int](repeating: 0, count: 256)
        for i in stride(from: 0, to: rgba.count, by: 4) { seen[Int(max(rgba[i], rgba[i + 1], rgba[i + 2]))] += 1 }
        var left = rgba.count / 4 * 3 / 100, top = 255
        while top > 0, left >= seen[top] { left -= seen[top]; top -= 1 }
        return min(3, max(1, 235 / Double(max(1, top))))
    }

    /// `rgba` is one pixel per character cell, top row first.
    func draw(_ raw: [UInt8], title: String, status: String, mono: Bool = false, into b: CVPixelBuffer) {
        let C = Self.columns, W = Self.cellW, H = Self.cellH
        gain += (Self.gain(raw) - gain) * 0.1 // Eases over about half a second, so it never flickers.
        let g = gain, line: (UInt8, UInt8, UInt8) = mono ? (170, 174, 182) : (247, 154, 75)
        // The curve lifts shadows, since thin characters already look darker than the picture they replace.
        let lift = (0..<256).map { UInt8(255 * pow(min(1, Double($0) * g / 255), 0.7)) }
        let rgba = raw.map { lift[Int($0)] }
        let luma = (0..<(C * Self.rows)).map { i in
            UInt8((Int(rgba[i * 4]) * 54 + Int(rgba[i * 4 + 1]) * 183 + Int(rgba[i * 4 + 2]) * 19) >> 8)
        }
        let text = Self.text(luma: luma, title: title, status: status)
        let masks = text.map { $0.map(glyph) }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let base = UInt(bitPattern: CVPixelBufferGetBaseAddress(b)!), stride = CVPixelBufferGetBytesPerRow(b)
        rgba.withUnsafeBufferPointer { px in
            nonisolated(unsafe) let px = px
            DispatchQueue.concurrentPerform(iterations: Self.rows) { r in
                let top = UnsafeMutablePointer<UInt8>(bitPattern: base)! + r * H * stride
                for c in 0..<C {
                    let i = (r * C + c) * 4
                    let frame = r == 0 || r == Self.rows - 1 || c == 0 || c == C - 1
                    let label = frame && !"╭─╮│╰╯".contains(text[r][c])
                    let (fr, fg, fb) = label ? Self.ink : frame ? line : (px[i], px[i + 1], px[i + 2])
                    // A dim wash of the colour behind each letter keeps faces readable after call apps compress it.
                    func wash(_ v: UInt8) -> Int { frame ? 28 : 18 + Int(v) * 3 / 10 }
                    let (br, bg, bb) = (wash(fr), wash(fg), wash(fb))
                    let (dr, dg, db) = (Int(fr) - br, Int(fg) - bg, Int(fb) - bb)
                    masks[r][c].withUnsafeBufferPointer { m in
                        for y in 0..<H {
                            var p = top + y * stride + c * W * 4
                            for x in 0..<W {
                                let a = Int(m[y * W + x])
                                p[0] = UInt8(truncatingIfNeeded: bb + (db * a) / 255)
                                p[1] = UInt8(truncatingIfNeeded: bg + (dg * a) / 255)
                                p[2] = UInt8(truncatingIfNeeded: br + (dr * a) / 255)
                                p[3] = 255
                                p += 4
                            }
                        }
                    }
                }
            }
        }
    }

    /// Coverage mask for one character, drawn once and kept.
    private func glyph(_ c: Character) -> [UInt8] {
        if let g = glyphs[c] { return g }
        let W = Self.cellW, H = Self.cellH
        var m = [UInt8](repeating: 0, count: W * H)
        m.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setLineWidth(2)
            let x = Double(W) / 2, y = Double(H) / 2, w = Double(W), h = Double(H)
            // Box lines are drawn by hand so they meet at the cell edges.
            func path(_ a: CGPoint, _ b: CGPoint) { ctx.move(to: a); ctx.addQuadCurve(to: b, control: CGPoint(x: x, y: y)); ctx.strokePath() }
            switch c {
            case "─": path(CGPoint(x: 0, y: y), CGPoint(x: w, y: y))
            case "│": path(CGPoint(x: x, y: 0), CGPoint(x: x, y: h))
            case "╭": path(CGPoint(x: x, y: 0), CGPoint(x: w, y: y))
            case "╮": path(CGPoint(x: x, y: 0), CGPoint(x: 0, y: y))
            case "╰": path(CGPoint(x: x, y: h), CGPoint(x: w, y: y))
            case "╯": path(CGPoint(x: x, y: h), CGPoint(x: 0, y: y))
            default:
                let s = NSAttributedString(string: String(c), attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.white])
                let l = CTLineCreateWithAttributedString(s)
                ctx.textPosition = CGPoint(x: (w - CTLineGetTypographicBounds(l, nil, nil, nil)) / 2, y: 8)
                CTLineDraw(l, ctx)
            }
        }
        glyphs[c] = m
        return m
    }
}
