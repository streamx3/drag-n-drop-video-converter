# Drag&Drop Video Converter

Simple easy to use video converter for the Mac: a tiny window. Drop a video on it, wait, drag the result out.

- Drop one or more files on the window (or use File > Open…). Conversion starts right away. Files can come from
  Finder, and from apps that hand over a copy, such as Photos or Mail.
- The bar at the bottom shows what you will get, for example "→ MP4 · H.264". Click it to pick the format, quality and
  size before you drop.
- When the file is ready, drag it out of the window: to Finder, a chat, a mail message, an upload page. Click it to
  show it in Finder.

Formats: MP4 (H.264), MP4 (HEVC), WebM (VP9), GIF, audio only (M4A).

## Requirements

- macOS 15 or later.
- ffmpeg, installed by you: `brew install ffmpeg`. The app runs the ffmpeg and ffprobe it finds in `/opt/homebrew/bin`
  or `/usr/local/bin`. It does not include them. Your shell's `PATH` is searched only when the app is started from a
  terminal.
- To build it: Xcode 26 or later (Swift 6.2).

## Build, test, run

```sh
xcodebuild -project DragConvert.xcodeproj -scheme DragConvert -destination platform=macOS,arch=arm64 -derivedDataPath build build
xcodebuild -project DragConvert.xcodeproj -scheme DragConvert -destination platform=macOS,arch=arm64 -derivedDataPath build \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 60 test
open "build/Build/Products/Debug/Drag'n'Drop Video Converter.app"
```

To install it, build the Release configuration and copy the app into `/Applications`:

```sh
xcodebuild -project DragConvert.xcodeproj -scheme DragConvert -configuration Release -destination generic/platform=macOS -derivedDataPath build build
ditto "build/Build/Products/Release/Drag'n'Drop Video Converter.app" "/Applications/Drag'n'Drop Video Converter.app"
```

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and committed.
Run `xcodegen generate` only after changing `project.yml`. New Swift files in `App/` or `Tests/` need no regeneration.

## Good to know

- Converted files are kept in `~/Library/Caches/io.github.streamx3.DragConvert/Outputs` for a day and removed at a later launch.
  Drag out what you want to keep. A new drop replaces what the window shows, but earlier results stay in that folder
  for the day: with an empty window, File > Reveal Results in Finder opens it.
- Results carry no metadata from the source: no GPS location, no camera model, no title, no original date.
- Interlaced video (tapes, DVDs, TV recordings) is deinterlaced. HDR video becomes SDR.
- If a drag from Photos does not start a conversion, use File > Export in Photos first, then drop the exported file.
- The Mac does not go to sleep on its own while a conversion runs.
- Quitting or closing the window stops a running conversion.
- To see the "ffmpeg not found" screen without uninstalling anything:
  `open --env DRAGCONVERT_NO_FFMPEG=1 "build/Build/Products/Debug/Drag'n'Drop Video Converter.app"`

## License

MIT. See `LICENSE`.
