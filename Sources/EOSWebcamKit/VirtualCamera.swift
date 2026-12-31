import CoreMedia
import CoreMediaIO
import CoreVideo

public func sampleBuffer(_ pb: CVPixelBuffer) -> CMSampleBuffer? {
    var f: CMFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &f)
    guard let f else { return nil }
    var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    var s: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: f, sampleTiming: &t, sampleBufferOut: &s)
    return s
}

/// Sends frames into the virtual camera that OBS installs. OBS itself doesn't need to be running.
public final class VirtualCamera: @unchecked Sendable {
    public static let name = "OBS Virtual Camera"
    private let control = DispatchQueue(label: "virtual-camera")
    private let lock = NSLock()
    private var accepted = Date()
    private var device: CMIOObjectID = 0, stream: CMIOObjectID = 0
    private var queue: CMSimpleQueue?

    public init() {}

    /// Safe to call repeatedly. Can block if the system's camera service is slow, so keep it off the main thread.
    public func connect() -> Bool {
        control.sync {
            let found = Self.find()
            let (current, running) = lock.withLock { (device, queue != nil) }
            if running, found == current { return true }
            stop()
            guard let d = found else { return false }
            let streams = Self.ids(d, Int(kCMIODevicePropertyStreams))
            guard streams.count > 1 else { return false }
            var q: Unmanaged<CMSimpleQueue>?
            guard CMIOStreamCopyBufferQueue(streams[1], { _, _, _ in }, nil, &q) == 0, let q else { return false }
            let owned = q.takeRetainedValue()
            guard CMIODeviceStartStream(d, streams[1]) == 0 else { return false }
            lock.withLock { device = d; stream = streams[1]; queue = owned; accepted = Date() }
            return true
        }
    }

    /// False if not connected, or if the frame was dropped because the last one hasn't been taken yet.
    @discardableResult public func send(_ pb: CVPixelBuffer) -> Bool {
        let (sent, stalled) = lock.withLock { () -> (Bool, Bool) in
            guard let queue else { return (false, false) }
            guard CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else {
                return (false, -accepted.timeIntervalSinceNow > 2)
            }
            accepted = Date()
            guard let s = sampleBuffer(pb) else { return (false, false) }
            let p = Unmanaged.passRetained(s)
            if CMSimpleQueueEnqueue(queue, element: p.toOpaque()) != 0 { p.release(); return (false, false) }
            return (true, false)
        }
        // Nothing is taking frames. Let go, so the next connect() starts afresh.
        if stalled { control.async { self.stop() } }
        return sent
    }

    public func disconnect() { control.sync { stop() } }

    /// On `control` only.
    private func stop() {
        let old = lock.withLock { () -> (CMIOObjectID, CMIOObjectID)? in
            guard queue != nil else { return nil }
            queue = nil; return (device, stream)
        }
        if let old { CMIODeviceStopStream(old.0, old.1) }
    }

    private static func address(_ s: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(s), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    private static func ids(_ o: CMIOObjectID, _ s: Int) -> [CMIOObjectID] {
        var a = address(s), size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(o, &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var r = [CMIOObjectID](repeating: 0, count: Int(size) / 4)
        guard CMIOObjectGetPropertyData(o, &a, 0, nil, size, &used, &r) == 0 else { return [] }
        return Array(r.prefix(Int(used) / 4))
    }
    private static func title(_ o: CMIOObjectID) -> String? {
        var a = address(Int(kCMIOObjectPropertyName)), used: UInt32 = 0, v: Unmanaged<CFString>?
        let e = withUnsafeMutablePointer(to: &v) { CMIOObjectGetPropertyData(o, &a, 0, nil, UInt32(MemoryLayout<CFString?>.size), &used, $0) }
        return e == 0 ? v?.takeRetainedValue() as String? : nil
    }
    private static func find() -> CMIOObjectID? {
        ids(CMIOObjectID(kCMIOObjectSystemObject), Int(kCMIOHardwarePropertyDevices)).first { title($0) == name }
    }
}
