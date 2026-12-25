# Rules for this repository

## Builds: leave one copy of the app

Unless the user asks otherwise, when a piece of work is done:

1. Test everything that needs testing first. Build and test commands are in `README.md`.
2. Once it works, put the Release build in `/Applications/Drag'n'Drop Video Converter.app`, replacing the old one.
   That is the only built copy to keep. Remove the old bundle before copying, so files are never overwritten under a
   running app.
3. Do not keep Debug builds, and do not keep other Release builds. Unregister each with `lsregister -u <path to .app>`,
   so that macOS forgets it, then delete it.
4. Remove everything else the work left in the repository: the whole `build/` folder, logs, test results, screenshots.
   Keep `ThirdParty/lib/` (ignored by git): every build links the FFmpeg library in it, and
   `ThirdParty/build-ffmpeg.sh` needs about ten minutes to make it again.

`lsregister` is in
`/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/`.
