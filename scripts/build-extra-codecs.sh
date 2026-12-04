#!/usr/bin/env bash
set -Eeuo pipefail

# Build external codec libraries that are not provided consistently by the
# Ubuntu repositories. FFmpeg detects them through pkg-config at configure time.
PREFIX="${CODEC_PREFIX:-/usr/local}"
SOURCE_DIR="${CODEC_SOURCE_DIR:-/tmp/ffmpeg-extra-codecs}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
mkdir -p "$SOURCE_DIR"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/share/pkgconfig:${PKG_CONFIG_PATH:-}"

build_cmake_project() {
  local name="$1"
  local url="$2"
  local options="${3:-}"
  local source="$SOURCE_DIR/$name"

  if [[ -d "$source/.git" ]]; then
    git -C "$source" fetch --depth 1 origin
    git -C "$source" reset --hard FETCH_HEAD
  else
    git clone --depth 1 "$url" "$source"
  fi

  local args=(
    -S "$source"
    -B "$source/build"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$PREFIX"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DBUILD_SHARED_LIBS=ON
  )
  if [[ -n "$options" ]]; then
    # Options are intentionally split on shell whitespace.
    read -r -a extra_args <<< "$options"
    args+=("${extra_args[@]}")
  fi

  if ! cmake "${args[@]}" ||
     ! cmake --build "$source/build" --parallel "$BUILD_JOBS" ||
     ! cmake --install "$source/build"; then
    echo "WARNING: $name could not be built for this architecture; FFmpeg will skip it." >&2
    return 1
  fi
}

# VVenC provides the H.266/VVC encoder wrapper used by FFmpeg.
build_cmake_project vvenc https://github.com/fraunhoferhhi/vvenc.git \
  "-DVVENC_LIBRARY_ONLY=ON -DVVENC_ENABLE_WERROR=OFF -DVVENC_ENABLE_LINK_TIME_OPT=OFF" || true

# XEVE and XEVD provide the MPEG-5 EVC encoder and decoder wrappers.
build_cmake_project xeve https://github.com/mpeg5/xeve.git "" || true
build_cmake_project xevd https://github.com/mpeg5/xevd.git "" || true

ldconfig
echo "External codec library versions:"
for module in libvvenc xeve xevd; do
  if pkg-config --exists "$module"; then
    printf '  %s: %s\n' "$module" "$(pkg-config --modversion "$module")"
  else
    printf '  %s: unavailable\n' "$module"
  fi
done
