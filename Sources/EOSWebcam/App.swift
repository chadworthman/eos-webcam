import EOSWebcamKit
import SwiftUI

@main struct EOSWebcamApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("EOS Webcam", id: "main") {
            ContentView().environmentObject(model).onAppear { delegate.model = model }
        }
        .defaultSize(width: 1120, height: 770)
        MenuBarExtra("EOS Webcam", systemImage: model.live ? "camera.fill" : "camera") { MenuItems().environmentObject(model) }
    }
}

struct MenuItems: View {
    @EnvironmentObject var model: Model
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Text(model.streaming ? "\(model.stateText)  \(model.fps) fps" : model.stateText)
        Toggle("Live", isOn: $model.live)
        Button("Focus Now") { model.focusNow() }.disabled(!model.streaming)
        Button("Focus Pull  ⌃⌥⌘F") { model.focusPull() }.disabled(!model.streaming || model.away)
        Button(model.away ? "I'm Back  ⌃⌥⌘B" : "Be Right Back  ⌃⌥⌘B") { model.away ? model.comeBack() : model.stepAway(minutes: 5) }
        Toggle("Terminal  ⌃⌥⌘T", isOn: $model.terminal)
        Toggle("32-bit  ⌃⌥⌘P", isOn: $model.pixels)
        Button("Show Window") { openWindow(id: "main"); NSApp.activate() }
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    @MainActor weak var model: Model?
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        var replied = false
        let reply = { if !replied { replied = true; a.reply(toApplicationShouldTerminate: true) } }
        Task { @MainActor in await model.shutdown(); reply() }
        // Never hang on quit, whatever the camera is doing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { reply() }
        return .terminateLater
    }
}
