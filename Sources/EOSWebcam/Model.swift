import AVFoundation
import EOSWebcamKit
import SwiftUI

@MainActor final class Model: ObservableObject {
    @Published var state = Camera.State.searching
    @Published var props = Camera.Properties()
    @Published var adjust: ImageAdjust { didSet { store.adjust = adjust; share() } }
    @Published var framing: Framing { didSet { store.framing = framing; share() } }
    @Published var presets: [Preset]
    @Published var live = true { didSet { liveChanged() } }
    @Published var fps = 0
    @Published var outputReady = false
    @Published var tooSlow = false
    @Published var notice: String?
    @Published var tuning = false
    @Published private(set) var undo = AutoUndo()

    let previewLayer = AVSampleBufferDisplayLayer()
    private let store = SettingsStore()
    private let camera = Camera()
    private let feed = Feed()
    private var windowOpen = true
    private var slowSeconds = 0, ticks = 0
    private var transition: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    init() {
        adjust = store.adjust; framing = store.framing; presets = store.presets
        previewLayer.videoGravity = .resizeAspect
        feed.renderer = previewLayer.sampleBufferRenderer
        share()
        camera.onFrame = { [feed] in feed.frame($0) }
        camera.onState = { s in Task { @MainActor in self.state = s; if case .streaming = s {} else { self.props = .init() } } }
        camera.onProperties = { p in Task { @MainActor in self.props = p } }
        AVCaptureDevice.requestAccess(for: .video) { _ in Task { @MainActor in self.liveChanged() } }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in Task { @MainActor in self.tick() } }
    }

    var streaming: Bool { if case .streaming = state { true } else { false } }
    var locked: Bool { streaming && (props.allowed[CameraProperty.iso.rawValue] ?? []).isEmpty }
    var stateText: String {
        switch state {
        case .searching: "Looking for camera"
        case .connecting: "Connecting"
        case let .streaming(n): n.replacingOccurrences(of: "Canon EOS ", with: "")
        case let .failed(m): m
        case .stopped: "Camera released"
        }
    }

    // MARK: Controls

    func set(_ p: CameraProperty, _ v: UInt32) {
        Task { if !(await camera.write(p, v)) { show("Camera refused \(p.title) \(p.label(v))") } }
    }
    func focusNow() { Task { if !(await camera.focusNow()) { show("Couldn't focus") } } }

    func apply(_ p: Preset) {
        adjust = p.adjust; framing = p.framing; undo = .init()
        let plan = p.plan(allowed: props.allowed)
        Task {
            var missed = plan.skipped
            for (prop, v) in plan.write where props.values[prop.rawValue] != v {
                if !(await camera.write(prop, v)) { missed.append(prop) }
            }
            if !missed.isEmpty { show("Not available now: " + missed.map(\.title).joined(separator: ", ")) }
        }
    }
    /// Sets the camera for a call, checks the result, then corrects shutter and brightness.
    func autoTune() {
        guard streaming, !tuning else { return }
        tuning = true
        Task {
            defer { tuning = false }
            let allowed = props.allowed
            var refused = [CameraProperty]()
            @MainActor func change(_ p: CameraProperty, _ v: UInt32) async {
                guard let old = props.values[p.rawValue], old != v else { return }
                if await camera.write(p, v) { undo.record(p, from: old, to: v) } else { refused.append(p) }
            }
            var base = Preset.call(allowed: allowed); base.camera[CameraProperty.whiteBalance.rawValue] = 0
            for (p, v) in base.plan(allowed: allowed).write { await change(p, v) }
            guard var r = await settledReading() else { show("Couldn't read the picture"); return }
            let shutters = allowed[CameraProperty.shutter.rawValue] ?? []
            if let now = props.values[CameraProperty.shutter.rawValue], !shutters.isEmpty {
                let better = AutoTune.shutter(from: now, stops: AutoTune.stops(r), allowed: shutters)
                if better != now {
                    await change(.shutter, better)
                    guard let again = await settledReading() else { show("Couldn't read the picture"); return }
                    r = again
                }
            }
            let stops = AutoTune.stops(r), trim = AutoTune.trim(stops)
            undo.recordExposure(from: adjust.exposure, to: trim)
            adjust.exposure = trim
            show(!refused.isEmpty ? "Camera refused: " + refused.map(\.title).joined(separator: ", ")
                : stops > 1.3 ? "Still dark: add light" : stops < -1.3 ? "Still too bright" : r.face ? "Set for your face" : "Set for the centre")
        }
    }

    func undoAuto() {
        let r = undo.restore(current: props.values, exposure: adjust.exposure)
        undo = .init()
        if let e = r.exposure { adjust.exposure = e }
        for p in CameraProperty.allCases { if let v = r.camera[p.rawValue] { set(p, v) } }
    }

    /// Auto ISO needs a moment to catch up after a change. Ignores frames from before the change.
    private func settledReading() async -> AutoTune.Reading? {
        let asked = Date()
        try? await Task.sleep(for: .seconds(1.5))
        guard streaming, let (j, at) = feed.latest, at > asked.addingTimeInterval(1) else { return nil }
        return await Task.detached { AutoTune.measure(j) }.value
    }

    /// Camera settings only; image and frame stay as they are.
    func applyCall() {
        var p = Preset.call(allowed: props.allowed); p.adjust = adjust; p.framing = framing
        apply(p)
    }

    func savePreset(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
        let cam = Dictionary(uniqueKeysWithValues: CameraProperty.allCases.compactMap { p in props.values[p.rawValue].map { (p.rawValue, $0) } })
        presets.removeAll { $0.name == n }
        presets.append(Preset(name: n, camera: cam, adjust: adjust, framing: framing)); store.presets = presets
    }
    func deletePreset(_ p: Preset) { presets.removeAll { $0.name == p.name }; store.presets = presets }

    private func show(_ s: String) {
        notice = s
        Task { try? await Task.sleep(for: .seconds(4)); if notice == s { notice = nil } }
    }

    // MARK: Running

    func window(open: Bool) { windowOpen = open; refresh() }

    private func share() { feed.update(adjust, framing) }

    private func liveChanged() {
        feed.live = live
        if live { connectOutput() } else {
            outputReady = false
            let out = feed.output
            Task.detached { out.disconnect() }
        }
        refresh()
    }

    private func connectOutput() {
        let feed = feed
        Task.detached {
            let ok = feed.output.connect()
            // LIVE may have been switched off while this waited.
            if !feed.live { feed.output.disconnect() }
            await MainActor.run { self.outputReady = ok && self.live }
        }
    }

    /// Runs the camera only while someone is watching or LIVE is on, so it can sleep otherwise.
    private func refresh() {
        let want = live || windowOpen
        if want, activity == nil {
            // Without this macOS slows the app down once its window is closed.
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Streaming video")
        } else if !want, let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        let before = transition
        transition = Task { await before?.value; if want { camera.start() } else { await camera.stop() } }
    }

    private func tick() {
        ticks += 1
        fps = feed.takeCount()
        slowSeconds = streaming && fps < 20 ? slowSeconds + 1 : 0
        tooSlow = slowSeconds >= 5
        if live, ticks % 2 == 0 { connectOutput() }
    }

    func shutdown() async {
        live = false
        let out = feed.output
        await Task.detached { out.disconnect() }.value
        await transition?.value
        await camera.stop()
    }
}

/// Runs off the main thread: turns camera frames into output and fills in when the camera goes quiet.
final class Feed: @unchecked Sendable {
    let output = VirtualCamera()
    var renderer: AVSampleBufferVideoRenderer?
    private let pipeline = Pipeline()
    private let lock = NSLock()
    private var adjust = ImageAdjust(), framing = Framing(), gate = RateGate(rate: 30)
    private var count = 0, last = Date.distantPast, _live = false, _latest: Data?
    private var card: CVPixelBuffer?
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "card", qos: .userInitiated))

    var live: Bool { get { lock.withLock { _live } } set { lock.withLock { _live = newValue } } }

    var latest: (Data, Date)? { lock.withLock { _latest.map { ($0, last) } } }

    init() {
        card = pipeline.card("Camera disconnected")
        timer.schedule(deadline: .now() + 2, repeating: 0.2)
        timer.setEventHandler { [weak self] in
            guard let self, let card = self.card else { return }
            if self.lock.withLock({ self._live && -self.last.timeIntervalSinceNow > 2 }) { self.output.send(card) }
        }
        timer.resume()
    }

    func update(_ a: ImageAdjust, _ f: Framing) {
        lock.withLock { adjust = a; if f.rate != framing.rate { gate = RateGate(rate: f.rate) }; framing = f }
    }
    func takeCount() -> Int { lock.withLock { let c = count; count = 0; return c } }

    func frame(_ jpeg: Data) {
        let go = lock.withLock { () -> (ImageAdjust, Framing, Bool)? in
            count += 1; last = Date(); _latest = jpeg
            return gate.admit(ProcessInfo.processInfo.systemUptime) ? (adjust, framing, _live) : nil
        }
        guard let (a, f, live) = go, let pb = pipeline.render(jpeg: jpeg, adjust: a, framing: f) else { return }
        if live { output.send(pb) }
        guard let renderer, let s = sampleBuffer(pb) else { return }
        if renderer.status == .failed { renderer.flush() }
        if let at = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary] {
            at.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer.enqueue(s)
    }
}
