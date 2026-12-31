import AVFoundation
import EOSWebcamKit
import SwiftUI

private extension Color {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
        })
    }
    static let base = pair(0xF2F3F5, 0x343841), panel = pair(0xFFFFFF, 0x3E434E), stage = pair(0xDDE0E5, 0x292C33)
    static let accent = pair(0xC2570C, 0xF79A4B), dim = pair(0x5B6270, 0xAEB5C2), alert = pair(0xB3261E, 0xFF8A80)
}

struct ContentView: View {
    @EnvironmentObject var model: Model
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PreviewPane().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.stage)
                ScrollView { VStack(spacing: 10) { CameraPanel(); ImagePanel(); FramePanel(); ScenePanel() }.padding(10) }
                    .frame(width: 270)
            }
            status
        }
        .background(Color.base).tint(.accent)
        .frame(minWidth: 760, minHeight: 460)
        .onAppear { model.window(open: true) }
        .onDisappear { model.window(open: false) }
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { model.savePreset(name); name = "" }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var status: some View {
        HStack(spacing: 14) {
            Text(model.stateText).foregroundStyle(Color.accent).fontWeight(.semibold)
            if model.streaming {
                Text("\(model.fps) fps").monospacedDigit()
                Text("\(detail) → 1080p").monospacedDigit().foregroundStyle(Color.dim).help("Real detail from the camera, scaled up to 1080p")
            }
            message
            Spacer(minLength: 0)
            if model.beforeChange != nil { Button("Undo") { model.undoChange() } }
            else { Button("Reset") { model.reset() }.help("Put every control back to its default") }
            Menu("Preset") {
                Button("Call") { model.applyCall() }
                Button("Cinematic") { model.applyCinematic() }
                ForEach(model.presets) { p in Button(p.name) { model.apply(p) } }
                Divider()
                Button("Save Current…") { naming = true }
                if !model.presets.isEmpty {
                    Menu("Delete") { ForEach(model.presets) { p in Button(p.name) { model.deletePreset(p) } } }
                }
            }
            .fixedSize().disabled(!model.streaming)
            Toggle("LIVE", isOn: $model.live).toggleStyle(.switch).fontWeight(.semibold).fixedSize()
        }
        .lineLimit(1).padding(.horizontal, 12).frame(height: 42).background(Color.panel)
    }

    private var detail: String {
        let r = Crop.rect(source: CGSize(width: 960, height: 640), zoom: model.framing.zoom, panX: 0, panY: 0)
        return "\(Int(r.width))×\(Int(r.height))"
    }

    @ViewBuilder private var message: some View {
        if let n = model.notice { Text(n).foregroundStyle(Color.alert) }
        else if model.live && !model.outputReady {
            Button("Turn on OBS Virtual Camera…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
            }.foregroundStyle(Color.alert)
        } else if model.tooSlow { Text("Slow: add light or use a faster shutter").foregroundStyle(Color.alert) }
    }
}

struct Panel<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.bold)).foregroundStyle(Color.accent)
            content
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct Row<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        HStack(spacing: 8) { Text(title).foregroundStyle(Color.dim).frame(width: 74, alignment: .leading); content }
    }
}

struct CameraPanel: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Panel(title: "CAMERA") {
            if !model.streaming { Text("No camera").foregroundStyle(Color.dim) }
            else {
                if model.locked { Text("Turn the dial to M").foregroundStyle(Color.dim) }
                ForEach(CameraProperty.allCases, id: \.self) { p in
                    let now = model.props.values[p.rawValue]
                    let list = p.choices(from: model.props.allowed[p.rawValue] ?? [], current: now)
                    if !list.isEmpty, p != .kelvin || model.props.values[CameraProperty.whiteBalance.rawValue] == 9 {
                        Row(title: p.title) {
                            Picker(p.title, selection: Binding(get: { now ?? 0 }, set: { model.set(p, $0) })) {
                                if let now, !list.contains(now) { Text(p.label(now)).tag(now) }
                                ForEach(list, id: \.self) { Text(p.label($0)).tag($0) }
                            }.labelsHidden()
                        }
                    }
                }
                HStack {
                    Button(model.tuning ? "Tuning…" : "Auto") { model.autoTune() }.keyboardShortcut("a", modifiers: [.command, .shift])
                        .disabled(model.tuning).help("Look at the picture and choose settings")
                    if !model.undo.isEmpty, !model.tuning { Button("Undo") { model.undoAuto() } }
                    Button("Focus now") { model.focusNow() }.keyboardShortcut("f")
                }
            }
        }
    }
}

struct AdjustSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral = 0.0
    var format = "%+.2f"
    var body: some View {
        Row(title: title) {
            Slider(value: $value, in: range).controlSize(.small).accessibilityLabel(title)
                .simultaneousGesture(TapGesture(count: 2).onEnded { value = neutral })
            Text(String(format: format, value)).monospacedDigit().font(.caption).frame(width: 38, alignment: .trailing)
        }.help("Double-click to reset")
    }
}

struct ImagePanel: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Panel(title: "IMAGE") {
            AdjustSlider(title: "Exposure", value: $model.adjust.exposure, range: -2...2)
            AdjustSlider(title: "Contrast", value: $model.adjust.contrast, range: -1...1)
            AdjustSlider(title: "Saturation", value: $model.adjust.saturation, range: -1...1)
            AdjustSlider(title: "Warmth", value: $model.adjust.warmth, range: -1...1)
            AdjustSlider(title: "Sharpen", value: $model.adjust.sharpen, range: 0...1, format: "%.2f")
            AdjustSlider(title: "Room blur", value: $model.adjust.blur, range: 0...1, format: "%.2f")
            AdjustSlider(title: "Film", value: $model.adjust.film, range: 0...1, format: "%.2f")
        }
    }
}

struct FramePanel: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Panel(title: "FRAME") {
            AdjustSlider(title: "Zoom", value: $model.framing.zoom, range: 1...3, neutral: 1, format: "%.1f×")
            Row(title: "Rate") {
                Picker("Rate", selection: $model.framing.rate) { ForEach([30, 24, 15], id: \.self) { Text("\($0)").tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            HStack(spacing: 14) {
                Toggle("Mirror preview", isOn: $model.framing.mirrorPreview).help("Callers always see you unmirrored")
                Toggle("Bars", isOn: $model.framing.bars).help("Widescreen, 2.39:1")
            }
        }
    }
}

/// A button-style toggle ignores the app's tint and turns blue, so this draws its own.
struct EffectButton: View {
    let title: String
    @Binding var on: Bool
    var body: some View {
        if on { Button(title) { on = false }.buttonStyle(.borderedProminent) } else { Button(title) { on = true } }
    }
}

struct ScenePanel: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Panel(title: "SCENE") {
            HStack {
                Button("Focus pull") { model.focusPull() }.disabled(!model.streaming || model.away || model.pulling)
                    .help("Blur out and back with the real lens (⌃⌥⌘F)")
                if model.away {
                    Button("I'm back") { model.comeBack() }.buttonStyle(.borderedProminent).disabled(model.pulling)
                } else {
                    Menu("Away") { ForEach([2, 5, 10, 15], id: \.self) { m in Button("\(m) minutes") { model.stepAway(minutes: m) } } }
                        .fixedSize().disabled(model.pulling).help("Show a countdown until you're back (⌃⌥⌘B)")
                }
            }
            HStack {
                EffectButton(title: "Terminal", on: $model.terminal).help("Turn the picture into text (⌃⌥⌘T)")
                EffectButton(title: "32-bit", on: $model.pixels).help("Look like a 90s console game (⌃⌥⌘P)")
            }
        }
    }
}

struct PreviewPane: View {
    @EnvironmentObject var model: Model
    /// Text would read backwards, so it isn't mirrored.
    private var mirrored: Bool { model.framing.mirrorPreview && !model.terminal && !model.away }
    @State private var start: CGPoint?
    var body: some View {
        ZStack {
            GeometryReader { g in
                LayerView(layer: model.previewLayer)
                    .scaleEffect(x: mirrored ? -1 : 1)
                    .contentShape(Rectangle())
                    .gesture(DragGesture().onChanged { d in
                        let from = start ?? CGPoint(x: model.framing.panX, y: model.framing.panY); start = from
                        let w = min(g.size.width, g.size.height * 16 / 9), h = w * 9 / 16
                        let dx = d.translation.width / w * (mirrored ? -1 : 1)
                        let p = Crop.pan(from: from, drag: CGSize(width: dx, height: -d.translation.height / h),
                                         source: CGSize(width: 960, height: 640), zoom: model.framing.zoom)
                        var f = model.framing; f.panX = p.x; f.panY = p.y; model.framing = f
                    }.onEnded { _ in start = nil })
            }
            if !model.streaming { Text(model.stateText).font(.title3).padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 7)) }
        }
    }
}

struct LayerView: NSViewRepresentable {
    let layer: CALayer
    final class Host: NSView {
        var video: CALayer?
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true); video?.frame = bounds; CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> Host {
        let v = Host(); v.wantsLayer = true; v.layer?.addSublayer(layer); v.video = layer; return v
    }
    func updateNSView(_ v: Host, context: Context) {}
}
