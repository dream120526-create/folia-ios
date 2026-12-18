#!/bin/bash
# Build LGPL FFmpeg static libraries for iOS arm64 (device) on a macOS runner.
# Output: Vendor/FFmpeg/{include,lib,Modules/CFFmpeg}
# The repo ships no binaries; this script runs in CI and is cached by version.
set -euo pipefail

FFMPEG_VERSION="${FFMPEG_VERSION:-7.1.1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/FFmpeg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -f "$OUT/lib/libavcodec.a" ] && [ -f "$OUT/Modules/CFFmpeg/module.modulemap" ]; then
  echo "FFmpeg already present at $OUT, skipping build."
  exit 0
fi

echo "Downloading FFmpeg $FFMPEG_VERSION ..."
curl -fsSL "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" -o "$WORK/ffmpeg.tar.xz"
tar -xf "$WORK/ffmpeg.tar.xz" -C "$WORK"
cd "$WORK/ffmpeg-${FFMPEG_VERSION}"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos --find clang)"

# LGPL build: no --enable-gpl, no --enable-nonfree. Local-file focus: network off.
./configure \
  --prefix="$OUT" \
  --enable-cross-compile \
  --target-os=darwin \
  --arch=arm64 \
  --cc="$CC" \
  --sysroot="$SDK" \
  --extra-cflags="-arch arm64 -mios-version-min=16.0 -Wno-nullability-completeness" \
  --extra-ldflags="-arch arm64 -mios-version-min=16.0" \
  --enable-static \
  --disable-shared \
  --disable-programs \
  --disable-doc \
  --disable-network \
  --disable-autodetect \
  --disable-avdevice \
  --enable-zlib \
  --enable-bzlib \
  --enable-iconv \
  --enable-pic \
  --disable-securetransport \
  --disable-videotoolbox \
  --disable-audiotoolbox

make -j"$(sysctl -n hw.ncpu)"
make install

# CFFmpeg Swift module: umbrella shim + link directives.
mkdir -p "$OUT/Modules/CFFmpeg"
cat > "$OUT/Modules/CFFmpeg/shim.h" <<'EOF'
#ifndef CFFMPEG_SHIM_H
#define CFFMPEG_SHIM_H
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/opt.h>
#include <libavutil/imgutils.h>
#include <libavutil/channel_layout.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersrc.h>
#include <libavfilter/buffersink.h>
#endif
EOF
cat > "$OUT/Modules/CFFmpeg/module.modulemap" <<'EOF'
module CFFmpeg {
  header "shim.h"
  link "avformat"
  link "avcodec"
  link "avutil"
  link "swresample"
  link "swscale"
  link "avfilter"
  link "z"
  link "bz2"
  link "iconv"
  export *
}
EOF

echo "FFmpeg static libs installed:"
ls -la "$OUT/lib"