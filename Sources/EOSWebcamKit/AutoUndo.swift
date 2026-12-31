/// Remembers what Auto changed, so Undo leaves alone anything adjusted by hand since.
public struct AutoUndo: Equatable, Sendable {
    private struct Change<T: Equatable & Sendable>: Equatable, Sendable { var old: T, new: T }
    private var camera = [UInt32: Change<UInt32>]()
    private var exposure: Change<Double>?
    public init() {}

    public var isEmpty: Bool { camera.isEmpty && exposure == nil }

    public mutating func record(_ p: CameraProperty, from old: UInt32, to new: UInt32) {
        // Following straight on from an earlier Auto change: keep the original.
        if let c = camera[p.rawValue], c.new == old { camera[p.rawValue]!.new = new }
        else if old != new { camera[p.rawValue] = Change(old: old, new: new) }
    }
    public mutating func recordExposure(from old: Double, to new: Double) {
        if let e = exposure, e.new == old { exposure!.new = new } else if old != new { exposure = Change(old: old, new: new) }
    }
    public func restore(current: [UInt32: UInt32], exposure now: Double) -> (camera: [UInt32: UInt32], exposure: Double?) {
        (camera.filter { current[$0.key] == $0.value.new }.mapValues(\.old), exposure.flatMap { $0.new == now ? $0.old : nil })
    }
}
