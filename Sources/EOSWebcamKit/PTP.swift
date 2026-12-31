import Foundation

public enum PTPEvent: Equatable {
    case value(prop: UInt32, value: UInt32)
    case allowed(prop: UInt32, values: [UInt32])
}

extension Data {
    mutating func append(le v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { append(UInt8(truncatingIfNeeded: v >> UInt32(s))) } }
    mutating func append(le v: UInt16) { append(UInt8(truncatingIfNeeded: v)); append(UInt8(truncatingIfNeeded: v >> 8)) }
    /// Offset is from the start of this slice. Caller checks bounds.
    func u32(_ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(self[startIndex + o + $1]) << UInt32(8 * $1) } }
}

/// Canon's USB protocol: packing commands and unpacking replies.
public enum PTP {
    public static let ok = 0x2001, notReady = 0xA102

    public static func command(_ code: UInt16, tid: UInt32, _ params: [UInt32] = []) -> Data {
        var d = Data()
        d.append(le: UInt32(12 + 4 * params.count)); d.append(le: UInt16(1)); d.append(le: code); d.append(le: tid)
        params.forEach { d.append(le: $0) }
        return d
    }

    public static func propertyWrite(_ prop: UInt32, _ value: UInt32) -> Data {
        var d = Data(); d.append(le: UInt32(12)); d.append(le: prop); d.append(le: value); return d
    }

    /// Replies are runs of blocks: total size, type, payload. Stops at the first invalid block.
    static func blocks(_ d: Data, _ body: (UInt32, Data) -> Bool) {
        var o = 0
        while o + 8 <= d.count {
            let size = Int(d.u32(o))
            guard size >= 8, size <= d.count - o else { return }
            let s = d.startIndex + o
            if !body(d.u32(o + 4), d[(s + 8)..<(s + size)]) { return }
            o += size
        }
    }

    public static func events(_ d: Data) -> [PTPEvent] {
        var out = [PTPEvent]()
        blocks(d) { type, p in
            if type == 0xC189, p.count >= 8 {
                out.append(.value(prop: p.u32(0), value: p.u32(4)))
            } else if type == 0xC18A, p.count >= 12 {
                let n = Int(p.u32(8))
                if n <= (p.count - 12) / 4 { out.append(.allowed(prop: p.u32(0), values: (0..<n).map { p.u32(12 + 4 * $0) })) }
            }
            return true
        }
        return out
    }

    public static func jpeg(_ d: Data) -> Data? {
        var out: Data?
        blocks(d) { type, p in if type == 1 { out = Data(p) }; return out == nil }
        return out
    }
}
