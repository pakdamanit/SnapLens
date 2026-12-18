<div align="center">
  <img src="SnapLens/Assets.xcassets/AppIcon.appiconset/icon_128x128.png" width="82" alt="SnapLens icon">
  <h1>SnapLens</h1>
  <p>Freeze a moment, capture a long page or record a walkthrough from the macOS menu bar.</p>
  <p><strong>macOS 14+</strong> · SwiftUI · ScreenCaptureKit</p>
  <img src="docs/SnapLens.png" width="360" alt="SnapLens menu with region capture, scrolling capture, recording and six sample thumbnails">
</div>

## 📸 Take a screenshot

Press **⌘⇧1** to freeze the screen, then drag over the area you want. To capture a single live window, press **Space** and click it. SnapLens includes covered parts of the window.

- **Annotate** with a pen, arrow, rectangle or text. Undo changes as you go.
- **Save a copy** to Documents or Pictures from the corner preview. Right-click for Downloads and more actions.
- **Drag the preview** into a message, or hover to keep it visible while you choose an action.
- **Find recent captures** in the menu. Click a thumbnail to copy it or use the Captures button to open the folder.

## 🎬 Capture more

- **Scrolling** joins overlapping frames into one image. Select the scrolling content and keep the page in front. With Accessibility permission, SnapLens scrolls automatically. Choose **Manual** to take over at any time. If alignment is lost, SnapLens briefly backs up and retries with smaller steps. If it pauses, click **Resume** and scroll up slowly until the frames reconnect. Automatic scrolling then continues. Click **Done** or press ⌘⇧9 to save.
- **Record** saves a region of the screen as an MP4. Press **⌘⇧7** again to stop.

## 🔗 Sharing and preferences

> [!IMPORTANT]
> Choosing Share Link uploads the image to a public image host. Auto mode may send it to multiple hosts. Avoid sharing sensitive captures.

- **Share link** — upload an image and copy a public link (only when you click Share). Pick a host in Settings (sxcu.net, pixhost.to, pomf.lain.la, ImgBB with your own key, freeimage.host) or use Auto, which races hosts and keeps the first working link. Every link is checked before you get it; falls back to other hosts and to the other network path (proxy/direct). Live progress, Retry, Markdown copy and Remove from web (sxcu).
- **Clipboard** — copy the image and/or the file reference after each capture.
- **Auto cleanup** — move old captures to the Trash after 1 / 7 / 30 / 90 days.
- **Upload proxy** — system, none, or custom HTTP / SOCKS5.
- **Launch at login**.

## ⌨️ Shortcuts

| Action                    | Shortcut |
|---------------------------|----------|
| Capture region            | ⌘⇧1      |
| Record region (start/stop)| ⌘⇧7      |
| Scrolling capture         | ⌘⇧9      |

## 🔐 Requirements

- macOS 14 or newer
- Screen Recording permission (System Settings → Privacy & Security)

## 🛠️ Build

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
