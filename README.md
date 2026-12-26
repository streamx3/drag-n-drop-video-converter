# Drag&Drop Video Converter

Simple easy to use video converter for the Mac: a tiny window. Drop a video on it, wait, drag the result out.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
  <img src="docs/images/window-light.png" width="800" alt="Three states of the window: Drag and drop a video; converting, 69% in the center of a ring; and the finished Holiday.mp4 to drag out">
</picture>

More pictures and a description are in [docs](docs/README.md).

- Drop one or more files on the window (or use File > Open…). Conversion starts right away. Files can come from
  Finder, and from apps that hand over a copy, such as Photos or Mail.
- The bar at the bottom shows what you will get, for example "→ MP4 · H.264". Click it to pick the format, codec,
  quality and size before you drop.
- When the file is ready, drag it out of the window: to Finder, a chat, a mail message, an upload page. Click it to
  show it in Finder.
- Press Space to play the result first, without sound until you turn it on.
- Click the pin in the top corner to keep the window above all others while you look for a video to drop.

It makes:

| Format | Video codecs | Sound |
| --- | --- | --- |
| MP4 | H.264, HEVC, AV1 | AAC |
| MOV | H.264, HEVC | AAC |
| MKV | H.264, HEVC, AV1, VP9 | AAC |
| WebM | VP9, AV1 | Opus |
| GIF | | none |
| M4A | none, audio only | AAC |

It reads nearly every kind of video file: MOV, MKV, MP4, WebM, AVI, WMV, MPEG and many more.

## Requirements

- macOS 15 or later.
- Nothing else to install. FFmpeg 9.1 is linked into the app, with x264, x265, SVT-AV1 (AV1), libvpx (VP9), dav1d and
  Opus.
- To build it: Xcode 26 or later (Swift 6.2), and `brew install cmake meson ninja pkg-config` for FFmpeg.

## Build, test, run

First build FFmpeg and the codecs. This is needed once: it downloads their official sources, checks them, and makes
`ThirdParty/lib/libFFmpegTools.a` for Apple silicon and Intel in about ten minutes.

```sh
ThirdParty/build-ffmpeg.sh
```

Then the app:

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
- QuickTime plays AV1 only on Macs with an M3 chip or later, and does not open MKV or WebM files. VLC plays everything.
- FFmpeg runs in a second copy of the app's own program (`DragConvert --ffmpeg …`), so that a conversion can be stopped
  at once and a damaged file cannot take the window down.

## License

Copyright © 2026 Andrii Shelestov. GNU General Public License, version 3 or later (GPL-3.0-or-later): see `LICENSE`.
x264 and x265, which are linked into the app, require it. Versions up to commit `13bcb3c` were MIT.

The libraries in the app keep their own licenses, listed in `App/Licenses.txt`. No "nonfree" part of FFmpeg is used.
