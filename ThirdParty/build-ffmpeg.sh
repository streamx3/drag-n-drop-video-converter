#!/bin/bash
# Builds ThirdParty/lib/libFFmpegTools.a: FFmpeg with x264, x265, SVT-AV1, libvpx, dav1d and Opus, as one static
# library for Apple silicon and Intel. The app links it. Sources are the official releases, pinned by checksum.
#
#   ThirdParty/build-ffmpeg.sh            needs Xcode, cmake, meson, ninja and pkg-config; takes about ten minutes
#   WORK=/some/dir ThirdParty/build-ffmpeg.sh    keeps the downloads and build files there instead of deleting them
set -euo pipefail
cd "$(dirname "$0")"
HERE=$PWD
MIN_MACOS=15.0
JOBS=${JOBS:-$(( ($(sysctl -n hw.ncpu) + 1) / 2 ))}      # per architecture; both are built at the same time

if [ -z "${WORK:-}" ]; then WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT; fi
mkdir -p "$WORK/dl"; WORK=$(cd "$WORK" && pwd -P)

# ---------------------------------------------------------------- sources
fetch() { # name url sha256
    local file="$WORK/dl/$1"
    [ -f "$file" ] || curl -fsSL --retry 2 -o "$file" "$2"
    echo "$3  $file" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $1" >&2; exit 1; }
}
X264_REV=b35605ace3ddf7c1a5d67a2eb553f034aef41d55          # r3222
fetch ffmpeg.tar.xz   https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz 1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
fetch x265.tar.gz     https://github.com/Multicorewareinc/x265/releases/download/4.4/x265_4.4.tar.gz b33b181351b004994cc02a92b4d24f389c2d666caf5edb8a96a43422e0989aee
fetch svt-av1.tar.bz2 https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v4.3.0/SVT-AV1-v4.3.0.tar.bz2 9223ce06e6172ad41357ed23b3b00f036e03794b86b0e20ea9ccb3f648b8955d
fetch libvpx.tar.gz   https://github.com/webmproject/libvpx/archive/refs/tags/v1.17.0.tar.gz 1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a
fetch dav1d.tar.bz2   https://code.videolan.org/videolan/dav1d/-/archive/1.5.5/dav1d-1.5.5.tar.bz2 afc5378daba30eafd11d7b4f0ec863270d7b175f38393a2e1e0ff76f3a45c8b9
fetch opus.tar.gz     https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.1.tar.gz 6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
fetch nasm.tar.xz     https://www.nasm.us/pub/nasm/releasebuilds/3.02/nasm-3.02.tar.xz 87336eba53b4acfe917424ab5d500d2b0054d9f5148d35c2273ccf2cfb712f0d
if [ "$(git -C "$WORK/dl/x264" rev-parse HEAD 2>/dev/null)" != "$X264_REV" ]; then
    git init -q "$WORK/dl/x264"
    git -C "$WORK/dl/x264" fetch -q --depth 1 https://code.videolan.org/videolan/x264.git "$X264_REV"
    git -C "$WORK/dl/x264" checkout -q "$X264_REV"
fi

# The Intel assembly needs nasm. It is a build tool only and never reaches the app. The wrapper makes it mark its
# output as built for macOS; without that, Xcode warns about every one of these files.
if [ ! -x "$WORK/nasm/nasm" ]; then
    mkdir -p "$WORK/nasm"
    tar -xf "$WORK/dl/nasm.tar.xz" -C "$WORK/nasm" --strip-components 1
    (cd "$WORK/nasm" && ./configure && make -j"$JOBS" nasm) >"$WORK/nasm.log" 2>&1
fi
mkdir -p "$WORK/bin"
printf '#!/bin/sh\nexec "%s" --pragma "macho build_version macos, %s" "$@"\n' "$WORK/nasm/nasm" "${MIN_MACOS/./, }" \
    >"$WORK/bin/nasm"
chmod +x "$WORK/bin/nasm"
export PATH="$WORK/bin:$PATH"

# ---------------------------------------------------------------- one architecture
build() { # arm64 | x86_64
    local arch=$1 top="$WORK/$1" out="$WORK/$1/out"
    local flags="-arch $arch -mmacosx-version-min=$MIN_MACOS -ffile-prefix-map=$WORK=."
    local host=x86_64-apple-darwin cpu=x86_64 cross=()
    [ "$arch" = arm64 ] && host=aarch64-apple-darwin cpu=aarch64
    [ "$arch" != "$(uname -m)" ] && cross=(-DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR="$arch")
    rm -rf "$top"; mkdir -p "$top" "$out"
    for name in ffmpeg.tar.xz x265.tar.gz svt-av1.tar.bz2 libvpx.tar.gz dav1d.tar.bz2 opus.tar.gz; do
        mkdir -p "$top/${name%%.tar*}"; tar -xf "$WORK/dl/$name" -C "$top/${name%%.tar*}" --strip-components 1
    done
    cp -R "$WORK/dl/x264" "$top/x264"
    # Only the libraries built here may be found, never Homebrew's.
    export PKG_CONFIG_LIBDIR="$out/lib/pkgconfig" PKG_CONFIG_PATH=
    export MACOSX_DEPLOYMENT_TARGET=$MIN_MACOS
    local cmake=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out" -DCMAKE_INSTALL_LIBDIR=lib
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS -DCMAKE_POLICY_VERSION_MINIMUM=3.5
        -DCMAKE_C_FLAGS="-ffile-prefix-map=$WORK=." -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$WORK=."
        ${cross[@]+"${cross[@]}"})

    echo "[$arch] x264"; cd "$top/x264"
    local as=(); [ "$arch" = x86_64 ] && as=(AS=nasm)
    env CC="clang -arch $arch" ${as[@]+"${as[@]}"} ./configure --prefix="$out" --host=$host --enable-static --enable-pic \
        --disable-cli --disable-opencl --extra-cflags="$flags" --extra-ldflags="$flags"
    make -j"$JOBS" install-lib-static

    echo "[$arch] x265"
    cmake -S "$top/x265/source" -B "$top/x265/b" "${cmake[@]}" -DENABLE_SHARED=OFF -DENABLE_CLI=OFF
    ninja -j"$JOBS" -C "$top/x265/b" install

    echo "[$arch] SVT-AV1"
    cmake -S "$top/svt-av1" -B "$top/svt-av1/b" "${cmake[@]}" -DBUILD_SHARED_LIBS=OFF -DBUILD_APPS=OFF \
        -DBUILD_TESTING=OFF -DSVT_AV1_LTO=OFF
    ninja -j"$JOBS" -C "$top/svt-av1/b" install

    echo "[$arch] libvpx"; mkdir "$top/libvpx/b"; cd "$top/libvpx/b"
    ../configure --prefix="$out" --target="$arch-darwin24-gcc" --disable-vp8 --enable-vp9 --enable-pic --disable-examples \
        --disable-tools --disable-docs --disable-unit-tests --extra-cflags="$flags" --extra-cxxflags="$flags"
    sed -i '' "s|$WORK|.|g" vpx_config.c                    # it records its configure line in the library
    make -j"$JOBS" install

    echo "[$arch] dav1d"; cd "$top/dav1d"
    cat >cross.txt <<EOF
[binaries]
c = 'clang'
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'
nasm = 'nasm'
[built-in options]
c_args = ['-arch', '$arch', '-mmacosx-version-min=$MIN_MACOS', '-ffile-prefix-map=$WORK=.']
c_link_args = ['-arch', '$arch', '-mmacosx-version-min=$MIN_MACOS']
[host_machine]
system = 'darwin'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
EOF
    meson setup b --cross-file cross.txt --prefix="$out" --libdir=lib --buildtype=release --default-library=static \
        -Denable_tools=false -Denable_tests=false
    ninja -j"$JOBS" -C b install

    echo "[$arch] opus"; cd "$top/opus"
    ./configure --prefix="$out" --host=$host --disable-shared --enable-static --disable-doc --disable-extra-programs \
        CC="clang -arch $arch" CFLAGS="-O3 $flags"
    make -j"$JOBS" install

    # GPL parts are on; nothing "nonfree" is, so the result may be redistributed under the GPL.
    # The network is off: the app only ever reads the files that were dropped on it.
    echo "[$arch] ffmpeg"; cd "$top/ffmpeg"
    ./configure --arch="$arch" --target-os=darwin --enable-cross-compile --cc="clang -arch $arch" --cxx="clang++ -arch $arch" \
        --extra-cflags="-mmacosx-version-min=$MIN_MACOS" --extra-ldflags="-mmacosx-version-min=$MIN_MACOS" \
        --extra-libs=-liconv --pkg-config=pkg-config --pkg-config-flags=--static --enable-static --disable-shared --enable-pic \
        --disable-autodetect --disable-network --disable-doc --disable-debug --disable-ffplay \
        --disable-indevs --enable-indev=lavfi --disable-outdevs \
        --enable-zlib --enable-bzlib --enable-iconv --enable-videotoolbox --enable-audiotoolbox --enable-gpl \
        --enable-libx264 --enable-libx265 --enable-libsvtav1 --enable-libvpx --enable-libdav1d --enable-libopus
    # FFmpeg's two tools are compiled as functions, so that the app can call them.
    make -j"$JOBS" ffmpeg ffprobe
    rm fftools/ffmpeg.o fftools/ffprobe.o
    cp "$HERE/../App/FFmpegTools.h" .
    make fftools/ffmpeg.o ECFLAGS="-include FFmpegTools.h -Dmain=ffmpeg_tool_main"
    make fftools/ffprobe.o ECFLAGS="-include FFmpegTools.h -Dmain=ffprobe_tool_main"
    # Both contain the same helper code. Hide everything but the entry points, so that they fit in one program.
    printf 'include Makefile\nobjects-%%:\n\t@echo $(OBJS-$*)\n' >objects.mk
    local tool
    for tool in ffmpeg ffprobe; do
        ld -r -arch "$arch" -o "$top/$tool-tool.o" $(make -s -f objects.mk "objects-$tool") -exported_symbol "_${tool}_tool_main"
    done
    libtool -static -no_warning_for_no_symbols -o "$top/libFFmpegTools.a" "$top/ffmpeg-tool.o" "$top/ffprobe-tool.o" \
        libav*/libav*.a libsw*/libsw*.a "$out"/lib/lib{x264,x265,SvtAv1Enc,vpx,dav1d,opus}.a
    strip -S "$top/libFFmpegTools.a"
    echo "[$arch] done"
}

pids=()
for arch in arm64 x86_64; do
    (build $arch) >"$WORK/$arch.log" 2>&1 &
    pids+=($!)
    echo "building $arch, log: $WORK/$arch.log"
done
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
[ $failed = 0 ] || { tail -n 20 "$WORK"/arm64.log "$WORK"/x86_64.log >&2; exit 1; }

mkdir -p "$HERE/lib"
lipo -create "$WORK"/{arm64,x86_64}/libFFmpegTools.a -output "$HERE/lib/libFFmpegTools.a"
lipo -info "$HERE/lib/libFFmpegTools.a"
