import Foundation

/// "Be right back": when the card fades in, counts down and fades out. Times are in seconds on any steady clock.
public struct Away: Equatable, Sendable {
    static let fade = 0.6
    public let start: Double, until: Double
    public var leaving: Double?
    public init(start: Double, until: Double) { self.start = start; self.until = until }

    /// 0 is the live picture, 1 is the card.
    public func level(_ now: Double) -> Double {
        let up = min(1, max(0, ((leaving ?? now) - start) / Self.fade))
        guard let leaving else { return up }
        return max(0, up - (now - leaving) / Self.fade)
    }
    public func finished(_ now: Double) -> Bool { leaving != nil && level(now) <= 0 }

    public static func countdown(_ left: Double) -> String {
        let s = Int(left.rounded(.up))
        return s <= 0 ? "Any moment" : String(format: "%d:%02d", s / 60, s % 60)
    }
}
