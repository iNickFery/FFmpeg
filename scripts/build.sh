#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="${RUNNER_TEMP:-$PROJECT_DIR/.work}"
DIST_DIR="$PROJECT_DIR/dist"
FFMPEG_VERSION="${FFMPEG_VERSION:-9.1}"
FFMPEG_VERSION="${FFMPEG_VERSION#v}"
NV_CODEC_HEADERS_VERSION="${NV_CODEC_HEADERS_VERSION:-n13.1.15.0}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
PREFIX="/opt/ffmpeg-full"
UBUNTU_BASELINE="${UBUNTU_BASELINE:-24.04}"
TARGET_ARCH="$(uname -m)"

case "$TARGET_ARCH" in
  x86_64|aarch64) ;;
  *) echo "Unsupported build architecture: $TARGET_ARCH" >&2; exit 1 ;;
esac
if [[ -n "${EXPECTED_ARCH:-}" && "$TARGET_ARCH" != "$EXPECTED_ARCH" ]]; then
  echo "Runner architecture mismatch: expected $EXPECTED_ARCH, got $TARGET_ARCH" >&2
  exit 1
fi

if [[ ! "$FFMPEG_VERSION" =~ ^[0-9]+\.[0-9]+([.][0-9]+)?$ ]]; then
  echo "Invalid FFMPEG_VERSION: $FFMPEG_VERSION" >&2
  exit 1
fi

mkdir -p "$WORK_DIR" "$DIST_DIR"
rm -rf "$WORK_DIR/ffmpeg-$FFMPEG_VERSION" "$WORK_DIR/rootfs"
rm -f "$DIST_DIR"/*
cd "$WORK_DIR"

SOURCE_ARCHIVE="ffmpeg-$FFMPEG_VERSION.tar.xz"
SOURCE_URL="https://ffmpeg.org/releases/$SOURCE_ARCHIVE"
curl --fail --location --retry 5 --retry-all-errors "$SOURCE_URL" -o "$SOURCE_ARCHIVE"
tar -xJf "$SOURCE_ARCHIVE"
cd "ffmpeg-$FFMPEG_VERSION"

# Required feature set. These are intentionally hard requirements.
REQUIRED_MODULES=(x264 x265 vpx lame opus vorbis libass freetype2 fontconfig fribidi sdl2 openssl)
for module in "${REQUIRED_MODULES[@]}"; do
  if ! pkg-config --exists "$module"; then
    echo "Required development module is missing: $module" >&2
    exit 1
  fi
done

CONFIG_FLAGS=(
  --prefix="$PREFIX"
  --bindir="$PREFIX/bin"
  --libdir="$PREFIX/lib"
  --datadir="$PREFIX/share/ffmpeg"
  --enable-gpl
  --enable-version3
  --enable-shared
  --disable-static
  --enable-pic
  --enable-openssl
  --enable-libx264
  --enable-libx265
  --enable-libvpx
  --enable-libmp3lame
  --enable-libopus
  --enable-libvorbis
  --enable-libass
  --enable-libfreetype
  --enable-libfontconfig
  --enable-libfribidi
  --enable-runtime-cpudetect
  --disable-debug
  --disable-doc
  --extra-cflags=-O3
  --extra-ldflags="-Wl,-rpath,\$ORIGIN/../lib:\$ORIGIN"
)

# Optional external codecs, filters, protocols and device backends.
# Only add a configure flag when its pkg-config module is present.
enable_if_pkg() {
  local module="$1"
  local flag="$2"
  if pkg-config --exists "$module"; then
    CONFIG_FLAGS+=("$flag")
    echo "Enabled $flag ($module)"
  else
    echo "Skipped $flag: pkg-config module '$module' not found"
  fi
}

while IFS='|' read -r module flag; do
  [[ -z "$module" || "$module" == \#* ]] && continue
  enable_if_pkg "$module" "$flag"
done <<'FEATURES'
aom|--enable-libaom
dav1d|--enable-libdav1d
SvtAv1Enc|--enable-libsvtav1
rav1e|--enable-librav1e
openh264|--enable-libopenh264
libwebp|--enable-libwebp
libopenjp2|--enable-libopenjpeg
libjxl|--enable-libjxl
zimg|--enable-libzimg
libplacebo|--enable-libplacebo
libvmaf|--enable-libvmaf
vidstab|--enable-libvidstab
soxr|--enable-libsoxr
rubberband|--enable-librubberband
theora|--enable-libtheora
twolame|--enable-libtwolame
shine|--enable-libshine
gsm|--enable-libgsm
codec2|--enable-libcodec2
libopenmpt|--enable-libopenmpt
libgme|--enable-libgme
libmysofa|--enable-libmysofa
libbs2b|--enable-libbs2b
libchromaprint|--enable-libchromaprint
libxml-2.0|--enable-libxml2
libbluray|--enable-libbluray
libcdio_paranoia|--enable-libcdio
srt|--enable-libsrt
libssh|--enable-libssh
libzmq|--enable-libzmq
librist|--enable-librist
libcurl|--enable-libcurl
libpulse|--enable-libpulse
libv4l2|--enable-libv4l2
libdrm|--enable-libdrm
libva|--enable-vaapi
vdpau|--enable-vdpau
openal|--enable-openal
jack|--enable-libjack
caca|--enable-libcaca
zvbi-0.2|--enable-libzvbi
tesseract|--enable-libtesseract
xvidcore|--enable-libxvid
xcb|--enable-libxcb
xcb-shm|--enable-libxcb-shm
xcb-xfixes|--enable-libxcb-xfixes
xcb-shape|--enable-libxcb-shape
vulkan|--enable-vulkan
libvpl|--enable-libvpl
alsa|--enable-alsa
librabbitmq|--enable-librabbitmq
FEATURES

# NVIDIA NVENC/NVDEC uses headers at build time. The driver and GPU are needed at runtime.
if [[ "${ENABLE_NVENC:-1}" == "1" ]]; then
  if ! pkg-config --exists ffnvcodec; then
    git clone --depth 1 --branch "$NV_CODEC_HEADERS_VERSION" \
      https://github.com/FFmpeg/nv-codec-headers.git "$WORK_DIR/nv-codec-headers"
    sudo make -C "$WORK_DIR/nv-codec-headers" PREFIX=/usr/local install
    sudo ldconfig
  fi
  if pkg-config --exists ffnvcodec; then
    CONFIG_FLAGS+=(--enable-ffnvcodec --enable-nvenc --enable-nvdec)
    echo "Enabled NVIDIA NVENC/NVDEC headers: $NV_CODEC_HEADERS_VERSION"
  else
    echo "NVENC/NVDEC headers unavailable; continuing without NVIDIA support"
  fi
fi

./configure "${CONFIG_FLAGS[@]}" 2>&1 | tee "$WORK_DIR/configure.log"
make -j"$BUILD_JOBS" 2>&1 | tee "$WORK_DIR/compile.log"

ROOTFS="$WORK_DIR/rootfs"
make install DESTDIR="$ROOTFS"

# Keep a copy of the exact configure summary and build options.
mkdir -p "$ROOTFS$PREFIX/share/ffmpeg"
cp "$WORK_DIR/configure.log" "$ROOTFS$PREFIX/share/ffmpeg/configure.log"
cp "$WORK_DIR/compile.log" "$ROOTFS$PREFIX/share/ffmpeg/compile.log"

bash "$SCRIPT_DIR/bundle-runtime.sh" "$ROOTFS" "$PREFIX"

# Smoke tests run against the staged package, not the runner's system FFmpeg.
export LD_LIBRARY_PATH="$ROOTFS$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for executable in ffmpeg ffprobe ffplay; do
  "$ROOTFS$PREFIX/bin/$executable" -version >/dev/null
done

"$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -loglevel error \
  -f lavfi -i testsrc2=size=320x180:rate=25 -f lavfi -i sine=frequency=1000 \
  -t 1 -c:v libx264 -preset ultrafast -c:a libopus \
  -y "$WORK_DIR/smoke-test.mkv"
"$ROOTFS$PREFIX/bin/ffprobe" -v error -show_entries format=duration \
  -of default=noprint_wrappers=1 "$WORK_DIR/smoke-test.mkv" >/dev/null

# Build metadata and command inventories.
mkdir -p "$DIST_DIR"
{
  echo "FFmpeg version: $FFMPEG_VERSION"
  echo "Architecture: $TARGET_ARCH"
  echo "Target: Ubuntu $UBUNTU_BASELINE $TARGET_ARCH"
  echo "Build date (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Ubuntu baseline: $UBUNTU_BASELINE"
  echo "NV codec headers: $NV_CODEC_HEADERS_VERSION"
  echo
  echo "=== Configure ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -buildconf
  echo
  echo "=== Encoders ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -encoders
  echo
  echo "=== Decoders ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -decoders
  echo
  echo "=== Filters ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -filters
  echo
  echo "=== Formats ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -formats
  echo
  echo "=== Protocols ==="
  "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -protocols
} > "$DIST_DIR/build-info-$TARGET_ARCH.txt" 2>&1

ARCHIVE_NAME="ffmpeg-$FFMPEG_VERSION-ubuntu$UBUNTU_BASELINE-$TARGET_ARCH-full.tar.gz"
tar -C "$ROOTFS" -czf "$DIST_DIR/$ARCHIVE_NAME" opt
(
  cd "$DIST_DIR"
  sha256sum "$ARCHIVE_NAME" > "$ARCHIVE_NAME.sha256"
)

echo "Build complete: $DIST_DIR/$ARCHIVE_NAME"
