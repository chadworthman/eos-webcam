# EOS Webcam Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. The user said "build it"; execute natively, in order. No git commits unless the user asks.

**Goal:** A native Mac app that feeds the R100's live view, tuned, to OBS Virtual Camera with OBS closed.

**Architecture:** A testable library (`EOSWebcamKit`) holds PTP parsing, camera session, pipeline and output. A thin SwiftUI app shows preview and controls. A script wraps the build into a signed `.app`.

**Tech Stack:** Swift 6 toolchain in Swift 5 mode, SwiftPM, ImageCaptureCore, Core Image, CoreMediaIO, SwiftUI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-30-eos-webcam-design.md`

## Global Constraints
- No third-party packages; no OBS code copied (GPL).
- Output 1920x1080 BGRA, host clock. Rates 30, 24, 15 by dropping only.
- The camera's values win on connect. Write only on user action.
- On quit: D1B0 = 1, 0x9115(0), 0x9114(0).
- Apple silicon, macOS 27.

## Review Focus
- Truncated or malformed PTP data: parse what is valid, never crash (Task 2).
- Preset holding a value this lens or mode lacks: skip it and name it (Task 3).
- Unplug in the middle of a command: the command ends, reconnect starts (Task 4).
- Pan pushed past the edge when zoomed: clamp, no black borders (Task 5).
- OBS camera missing at launch, then approved: picked up without a restart (Task 6).

### Task 1: Focus experiment (throwaway, scratchpad)
- [ ] In M with live view on, record focus mode, try one-shot AF (0x9154) and the continuous AF property, and compare frame sharpness (Laplacian variance) before and after.
- [ ] Restore every changed value. Write the result into the spec. Choose: continuous, Focus now, or hold.

### Task 2: PTP parsing
**Files:** `Package.swift`, `Sources/EOSWebcamKit/PTP.swift`, `Tests/EOSWebcamKitTests/PTPTests.swift`
**Produces:** `PTP.command(_ code: UInt16, tid: UInt32, _ params: [UInt32]) -> Data`; `PTP.propertyWrite(_ prop: UInt32, _ value: UInt32) -> Data`; `PTP.events(_ d: Data) -> [PTPEvent]` where `enum PTPEvent: Equatable { case value(prop: UInt32, value: UInt32), allowed(prop: UInt32, values: [UInt32]) }`; `PTP.jpeg(_ d: Data) -> Data?`
- [ ] Tests: command(0x9114, tid 1, [1]) is 16 bytes `10 00 00 00 01 00 14 91 01 00 00 00 01 00 00 00`; a value and a list record parse; a record with size 0, size past the end, and a slice with non-zero startIndex don't crash; jpeg returns the type 1 block and nil without one.
- [ ] Run `swift test` (fail), implement, run (pass).

### Task 3: Property names, presets, settings
**Files:** `Sources/EOSWebcamKit/Properties.swift`, `Settings.swift`, tests for each
**Produces:** `enum CameraProperty: UInt32, CaseIterable { aperture = 0xD101, shutter = 0xD102, iso = 0xD103, focus = 0xD108, whiteBalance = 0xD109, kelvin = 0xD10A, style = 0xD110 }` with `label(_ raw: UInt32) -> String`; `struct ImageAdjust: Codable, Equatable { exposure, contrast, saturation, warmth, sharpen }`; `struct Framing: Codable, Equatable { zoom, panX, panY, mirrorPreview, rate }`; `struct Preset: Codable`; `Preset.plan(allowed: [UInt32: [UInt32]]) -> (write: [(CameraProperty, UInt32)], skipped: [CameraProperty])`; `SettingsStore`
- [ ] Tests: ISO 0 Auto, 0x48 100, 0x60 800, 0x80 12800; aperture 0x30 f/5.6; shutter 0x70 1/125, 0x98 1/4000, 0x0C Bulb; unknown raw shows hex; missing value is skipped and named; settings survive a round trip.
- [ ] Built-in "Call" preset: 1/60, lowest listed aperture, ISO auto.

### Task 4: Camera session
**Files:** `Sources/EOSWebcamKit/Camera.swift`
**Consumes:** Task 2. **Produces:** `final class Camera` with `onFrame: (Data, UInt64) -> Void`, `onState`, `onProperties`; `start()`, `stop() async`, `write(_:_:) async -> Bool`, `focusNow() async`
- [ ] One serial command queue; 5 ms retry on 0xA102; poll 0x9116 about twice a second between frames; discard the first frame after enabling live view; each command has a 3 s timeout; retry connection every 2 s.
- [ ] Hardware check: 30 fps, write and restore each property, unplug and replug.

### Task 5: Pipeline
**Files:** `Sources/EOSWebcamKit/Pipeline.swift`, tests
**Produces:** `Crop.rect(source: CGSize, zoom: Double, panX: Double, panY: Double) -> CGRect`; `struct RateGate { mutating func admit(_ t: Double) -> Bool }`; `Pipeline.render(jpeg:adjust:framing:) -> CVPixelBuffer?`
- [ ] Tests: 960x640 at zoom 1 gives 960x540 centred; zoom 2 gives 480x270; pan of 5 clamps inside; gate from 30 fps input yields 30, 24 and 15 (within 1) over a second; a corrupt JPEG returns nil; output is 1920x1080.

### Task 6: Virtual camera output
**Files:** `Sources/EOSWebcamKit/VirtualCamera.swift`
**Produces:** `final class VirtualCamera { func connect() -> Bool; func send(_ pb: CVPixelBuffer) -> Bool; func disconnect() }`
- [ ] Retry `connect()` every 2 s while LIVE and missing. Drop when the queue is full.
- [ ] Check with the reader from the spike: 1920x1080 at 30 fps, OBS closed.

### Task 7: App
**Files:** `Sources/EOSWebcam/App.swift`, `Model.swift`, `ContentView.swift`, `Preview.swift`, `Resources/Info.plist`, `build.sh`, `README.md`
- [ ] Layout as in the spec; menu bar icon; closing the window keeps LIVE; quit waits for `Camera.stop()`; disconnected card after 2 s; low-rate hint below 20 fps for 5 s.
- [ ] `build.sh` tests, builds release, assembles `EOS Webcam.app` with camera usage text, signs with the development certificate, falling back to ad hoc.
- [ ] Launch and look at it, light and dark.

### Task 8: Acceptance
- [ ] Received by a second program with OBS closed; controls written and restored; unplug test; delay measured; 60-minute run logging fps and memory; fresh review of the code. Record results in the spec.
