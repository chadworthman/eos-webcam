import Foundation
import ImageCaptureCore

/// Owns the USB connection to the camera. Finds it, streams live view, and reconnects until told to stop.
///
/// Browser and session calls happen on the main thread. Everything sent to the camera goes through one
/// task, one command at a time. Callbacks arrive on that task, except `onState`, which can also come from main.
public final class Camera: NSObject, @unchecked Sendable {
    public enum State: Equatable, Sendable { case searching, connecting, streaming(String), failed(String), stopped }
    public struct Properties: Equatable, Sendable {
        public var values = [UInt32: UInt32](), allowed = [UInt32: [UInt32]]()
        public init() {}
        mutating func apply(_ events: [PTPEvent]) {
            for e in events {
                switch e {
                case let .value(p, v): values[p] = v
                case let .allowed(p, v): allowed[p] = v
                }
            }
        }
    }

    public var onFrame: (Data) -> Void = { _ in }
    public var onState: (State) -> Void = { _ in }
    public var onProperties: (Properties) -> Void = { _ in }

    private enum Request { case write(UInt32, UInt32, CheckedContinuation<Bool, Never>), focus(CheckedContinuation<Bool, Never>)
        case pull(Bool, CheckedContinuation<Bool, Never>) }
    private static let canon = 0x04A9, evfOutput: UInt32 = 0xD1B0

    // Main thread only.
    private let browser = ICDeviceBrowser()
    private var browsing = false, opening = false, closing = false, failing = false
    private var attempt = 0
    private var device: ICCameraDevice?
    private var loop: Task<Void, Never>?

    // Guarded by `lock`.
    private let lock = NSLock()
    private var wanted = false, broken = false, accepting = false
    private var requests = [Request]()
    private var pending: Reply?

    // Loop task only.
    private var tid: UInt32 = 0
    /// The focus setting to put back after a focus pull. Kept across reconnects.
    private var heldFocus: UInt32?
    static let pullSteps = 10, pullStep: UInt32 = 2, pullGap = 0.06

    // MARK: Control

    @MainActor public func start() {
        lock.withLock { wanted = true }
        if !browsing {
            browsing = true
            browser.delegate = self
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
            browser.start()
        }
        if device == nil { onState(.searching) } else { open() }
    }

    /// Returns once the camera has been put back as it was found.
    @MainActor public func stop() async {
        lock.withLock { wanted = false }
        await settle(3) { self.opening }
        await loop?.value
        await settle(1) { self.closing }
        onState(.stopped)
    }

    @MainActor private func settle(_ seconds: Double, while busy: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while busy(), Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    public func write(_ p: CameraProperty, _ value: UInt32) async -> Bool {
        await submit { .write(p.rawValue, value, $0) }
    }

    public func focusNow() async -> Bool { await submit { .focus($0) } }

    /// Drives the real lens out of focus, or back in. Video keeps running meanwhile.
    public func pullFocus(out: Bool) async -> Bool { await submit { .pull(out, $0) } }

    private func submit(_ make: (CheckedContinuation<Bool, Never>) -> Request) async -> Bool {
        await withCheckedContinuation { k in
            let queued = lock.withLock { if accepting { requests.append(make(k)) }; return accepting }
            if !queued { k.resume(returning: false) }
        }
    }

    // MARK: Session (main thread)

    private func open() {
        guard lock.withLock({ wanted }), let device, loop == nil, !opening, !closing else { return }
        opening = true; attempt += 1
        let mine = attempt
        if !failing { onState(.connecting) }
        device.requestOpenSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.opening, self.attempt == mine else { return }
            self.opening = false
            self.fail("The camera isn't answering. Turn it off and on.")
            self.close(device)
            self.retry()
        }
    }

    private func fail(_ text: String) { failing = true; onState(.failed(text)) }

    private func close(_ d: ICCameraDevice) {
        closing = true
        let mine = attempt
        d.requestCloseSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if let self, self.attempt == mine { self.closing = false; if !self.failing { self.open() } }
        }
    }

    private func retry() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.open() }
    }

    private func finished(_ d: ICCameraDevice, _ error: String?) {
        loop = nil; failing = false
        if d === device { close(d) }
        guard lock.withLock({ wanted }) else { return }
        if device == nil { onState(.searching) } else if let error { fail(error) } else { onState(.connecting) }
        retry()
    }

    // MARK: Commands (loop task)

    private final class Reply: @unchecked Sendable {
        private let lock = NSLock()
        private var k: CheckedContinuation<(Int, Data), Never>?
        init(_ k: CheckedContinuation<(Int, Data), Never>) { self.k = k }
        func finish(_ code: Int, _ data: Data = Data()) {
            let c = lock.withLock { let c = k; k = nil; return c }
            c?.resume(returning: (code, data))
        }
    }

    private var isBroken: Bool { lock.withLock { broken } }
    private var isWanted: Bool { lock.withLock { wanted } }

    /// Response code and payload. -1 means the camera went away or stopped answering.
    private func send(_ d: ICCameraDevice, _ code: UInt16, _ params: [UInt32] = [], out: Data? = nil) async -> (Int, Data) {
        if isBroken { return (-1, Data()) }
        tid &+= 1
        let command = PTP.command(code, tid: tid, params)
        return await withCheckedContinuation { k in
            let reply = Reply(k)
            lock.withLock { pending = reply }
            d.requestSendPTPCommand(command, outData: out) { data, response, error in
                let ok = error == nil && response.count >= 8
                reply.finish(ok ? Int(response[response.startIndex + 6]) | Int(response[response.startIndex + 7]) << 8 : -1, data)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self else { return }
                let stuck = self.lock.withLock { () -> Bool in
                    guard self.pending === reply else { return false }
                    self.broken = true; return true
                }
                if stuck { reply.finish(-1) }
            }
            if isBroken { reply.finish(-1) }
        }
    }

    private func complete(_ d: ICCameraDevice, _ code: UInt16, _ params: [UInt32] = [], out: Data? = nil) async -> (Int, Data) {
        let r = await send(d, code, params, out: out)
        lock.withLock { pending = nil }
        return r
    }

    private func set(_ d: ICCameraDevice, _ p: UInt32, _ v: UInt32) async -> Bool {
        await complete(d, 0x9110, out: PTP.propertyWrite(p, v)).0 == PTP.ok
    }

    /// Returns what went wrong, if it never got as far as streaming.
    private func run(_ d: ICCameraDevice) async -> String? {
        var props = Properties(), told = Properties()
        func poll() async {
            let (code, data) = await complete(d, 0x9116)
            guard code == PTP.ok else { return }
            props.apply(PTP.events(data))
            // During a focus pull, report the user's own focus setting, not the temporary one.
            var now = props
            if let heldFocus { now.values[CameraProperty.autofocus.rawValue] = heldFocus }
            if now != told { told = now; onProperties(now) }
        }

        guard await complete(d, 0x9114, [1]).0 == PTP.ok, await complete(d, 0x9115, [1]).0 == PTP.ok else {
            return "The camera is busy. Quit other camera apps."
        }
        await poll()
        await releaseFocus(d)
        // Off first, in case an earlier run ended without tidying up.
        _ = await set(d, Self.evfOutput, 1)
        var error: String?
        if await set(d, Self.evfOutput, 2) {
            lock.withLock { accepting = true }
            onState(.streaming(d.name ?? "Camera"))
            await stream(d, { props.values[CameraProperty.autofocus.rawValue] }, poll)
        } else {
            error = "The camera refused live view."
        }

        let left = lock.withLock { accepting = false; let r = requests; requests = []; return r }
        for case let .write(_, _, k) in left { k.resume(returning: false) }
        for case let .focus(k) in left { k.resume(returning: false) }
        for case let .pull(_, k) in left { k.resume(returning: false) }
        await releaseFocus(d)
        _ = await set(d, Self.evfOutput, 1)
        _ = await complete(d, 0x9115, [0])
        _ = await complete(d, 0x9114, [0])
        return error
    }

    private func releaseFocus(_ d: ICCameraDevice) async {
        if let f = heldFocus, await set(d, CameraProperty.autofocus.rawValue, f) { heldFocus = nil }
    }

    private func stream(_ d: ICCameraDevice, _ focusSetting: () -> UInt32?, _ poll: () async -> Void) async {
        var first = true
        var pull: (left: Int, out: Bool, next: Date, k: CheckedContinuation<Bool, Never>)?
        defer { pull?.k.resume(returning: false) }
        var lastFrame = Date(), lastPoll = Date.distantPast, lastAwake = Date.distantPast
        while isWanted, !isBroken {
            while let r = lock.withLock({ requests.isEmpty ? nil : requests.removeFirst() }) {
                switch r {
                case let .write(p, v, k) where p == CameraProperty.autofocus.rawValue && heldFocus != nil:
                    heldFocus = v // Takes effect when the pull ends.
                    k.resume(returning: true)
                case let .write(p, v, k): k.resume(returning: await set(d, p, v))
                case let .focus(k):
                    k.resume(returning: await complete(d, 0x9154).0 == PTP.ok)
                    _ = await complete(d, 0x9160)
                case let .pull(out, k):
                    // Out needs autofocus off, or the camera fights it. Already there: nothing to do.
                    guard pull == nil, out == (heldFocus == nil) else { k.resume(returning: false); break }
                    if out {
                        guard let now = focusSetting(), await set(d, CameraProperty.autofocus.rawValue, 0) else { k.resume(returning: false); break }
                        heldFocus = now
                    }
                    pull = (Self.pullSteps, out, Date(), k)
                }
                lastPoll = .distantPast
            }
            if -lastPoll.timeIntervalSinceNow > 0.5 { lastPoll = Date(); await poll() }
            if -lastAwake.timeIntervalSinceNow > 20 { lastAwake = Date(); _ = await complete(d, 0x911D) }

            if let p = pull, p.next <= Date() {
                _ = await complete(d, 0x9155, [Self.pullStep | (p.out ? 0 : 0x8000)])
                pull = (p.left - 1, p.out, Date().addingTimeInterval(Self.pullGap), p.k)
                if p.left <= 1 {
                    pull = nil
                    if !p.out { await releaseFocus(d) }
                    p.k.resume(returning: true)
                }
            }

            let (code, data) = await complete(d, 0x9153, [0x200000, 0, 0])
            if code == PTP.ok, let jpeg = PTP.jpeg(data) {
                lastFrame = Date()
                // The first frame can be left over from the previous mode.
                if first { first = false } else { autoreleasepool { onFrame(jpeg) } }
            } else {
                if -lastFrame.timeIntervalSinceNow > 5 { return }
                try? await Task.sleep(nanoseconds: code == PTP.notReady ? 5_000_000 : 50_000_000)
            }
        }
    }
}

extension Camera: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    public func deviceBrowser(_ b: ICDeviceBrowser, didAdd d: ICDevice, moreComing: Bool) {
        guard d.usbVendorID == Self.canon, device == nil, let c = d as? ICCameraDevice else { return }
        device = c; c.delegate = self; opening = false
        open()
    }
    public func deviceBrowser(_ b: ICDeviceBrowser, didRemove d: ICDevice, moreGoing: Bool) { gone(d) }
    public func didRemove(_ d: ICDevice) { gone(d) }

    private func gone(_ d: ICDevice) {
        guard d === device else { return }
        device = nil; opening = false; closing = false; failing = false
        let p = lock.withLock { broken = true; return pending }
        p?.finish(-1)
        if lock.withLock({ wanted }) { onState(.searching) }
        // It may already be back, if the add arrived before the removal.
        let next = browser.devices?.first { $0 !== d && $0.usbVendorID == Self.canon } as? ICCameraDevice
        if let next { device = next; next.delegate = self; open() }
    }

    public func device(_ d: ICDevice, didOpenSessionWithError e: Error?) {
        guard d === device, let c = d as? ICCameraDevice else { return }
        guard opening else { if e == nil, loop == nil { close(c) }; return }
        opening = false
        if let e { fail(e.localizedDescription); retry(); return }
        guard lock.withLock({ wanted }) else { close(c); return }
        lock.withLock { broken = false }
        loop = Task.detached { [self] in
            let error = await run(c)
            await MainActor.run { finished(c, error) }
        }
    }
    public func device(_ d: ICDevice, didCloseSessionWithError e: Error?) {
        guard d === device, closing else { return }
        closing = false
        if !failing { open() } // After a failure, retry() waits a moment first.
    }
    public func deviceDidBecomeReady(withCompleteContentCatalog d: ICCameraDevice) {}
    public func cameraDevice(_ c: ICCameraDevice, didAdd i: [ICCameraItem]) {}
    public func cameraDevice(_ c: ICCameraDevice, didRemove i: [ICCameraItem]) {}
    public func cameraDevice(_ c: ICCameraDevice, didRenameItems i: [ICCameraItem]) {}
    public func cameraDevice(_ c: ICCameraDevice, didCompleteDeleteFilesWithError e: Error?) {}
    public func cameraDeviceDidChangeCapability(_ c: ICCameraDevice) {}
    public func cameraDevice(_ c: ICCameraDevice, didReceiveThumbnail t: CGImage?, for i: ICCameraItem, error e: Error?) {}
    public func cameraDevice(_ c: ICCameraDevice, didReceiveMetadata m: [AnyHashable: Any]?, for i: ICCameraItem, error e: Error?) {}
    public func cameraDevice(_ c: ICCameraDevice, didReceivePTPEvent e: Data) {}
    public func cameraDeviceDidRemoveAccessRestriction(_ d: ICDevice) {}
    public func cameraDeviceDidEnableAccessRestriction(_ d: ICDevice) {}
}
