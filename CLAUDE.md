# EOS Webcam

Canon EOS R100 over USB to OBS Virtual Camera. Swift, SwiftPM, no third-party packages.
Design, measurements and camera commands: `docs/superpowers/specs/2026-12-30-eos-webcam-design.md`.

## Commands
- `swift test`: no camera needed.
- `EOS_HARDWARE=1 swift test --filter HardwareTests`: real camera, dial on M, app closed. Restores what it changes.
- `./build.sh [--skip-tests]`: builds and signs `build/EOS Webcam.app`. Quit and reopen the app to run the new build.

## Layout
- `Sources/EOSWebcamKit/Camera.swift`: session, live view loop, reconnect
- `PTP.swift`: packing and parsing. `Properties.swift`: camera value names
- `Pipeline.swift`: crop, adjust, scale. `AutoTune.swift`, `AutoUndo.swift`: the Auto button
- `Backdrop.swift`: finds the person, blurs the room
- `Terminal.swift`, `Pixels.swift`, `Away.swift`: text mode, 32-bit look, and the "Be right back" timing
- `VirtualCamera.swift`: sends to OBS's device
- `Sources/EOSWebcam`: SwiftUI app. `Model.swift` holds state; `Feed` runs off the main thread

## Rules
- One camera command at a time, all through the loop task in `Camera`.
- Always restore live view output (D1B0 = 1) and release the camera on stop and quit.
- The camera's own values win on connect. Write only when the user acts.
- Drop late frames; never queue them.
- Output is always 1920x1080 BGRA, because OBS's device accepts nothing else. Don't present it as real resolution.
- CoreMediaIO calls can block. Keep them off the main thread.
- OBS is GPL. Read it for behaviour, don't copy its code.
- New fields in `ImageAdjust` or `Framing` need a default in `init(from:)`, or saved settings are lost.

- Terminal and 32-bit are always off at launch, so it never surprises anyone on a call.
- A focus pull turns continuous autofocus off. `Camera.heldFocus` must always put it back, including after a reconnect.

## Gotchas
- ISO, shutter and the rest report empty lists unless the dial is on M (or a mode that allows them).
- The camera takes 1 to 5 seconds to connect. Wait before measuring frame rate.
- The first frame after changing live view output can be stale.
