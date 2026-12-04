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
UBUNTU_BASELINE="${UBUNTU_BASELINE:-26.04}"
HOST_ARCH="$(uname -m)"

case "$HOST_ARCH" in
  x86_64) HOST_PACKAGE_ARCH="amd64" ;;
  aarch64) HOST_PACKAGE_ARCH="arm64" ;;
  armv7l|armv8l) HOST_PACKAGE_ARCH="armhf" ;;
  ppc64le) HOST_PACKAGE_ARCH="ppc64el" ;;
  s390x) HOST_PACKAGE_ARCH="s390x" ;;
  riscv64) HOST_PACKAGE_ARCH="riscv64" ;;
  *) echo "Unsupported build host architecture: $HOST_ARCH" >&2; exit 1 ;;
esac

PACKAGE_ARCH="${PACKAGE_ARCH:-$HOST_PACKAGE_ARCH}"
case "$PACKAGE_ARCH" in
  amd64|amd64-v3)
    [[ "$HOST_PACKAGE_ARCH" == "amd64" ]] || {
      echo "Package $PACKAGE_ARCH must be built on x86_64." >&2; exit 1;
    }
    ;;
  arm64|armhf|ppc64el|s390x|riscv64)
    [[ "$PACKAGE_ARCH" == "$HOST_PACKAGE_ARCH" ]] || {
      echo "Package $PACKAGE_ARCH does not match build host $HOST_ARCH." >&2; exit 1;
    }
    ;;
  *)
    echo "Unknown package architecture: $PACKAGE_ARCH" >&2
    exit 1
    ;;
esac

if [[ "$PACKAGE_ARCH" == "amd64-v3" ]]; then
  CPU_FLAGS="$(awk -F: '/^flags[[:space:]]*:/ {print $2; exit}' /proc/cpuinfo)"
  for flag in avx avx2 bmi1 bmi2 f16c fma movbe; do
    grep -qw "$flag" <<<"$CPU_FLAGS" || {
      echo "amd64-v3 runner is missing required CPU flag: $flag" >&2
      exit 1
    }
  done
  if ! grep -qwE 'lzcnt|abm' <<<"$CPU_FLAGS"; then
    echo "amd64-v3 runner is missing LZCNT support." >&2
    exit 1
  fi
  TARGET_CFLAGS="-O3 -march=x86-64-v3"
elif [[ "$PACKAGE_ARCH" == "amd64" ]]; then
  TARGET_CFLAGS="-O3 -march=x86-64"
elif [[ "$PACKAGE_ARCH" == "armhf" ]]; then
  TARGET_CFLAGS="-O3 -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard"
elif [[ "$PACKAGE_ARCH" == "ppc64el" ]]; then
  TARGET_CFLAGS="-O3 -mcpu=power9"
elif [[ "$PACKAGE_ARCH" == "s390x" ]]; then
  TARGET_CFLAGS="-O3 -march=z15"
else
  TARGET_CFLAGS="-O3"
fi

if [[ "$UBUNTU_BASELINE" != "26.04" ]]; then
  echo "This project builds against Ubuntu 26.04 only." >&2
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

if ! pkg-config --exists sdl2; then
  echo "SDL2 development files are required to build ffplay." >&2
  exit 1
fi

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
  --enable-sdl2
  --enable-runtime-cpudetect
  --disable-debug
  --disable-doc
  --extra-cflags="$TARGET_CFLAGS"
  --extra-ldflags="-Wl,-rpath,\$ORIGIN/../lib:\$ORIGIN"
)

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
openssl|--enable-openssl
x264|--enable-libx264
x265|--enable-libx265
vpx|--enable-libvpx
lame|--enable-libmp3lame
opus|--enable-libopus
vorbis|--enable-libvorbis
libass|--enable-libass
freetype2|--enable-libfreetype
fontconfig|--enable-libfontconfig
fribidi|--enable-libfribidi
aom|--enable-libaom
dav1d|--enable-libdav1d
libvvenc|--enable-libvvenc
xeve|--enable-libxeve
xevd|--enable-libxevd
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
chromaprint|--enable-chromaprint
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

if [[ "${ENABLE_NVENC:-0}" == "1" ]]; then
  if ! pkg-config --exists ffnvcodec; then
    git clone --depth 1 --branch "$NV_CODEC_HEADERS_VERSION"       https://github.com/FFmpeg/nv-codec-headers.git "$WORK_DIR/nv-codec-headers"
    if [[ "$EUID" -eq 0 ]]; then
      make -C "$WORK_DIR/nv-codec-headers" PREFIX=/usr/local install
      ldconfig
    else
      sudo make -C "$WORK_DIR/nv-codec-headers" PREFIX=/usr/local install
      sudo ldconfig
    fi
  fi
  if pkg-config --exists ffnvcodec; then
    CONFIG_FLAGS+=(--enable-ffnvcodec)
    echo "Enabled NVIDIA NVENC/NVDEC headers: $NV_CODEC_HEADERS_VERSION"
  else
    echo "NVENC/NVDEC headers unavailable; continuing without NVIDIA support"
  fi
fi

./configure "${CONFIG_FLAGS[@]}" 2>&1 | tee "$WORK_DIR/configure.log"
make -j"$BUILD_JOBS" 2>&1 | tee "$WORK_DIR/compile.log"

ROOTFS="$WORK_DIR/rootfs"
make install DESTDIR="$ROOTFS"

# AVM is the AV2 reference software, not an FFmpeg codec wrapper.
# Build it only when explicitly requested because it is experimental and costly.
if [[ "${ENABLE_AV2_REFERENCE:-0}" == "1" ]]; then
  bash "$SCRIPT_DIR/build-av2-reference.sh" "$ROOTFS$PREFIX"
fi

mkdir -p "$ROOTFS$PREFIX/share/ffmpeg"
cp "$WORK_DIR/configure.log" "$ROOTFS$PREFIX/share/ffmpeg/configure.log"
cp "$WORK_DIR/compile.log" "$ROOTFS$PREFIX/share/ffmpeg/compile.log"

bash "$SCRIPT_DIR/bundle-runtime.sh" "$ROOTFS" "$PREFIX"

export LD_LIBRARY_PATH="$ROOTFS$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for executable in ffmpeg ffprobe ffplay; do
  "$ROOTFS$PREFIX/bin/$executable" -version >/dev/null
done

"$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -loglevel error   -f lavfi -i testsrc2=size=320x180:rate=25 -f lavfi -i sine=frequency=1000   -t 1 -c:v mpeg4 -c:a aac -y "$WORK_DIR/smoke-test.mkv"
"$ROOTFS$PREFIX/bin/ffprobe" -v error -show_entries format=duration   -of default=noprint_wrappers=1 "$WORK_DIR/smoke-test.mkv" >/dev/null

# Report advanced codec integrations when their external libraries were found.
for encoder in libvvenc libxeve; do
  if "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -encoders 2>/dev/null | grep -qE "[[:space:]]${encoder}([[:space:]]|$)"; then
    echo "Advanced encoder available: $encoder"
  else
    echo "Advanced encoder unavailable: $encoder"
  fi
done
if "$ROOTFS$PREFIX/bin/ffmpeg" -hide_banner -decoders 2>/dev/null | grep -qE '[[:space:]]libxevd([[:space:]]|$)'; then
  echo "Advanced decoder available: libxevd"
else
  echo "Advanced decoder unavailable: libxevd"
fi

mkdir -p "$DIST_DIR"
{
  echo "FFmpeg version: $FFMPEG_VERSION"
  echo "Package architecture: $PACKAGE_ARCH"
  echo "Build host architecture: $HOST_ARCH"
  echo "Target: Ubuntu $UBUNTU_BASELINE $PACKAGE_ARCH"
  echo "Build date (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Compiler flags: $TARGET_CFLAGS"
  echo "NV codec headers: $NV_CODEC_HEADERS_VERSION"
  echo
  if [[ -x "$ROOTFS$PREFIX/bin/avmenc" && -x "$ROOTFS$PREFIX/bin/avmdec" ]]; then
    echo "=== AV2 reference tools (AVM; standalone, not FFmpeg wrappers) ==="
    "$ROOTFS$PREFIX/bin/avmenc" --help 2>&1 || true
    "$ROOTFS$PREFIX/bin/avmdec" --help 2>&1 || true
  fi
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
} > "$DIST_DIR/build-info-$PACKAGE_ARCH.txt" 2>&1

ARCHIVE_BASE="ffmpeg-$FFMPEG_VERSION-ubuntu$UBUNTU_BASELINE-$PACKAGE_ARCH-full"
ARCHIVE_GZ="$ARCHIVE_BASE.tar.gz"
ARCHIVE_ZIP="$ARCHIVE_BASE.zip"
ARCHIVE_ZST="$ARCHIVE_BASE.tar.zst"
ARCHIVE_XZ="$ARCHIVE_BASE.tar.xz"

# Keep the legacy tar.gz package for the existing installer. Create all
# additional formats from the same installed root filesystem.
tar -C "$ROOTFS" -czf "$DIST_DIR/$ARCHIVE_GZ" opt
(
  cd "$ROOTFS"
  zip -r -9 -y "$DIST_DIR/$ARCHIVE_ZIP" opt
)
tar -C "$ROOTFS" -cf - opt | zstd -19 -T2 -o "$DIST_DIR/$ARCHIVE_ZST"
tar -C "$ROOTFS" -cf - opt | xz -9e -T2 -c > "$DIST_DIR/$ARCHIVE_XZ"

(
  cd "$DIST_DIR"
  sha256sum "$ARCHIVE_GZ" > "$ARCHIVE_GZ.sha256"
  sha256sum "$ARCHIVE_ZIP" > "$ARCHIVE_ZIP.sha256"
  sha256sum "$ARCHIVE_ZST" > "$ARCHIVE_ZST.sha256"
  sha256sum "$ARCHIVE_XZ" > "$ARCHIVE_XZ.sha256"
)

echo
echo "=== Package sizes ==="
for archive in "$ARCHIVE_GZ" "$ARCHIVE_ZIP" "$ARCHIVE_ZST" "$ARCHIVE_XZ"; do
  bytes="$(stat -c '%s' "$DIST_DIR/$archive")"
  human="$(numfmt --to=iec-i --suffix=B "$bytes")"
  printf '%-58s %12s bytes (%s)\n' "$archive" "$bytes" "$human"
done

echo
echo "=== SHA256 checksums ==="
cat "$DIST_DIR/$ARCHIVE_GZ.sha256" "$DIST_DIR/$ARCHIVE_ZIP.sha256" \
    "$DIST_DIR/$ARCHIVE_ZST.sha256" "$DIST_DIR/$ARCHIVE_XZ.sha256"

echo
echo "Build complete. Packages and checksums are in: $DIST_DIR"
