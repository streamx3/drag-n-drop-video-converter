# How it looks and works

Drag&Drop Video Converter is one small window. It shows one thing at a time.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/window-dark.png">
  <img src="images/window-light.png" width="800" alt="Three states of the window: Drag and drop a video; converting, 69% in the center of a ring; and the finished Holiday.mp4 to drag out">
</picture>

1. **Drag and drop a video.** Drop one or more files anywhere on the window, or use File > Open…. The bar at the bottom shows what
   you will get.
2. **Wait.** The ring fills from cyan to violet, with the percentage in its center. With several files, a line above it
   counts them ("2 of 5"). Everything else is hidden. Cancel, or the Esc key, stops the conversion. More files can be
   dropped at any time; they wait their turn.
3. **Drag it out.** Drag the finished file to Finder, a chat, a mail message or an upload page. Click it to show it in
   Finder.

## Play the result

Press Space, or choose File > Play Preview. The result opens in a window of its own and plays without sound; turn the
sound on in the player's controls. Space or Esc closes it. With several results, the left and right arrow keys go
through them.

Every format plays, also those QuickTime can't open. For VP9 and AV1 the app first makes a quick copy, which can take a
while with a long video.

## Float on Top

Click the pin in the top corner to keep the window above all others, for example while you look for a video in Finder.
Click it again to let go. The app remembers the choice. Window > Float on Top does the same; to find it from the
keyboard, press Command-Shift-/ and type its name.

## Settings

Click the bar at the bottom, or press Command-comma, to choose what the next files become.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/settings-dark.png">
  <img src="images/settings-light.png" width="400" alt="The settings panel with Format, Codec, Quality and Max size">
</picture>

- **Format:** MP4, MOV, MKV, WebM, GIF, or audio only (M4A).
- **Codec:** the ones the chosen format can hold, out of H.264, HEVC, AV1 and VP9. MP4 with H.264 plays everywhere.
- **Quality:** High keeps the most detail, Small makes the smallest file.
- **Max size:** limits the shorter side of the picture, for example to 1080 pixels. Small videos are never enlarged.
