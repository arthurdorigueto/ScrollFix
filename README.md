# ScrollFix

Mouse scrolling on macOS without acceleration: each wheel notch moves a fixed distance, configurable per app.

- Distance per notch in pixels or lines, different for each app
- Shift multiplies the distance (4× by default)
- Optional constant-speed smoothing and per-app direction inversion
- Leaves trackpads and Magic Mouse alone; Ctrl/Cmd + wheel (zoom) passes through
- Runs in the background with no menu bar icon; opening the app shows the settings

Built for personal use and tested only on macOS 27, with one mouse.

## Install

Requires Xcode (or the Command Line Tools).

```sh
sh build.sh
```

This builds, installs to `/Applications/ScrollFix.app` and launches it. Then allow the app in **System Settings → Privacy & Security → Accessibility** (and in **Input Monitoring** if the settings window asks for it).

On first run it registers itself to launch at login; you can turn that off in the settings window.

The app is ad-hoc signed, so **after every rebuild you have to remove it from the Accessibility list and add it again**.

## Configuration

Use the settings window, or edit `~/.config/scrollfix/config.json`. Changes apply on the next scroll.

Some terminals count events instead of pixels. If the distance changes with how fast you spin the wheel, set `smoothMs` to `0` for that app.

## Debugging

`debug.swift` only listens to scroll events and compares what the mouse sends, what macOS delivers and what reaches the app:

```sh
mkdir -p build
swiftc -O -swift-version 5 debug.swift -o build/scrolldebug
build/scrolldebug
```

The full log goes to `~/Library/Logs/ScrollFix-debug.log`. Your terminal needs the same permissions.
