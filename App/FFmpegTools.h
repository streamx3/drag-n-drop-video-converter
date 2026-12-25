// The entry points of ThirdParty/lib/libFFmpegTools.a, which ThirdParty/build-ffmpeg.sh builds.
// Each is the `main` of FFmpeg's command-line tool of that name. Call one at most once per process.
int ffmpeg_tool_main(int argc, char **argv);
int ffprobe_tool_main(int argc, char **argv);
