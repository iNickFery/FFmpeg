#!/usr/bin/env bash
set -Eeuo pipefail

PREFIX="${1:?Usage: build-av2-reference.sh <install-prefix>}"
SOURCE_DIR="${AVM_SOURCE_DIR:-/tmp/ffmpeg-avm}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"

if [[ -d "$SOURCE_DIR/.git" ]]; then
  git -C "$SOURCE_DIR" fetch --depth 1 origin
  git -C "$SOURCE_DIR" reset --hard FETCH_HEAD
else
  git clone --depth 1 https://github.com/AOMediaCodec/avm.git "$SOURCE_DIR"
fi

cmake -S "$SOURCE_DIR" -B "$SOURCE_DIR/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DENABLE_APPS=ON \
  -DENABLE_TOOLS=OFF \
  -DENABLE_EXAMPLES=OFF \
  -DENABLE_TESTS=OFF \
  -DENABLE_TESTDATA=OFF \
  -DENABLE_DOCS=OFF \
  -DCONFIG_ML_PART_SPLIT=0 \
  -DCONFIG_DIP_EXT_PRUNING=0

cmake --build "$SOURCE_DIR/build" --parallel "$BUILD_JOBS"
cmake --install "$SOURCE_DIR/build"

for app in avmenc avmdec; do
  if [[ ! -x "$PREFIX/bin/$app" ]]; then
    echo "AVM build did not install expected application: $app" >&2
    exit 1
  fi
done
