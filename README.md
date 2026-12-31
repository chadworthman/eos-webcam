# EOS Webcam

Use a Canon EOS R100 as a webcam over USB on an Apple silicon Mac. Native Swift, no Canon software, no Rosetta.

Canon's EOS Webcam Utility Pro (2.3.70) is an Intel app, so it stops working when Rosetta does. This replaces it.

- 30 fps into Zoom, Meet, Teams, or anything else that takes a camera
- Shutter, aperture, ISO, white balance, picture style and focus, set from the Mac
- **Auto** looks at the picture and picks settings; **Undo** puts yours back
- Exposure, contrast, saturation, warmth, sharpen, zoom and pan, live
- Presets, continuous autofocus, automatic reconnect
- **Room blur**: keeps you sharp and blurs what is behind you, all on the Mac
- **Cinematic** preset: 24 fps, film-style colour, blurred room, widescreen bars
- **Focus pull**: drift out of focus and back, using the real lens (⌃⌥⌘F)
- **Be right back**: blur out to a countdown, then come back into focus (⌃⌥⌘B)
- **Terminal**: turn yourself into coloured text (⌃⌥⌘T)
- **32-bit**: chunky pixels and dithered colour, like a 90s console game (⌃⌥⌘P)

## Install

Needs macOS 15 or later and Xcode. Built and tested on macOS 27 with an M2 Pro.

1. `brew install --cask obs`. Open OBS once, click **Start Virtual Camera**, approve it in System Settings, then quit. OBS has to stay installed, but not running.
2. `./build.sh`
3. Move `build/EOS Webcam.app` to Applications.

## Use

1. Turn the camera's Wi-Fi off, connect USB, and set the dial to **M**.
2. Open EOS Webcam and press **Auto**.
3. In your call app, pick **OBS Virtual Camera**.

The hotkeys work while your call app is in front. **Reset** puts every control back to its default. For black and white, turn Saturation all the way down.

Closing the window keeps LIVE running. Look for the camera icon in the menu bar.

## Good to know

- The R100 sends 960x640 over USB. After cropping to 16:9 that's 960x540 of real detail, scaled up to 1080p.
- Video runs about 0.1 s behind real life.
- There's no audio over USB. Use any mic.
- In full auto, dim light drags the frame rate down. M holds it.
- Long calls need a full battery or a mains adapter.
- Only the R100 has been tested. Other EOS cameras may partly work.

## How it works

```
R100 --USB--> ImageCaptureCore --> Core Image --> OBS Virtual Camera --> call app
              (Canon PTP)          (tune, crop, scale)
```

Making a virtual camera needs a paid Apple developer account. OBS already has an approved one that accepts frames from other apps, so this borrows it.

The camera commands are written up in the [design](docs/superpowers/specs/2026-12-30-eos-webcam-design.md#appendix-camera-commands-proven-to-work).

## Tests

```sh
swift test
EOS_HARDWARE=1 swift test --filter HardwareTests   # changes and restores every control; quit the app first
```

## License

[MIT](LICENSE). Not affiliated with Canon or OBS.
