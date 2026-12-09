# SnapLens

A small macOS menu bar app for screenshots and screen recording.

Created by **Hamed Pakdaman**.

## Features

- **Capture Region** — select an area, save a PNG. Shows the mouse position before you drag.
- **Window capture** — press Space in the selection overlay, then click a window to capture just that window.
- **Corner preview** — small preview after each capture; drag it into any app or click to open. Hover for Copy, Share, Show in Finder and Delete; right-click for the full menu. Flashes when drawing updates the clipboard.
- **Scrolling Capture** — capture a long page by scrolling; frames are stitched into one image.
- **Record Region** — record part of the screen to an MP4.
- **Drawing tools** — pen, arrow, rectangle and text on top of a fresh screenshot, with undo.
- **Share link** — upload an image and copy a public link (only when you click Share). Pick a host in Settings (sxcu.net, pixhost.to, pomf.lain.la, ImgBB with your own key, freeimage.host) or use Auto, which races hosts and keeps the first working link. Every link is checked before you get it; falls back to other hosts and to the other network path (proxy/direct). Live progress, Retry, Markdown copy and Remove from web (sxcu).
- **Recent captures** — grid in the menu: click to copy, hover to share or show in Finder.
- **Clipboard** — copy the image and/or the file reference after each capture.
- **Auto cleanup** — move old captures to the Trash after 1 / 7 / 30 / 90 days.
- **Upload proxy** — system, none, or custom HTTP / SOCKS5.
- **Launch at login**.

## Shortcuts

| Action                    | Shortcut |
|---------------------------|----------|
| Capture region            | ⌘⇧1      |
| Record region (start/stop)| ⌘⇧2      |
| Scrolling capture         | ⌘⇧9      |

Stop a recording with ⌘⇧2, not from the menu.

## Requirements

- macOS 14 or newer
- Screen Recording permission (System Settings → Privacy & Security)

## Build

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
./build.sh
```

The script generates the Xcode project, builds Release, signs it with the
`SnapLens Self-Sign` identity, installs it to `/Applications` and relaunches it.

Using a stable signing identity keeps the Screen Recording permission between builds.

## Project layout

```
SnapLens/
  App/        app entry, state, capture coordinator
  Capture/    screenshot, scroll capture, recorder, storage
  Annotate/   drawing tools
  Overlay/    region selection overlay
  Share/      image upload (with fallback hosts) + link panel
  Hotkeys/    global shortcuts
  Views/      menu and settings UI
  Util/       helpers
```

## Author

Hamed Pakdaman — © 2026
