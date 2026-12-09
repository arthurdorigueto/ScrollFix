# ScrollFix

Mouse scrolling on macOS without acceleration: each wheel notch moves a fixed distance, configurable per app.

- Distance per notch in pixels or lines, different for each app
- Shift multiplies the distance (4× by default)
- Optional constant-speed smoothing and per-app direction inversion
- Leaves trackpads and Magic Mouse alone; Ctrl/Cmd + wheel (zoom) passes through
- Runs in the background with no menu bar icon; opening the app shows the settings

<img src="docs/settings.png" width="600" alt="ScrollFix settings window">

Built for personal use and tested only on macOS 27, with one mouse.

## Download

Get `ScrollFix.zip` from the [latest release](https://github.com/arthurdorigueto/ScrollFix/releases/latest). It is a universal build for macOS 13 or later.

1. Unzip it and move `ScrollFix.app` to **Applications**.
2. Open it. The app is not notarized, so macOS blocks it the first time: go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Allow ScrollFix under **Privacy & Security → Accessibility** (and **Input Monitoring** if the settings window asks). If the warning stays, quit and reopen the app.

On first run it registers itself to launch at login; you can turn that off in the settings window.

Release builds are ad-hoc signed, so after updating you have to remove ScrollFix from the Accessibility list and add it again.

## Build from source

Requires Xcode (or the Command Line Tools).

```sh
sh build.sh
```

This builds, installs to `/Applications/ScrollFix.app` and launches it. It signs with your "Apple Development" certificate if you have one, so the permission survives rebuilds; otherwise it signs ad-hoc.

Pushing a `v*` tag builds the app on GitHub Actions and publishes a release.

## Configuration

Open the app to see the settings window (drag apps by the handle to reorder them), or edit `~/.config/scrollfix/config.json`. Changes apply on the next scroll.

Some terminals count events instead of pixels. If the distance changes with how fast you spin the wheel, set `smoothMs` to `0` for that app.

## Debugging

`debug.swift` only listens to scroll events and compares what the mouse sends, what macOS delivers and what reaches the app:

```sh
mkdir -p build
swiftc -O -swift-version 5 debug.swift -o build/scrolldebug
build/scrolldebug
```

The full log goes to `~/Library/Logs/ScrollFix-debug.log`. Your terminal needs the same permissions.

## License

[MIT](LICENSE)
