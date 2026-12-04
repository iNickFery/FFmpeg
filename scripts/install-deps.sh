#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root in the Ubuntu 26.04 build environment." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update

# Required tools. SDL2 is required for ffplay.
apt-get install -y --no-install-recommends   autoconf automake build-essential ca-certificates cmake curl   git make nasm patch patchelf pkg-config python3 python3-pip   libsdl2-dev tar texinfo wget xz-utils zip zstd yasm zlib1g-dev

# Replace the distribution patchelf with a pinned upstream build for this CPU.
bash "$(dirname -- "${BASH_SOURCE[0]}")/install-patchelf.sh"

# Optional external libraries. Each target enables only libraries available
# for its Ubuntu architecture and package repository.
OPTIONAL_PACKAGES=(
  libass-dev libfontconfig1-dev libfreetype6-dev libfribidi-dev
  libmp3lame-dev libopus-dev libssl-dev libvorbis-dev libx264-dev
  libx265-dev libvpx-dev libaom-dev libdav1d-dev libsvtav1-dev
  librav1e-dev libopenh264-dev libwebp-dev libopenjp2-7-dev libjxl-dev
  libzimg-dev libplacebo-dev libvmaf-dev libvidstab-dev libsoxr-dev
  librubberband-dev libtheora-dev libtwolame-dev libshine-dev libgsm1-dev
  libcodec2-dev libopenmpt-dev libgme-dev libmysofa-dev libbs2b-dev
  libchromaprint-dev libbluray-dev libcdio-paranoia-dev libsrt-openssl-dev
  libssh-dev libzmq3-dev librist-dev libcurl4-openssl-dev libgnutls28-dev
  libpulse-dev libv4l-dev libdrm-dev libva-dev libvdpau-dev libopenal-dev
  libjack-jackd2-dev libcaca-dev libzvbi-dev libtesseract-dev libxcb1-dev
  libxcb-shm0-dev libxcb-xfixes0-dev libxcb-shape0-dev libx11-dev
  libxext-dev libxfixes-dev libxv-dev libxvidcore-dev libxml2-dev
  libsnappy-dev liblzma-dev libvulkan-dev libvpl-dev libasound2-dev
  libcdio-dev librabbitmq-dev
)

AVAILABLE_OPTIONAL=()
for package in "${OPTIONAL_PACKAGES[@]}"; do
  if apt-cache show "$package" >/dev/null 2>&1; then
    AVAILABLE_OPTIONAL+=("$package")
  else
    echo "Optional package is not available for this target: $package"
  fi
done

if (("${#AVAILABLE_OPTIONAL[@]}")); then
  if ! apt-get install -y --no-install-recommends "${AVAILABLE_OPTIONAL[@]}"; then
    echo "Optional batch failed. Retrying packages one at a time."
    for package in "${AVAILABLE_OPTIONAL[@]}"; do
      apt-get install -y --no-install-recommends "$package" ||         echo "Skipping optional package after install failure: $package"
    done
  fi
fi

# Headers enable compilation. A compatible NVIDIA GPU and driver are still
# required on the destination host to use NVENC/NVDEC.
if [[ "${ENABLE_NVENC:-0}" == "1" ]]; then
  : "${NV_CODEC_HEADERS_VERSION:=n13.1.15.0}"
  git clone --depth 1 --branch "$NV_CODEC_HEADERS_VERSION"     https://github.com/FFmpeg/nv-codec-headers.git /tmp/nv-codec-headers
  make -C /tmp/nv-codec-headers PREFIX=/usr/local install
  ldconfig
fi

# Build VVC and EVC libraries from their upstream CMake projects.
bash "$(dirname -- "${BASH_SOURCE[0]}")/build-extra-codecs.sh"

apt-get clean
rm -rf /var/lib/apt/lists/*
