# EOS Webcam: design

Status: approved 2026-12-30, being built

## Intent
Use a Canon EOS R100 over USB as a webcam for video calls. The point is better image quality from the larger sensor (blur, low light, colour) than a normal webcam. It replaces Canon's EOS Webcam Utility Pro, whose main app is Intel-only and will stop working when Rosetta goes.

One user, one Mac: Apple silicon (M2 Pro), macOS 27.2.1. No paid Apple Developer account.

## Goals
- Open the app, join a call, pick the camera. OBS stays closed.
- Steady 30 fps in normal light.
- Camera controls and image tuning, visible live, remembered between launches.
- Recover by itself when the camera is unplugged, sleeps or is switched off.

## Non-goals
- Distribution to other people, App Store, notarisation.
- Other camera models, recording, taking stills, background replacement, face tracking.
- Audio from the R100: its USB connection exposes no audio device.

## Anti-goals
- Needing Canon software, Rosetta, or OBS running.
- Presenting upscaling as real resolution.
- Leaving the camera in a changed or locked state on exit.

## Measured facts (2026-12-30, on this Mac and camera)
| Fact | Result |
|---|---|
| Access | ImageCaptureCore `requestSendPTPCommand`; no extra libraries |
| Live view size | 960x640 JPEG, about 300 KB (EVF output = 2) |
| Rate, lit scene | 30 fps, median gap 33 ms, worst 67 ms |
| Rate, near-black scene in full auto | 7.7 fps |
| Decode, crop, upscale and send | 3-4 ms per frame |
| To OBS Virtual Camera with OBS closed | 30 fps received at 1920x1080, 741 of 741 sent |
| Controls in full auto (A+) | locked |
| Controls in M | see below; ISO write and restore confirmed during a session |

Controls reported in M with the current lens: aperture f/4.5-f/22, shutter bulb to 1/4000, ISO auto and 100-12800, 10 white balance modes, 2500-10000 K in 100 K steps, 11 picture styles, 2 focus modes. All controls the app shows were written, read back and restored on the camera.

Focus: D1C9 = 1 (continuous) refocused by itself within about half a second after the lens was driven out of focus; D1C9 = 0 left it blurred. 0x9154 then 0x9160 focuses once. The app's Focus control is D1C9, not D108.

Delay: median 106 ms (81-121) from screen flash to a receiving app, including the monitor's own lag, at 1/30.

Not yet measured: long-session stability, unplug and replug.

## Approaches
- **A. App with its own camera extension.** Cleanest, but needs a paid Apple account. Ruled out.
- **B. App feeding OBS Virtual Camera directly. Chosen.** Free, and proven above. Costs: OBS stays installed, the camera is named "OBS Virtual Camera", and an OBS update could break it. Fallback: OBS running and capturing the app's preview window.
- **C. HDMI capture card.** Probably sharper, but needs hardware and leaves tuning mostly to camera menus.

## What the user sees
One window: preview on the left, controls on the right. Follows the system light/dark setting; the dark version is mid-tone.

    +--------------------------------------------+----------------------+
    |                                            | CAMERA               |
    |                                            | Shutter      [1/60 ] |
    |                                            | Aperture     [f/4.5] |
    |              live preview                  | ISO          [Auto ] |
    |                 16:9                       | White bal.   [5200K] |
    |                                            | Style        [Std  ] |
    |                                            | Focus        [AF   ] |
    |                                            |----------------------|
    |                                            | IMAGE                |
    |                                            | Exposure   ---o---   |
    |                                            | Contrast   ---o---   |
    |                                            | Saturation ---o---   |
    |                                            | Warmth     ---o---   |
    |                                            | Sharpen    --o----   |
    |                                            |----------------------|
    |                                            | FRAME                |
    |                                            | Zoom       o------   |
    |                                            | Mirror preview [x]   |
    |                                            | Rate         [30  ]  |
    +--------------------------------------------+----------------------+
    | R100 connected  30 fps  960x540 -> 1080p   [Preset v]   [ LIVE ]  |
    +-------------------------------------------------------------------+

- Drag the preview to reposition when zoomed. Double-click a slider to reset it.
- Presets save IMAGE, FRAME and CAMERA values by name.
- CAMERA lists only what the camera reports. If the list is empty, show "Turn the dial to M".
- LIVE starts and stops sending. When stopped, calls see OBS's placeholder. It starts on at launch.
- Closing the window keeps the feed running, with a menu bar icon. Quitting stops it.

## Output
- **Size is fixed at 1920x1080**, because OBS Virtual Camera accepts only that. Real detail is about 960x540 before zoom, so there is no output resolution menu.
- **Rate:** 30, 24 or 15 fps, made by dropping frames. Never invented frames.
- "Mirror preview" affects only the preview. Calls receive the unmirrored picture.

## Structure
| Part | Job |
|---|---|
| Camera | Session, PTP commands, live view loop, property reads and writes, reconnect |
| Pipeline | Decode, crop, adjust, upscale with Core Image on the GPU |
| Virtual camera output | Find OBS's device and send frames to its input stream |
| Settings | Presets and last-used values |
| UI | SwiftUI window and menu bar icon |

Swift only, no third-party packages. Built by one script into a normal app, signed with the development certificate already on this Mac. Write fresh code: OBS is GPL, so use its source as a reference for behaviour only.

## Behaviour when things go wrong
| Case | Behaviour |
|---|---|
| Camera missing, asleep or unplugged | Hold the last frame 2 s, then a plain "camera disconnected" card; retry until it returns |
| OBS camera missing or not approved | Say so, with a button that opens the right settings page |
| Frame queue full | Drop the frame, never build up delay |
| Below 20 fps for 5 s | Suggest more light or a faster shutter |
| Quit or crash | On quit, restore the original live view output and release the camera. On next launch, recover from a crash by doing the same first |

Camera values the user sets stay set on quit; only session state is restored.

## Calls made on the user's behalf
- **Focus:** continuous autofocus on a moving person is the aim. Test it first, before building the UI. If live view doesn't refocus by itself, add a "Focus now" button and an optional repeat; if that hunts visibly, set focus once and hold it.
- **Whose settings win:** the camera's. On connect the app reads and shows the camera's current values and writes only when the user moves a control or picks a preset. IMAGE and FRAME values are the app's own and are restored at launch. If a preset value is rejected, keep the camera's value and say which one.
- **Dim light:** frame rate wins, then brightness, then noise. A built-in "Call" preset sets 1/60, widest aperture and ISO auto. The app never changes exposure by itself.
- **Auto (requested during the build):** a button sets 1/60, widest aperture, auto ISO, auto white balance and continuous focus. It then measures the largest face, or the centre, corrects the shutter (never slower than 1/30) and trims exposure by up to one stop. Undo restores what was there before.
- **Scenes (requested during the build):** focus pull drives the lens 10 medium steps out and back (0x9155, step 2, 0x8000 for the return), about 0.65 s each way at a steady 30 fps. Be right back does the same, then fades to a countdown over a blurred still; nothing live is sent until the user returns. Terminal mode redraws the picture as text and is off at every launch.
- **Room blur:** Vision person segmentation (balanced) on a 512x288 copy. The person is cut out before blurring so they leave no halo, and the blur runs at half size. About 14 ms a frame, against 2 without.
- **Cinematic preset:** 24 fps at 1/50, widest aperture, Film 0.7 (cool shadows, warm highlights, vignette), Room blur 0.5 and 2.39:1 bars. Keeps the user's exposure, sharpening, zoom and pan. Undo for 15 seconds.
- **Reset:** every control to its default, with Undo for 15 seconds. Saved presets are kept.
- **Shutter menu:** speeds slower than 1/30 are hidden, as they can't deliver 30 fps.
- **Delay:** drop frames rather than queue them. Target under 100 ms from scene to virtual camera. Above that, propose the mic stage.
- **Power:** while LIVE is on, keep the camera awake. With LIVE off and the window closed, stop live view and release the camera so it can sleep. A long session needs a full battery or mains adapter; note battery life during the 60-minute run.
- **Normal light**, for testing: M mode, "Call" preset, the user's usual lit desk.

## Second stage: mic
The user will usually use another mic (a Volt 476P is attached). First measure video delay. If it is over 100 ms, design an optional virtual mic that passes a chosen input and channel through with adjustable delay and level. That needs an audio driver and an admin password, so it gets its own approval. Otherwise skip it.

## Done when
- Zoom or Meet shows the R100 with OBS closed.
- A 60-minute run holds an average of at least 29 fps in normal light, with no growth in delay or memory.
- Unplug and replug recovers without restarting the app.
- Every camera control shown is written, read back and restored successfully.
- Video delay is measured and recorded here.

Automated tests cover PTP packet parsing (using saved bytes), property value names, crop maths and rate dropping. The rest is checked on the real camera.

## Left to the builder
Exact spacing and icons, slider ranges, retry timing, and file layout within the parts above.

## Appendix: camera commands proven to work
Little-endian. Command container: length u32, type u16 = 1, code u16, transaction u32, then u32 parameters. The response code is at byte 6 of the response; 0x2001 is OK.

| Step | Command |
|---|---|
| Start session | 0x9114 (1), then 0x9115 (1) |
| Read state and changes | 0x9116; records are size u32, type u32, then data. 0xC189 = value (property, value); 0xC18A = allowed values (property, type, count, values) |
| Write a property | 0x9110 with data: 12, property, value (each u32) |
| Live view on | write 0xD1B0 = 2; the original value was 1 |
| Get a frame | 0x9153 (0x200000, 0, 0); blocks are size u32, type u32, data; type 1 is the JPEG. 0xA102 = not ready, retry in about 5 ms |
| End session | write 0xD1B0 = 1, then 0x9115 (0), then 0x9114 (0) |

Properties: D101 aperture, D102 shutter, D103 ISO, D105 mode (3 = M, 22 = full auto), D108 focus mode, D109 white balance, D10A Kelvin, D110 picture style. ISO 0x48 = 100, 0x60 = 800, 0x80 = 12800.

The first frame after changing 0xD1B0 can be stale; discard it.

Virtual camera: find the CoreMediaIO device named "OBS Virtual Camera", use its second stream, `CMIOStreamCopyBufferQueue`, then `CMIODeviceStartStream`. Enqueue 1920x1080 BGRA sample buffers timed on the host clock.
