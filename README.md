# FFmpeg Custom Full Build — Ubuntu 26.04 / Seven CPU Targets

This repository builds FFmpeg from an official FFmpeg source release. It creates separate Ubuntu 26.04 packages for seven targets.

| Package | CPU / ABI | Build method |
|---|---|---|
| amd64 | x86-64 baseline | Native GitHub Actions runner |
| amd64-v3 | x86-64-v3 (AVX2-class CPUs) | Native GitHub Actions runner |
| arm64 | AArch64 | Native ARM64 GitHub Actions runner |
| armhf | 32-bit ARM hard-float / ARMv7 | QEMU emulation |
| ppc64el | 64-bit little-endian PowerPC, POWER9 baseline | QEMU emulation |
| s390x | IBM Z, z15 baseline | QEMU emulation |
| riscv64 | 64-bit RISC-V | QEMU emulation |

## Build and publish

1. Open **Actions → Build FFmpeg Full (Ubuntu 26.04 / seven architectures)**.
2. Select **Run workflow** and enter an official FFmpeg release version, such as 9.1.
3. The workflow builds native and QEMU targets in parallel. It uploads one artifact per target.
4. To publish successful builds as a permanent GitHub Release, push a tag that matches an official FFmpeg source release:

    git tag v9.1
    git push origin v9.1

The tag starts all seven build jobs. The release job runs only after every target build succeeds. It publishes packages, SHA256 checksums, build inventories and the installer.

QEMU targets use emulation. They can take much longer than native builds. They are target-architecture builds, not x86 binaries renamed for another CPU.

## Install on an Ubuntu VPS

The installer detects the CPU architecture, selects the matching package, downloads it from the latest GitHub Release, verifies its SHA256 checksum and installs it.

    curl -fsSL https://raw.githubusercontent.com/iNickFery/FFmpeg/main/installer/install.sh -o install-ffmpeg.sh
    sudo FFMPEG_REPO="iNickFery/FFmpeg" bash install-ffmpeg.sh

To install a specific release:

    sudo FFMPEG_REPO="iNickFery/FFmpeg" FFMPEG_VERSION="9.1" bash install-ffmpeg.sh

The package baseline is Ubuntu 26.04. The installer rejects other Ubuntu versions. It installs into /opt/ffmpeg-full and creates command links in /usr/local/bin. It keeps the previous installation as a timestamped backup.

On x86-64, the installer checks CPU flags. It selects amd64-v3 when the CPU and operating system support the required instruction set. Otherwise, it selects amd64. If the v3 asset is not present, it falls back to amd64.

## Feature set

The build leaves FFmpeg's normal internal components enabled. It enables external libraries when development packages are available for the target architecture. These include x264, x265, libvpx, LAME, Opus, Vorbis, ASS subtitles, FreeType, Fontconfig, FriBidi, AV1 libraries, image codecs, audio filters, streaming protocols, Vulkan and several hardware interfaces.

Some libraries are not available for every Ubuntu architecture. Optional dependencies are detected per target. Each build writes build-info-ARCH.txt, which records the configure flags, encoders, decoders, filters, formats and protocols that are actually available. Use this inventory as the source of truth for each package.

The build includes ffmpeg, ffprobe, ffplay and their shared-library dependencies. It bundles non-glibc runtime libraries. It does not bundle the operating-system C library, kernel drivers or GPU drivers.

## Advanced video codecs

The build also attempts to build and enable these upstream integrations when they
compile on the target architecture:

| Standard | Component | FFmpeg integration |
|---|---|---|
| H.266 / VVC | VVenC | `libvvenc` encoder |
| MPEG-5 EVC | XEVE / XEVD | `libxeve` encoder and `libxevd` decoder |
| AV2 | AOMedia AVM | Separate reference encoder/decoder; not an FFmpeg 9.1 codec wrapper |
| LCEVC | FFmpeg LCEVC bitstream tools | Bitstream/filter support only; this does not add a general-purpose LCEVC encoder |
| ECM / NNVC | Research reference software | Not production FFmpeg codecs; no supported FFmpeg wrapper is claimed |

VVenC, XEVE and XEVD are built from their upstream repositories by
`scripts/build-extra-codecs.sh`. Their build can be skipped on a CPU target if
the upstream project does not compile there. FFmpeg enables each integration only
when its required pkg-config module is present. The per-architecture build
inventory is authoritative.

To include standalone AV2 reference tools in a package, set
`ENABLE_AV2_REFERENCE=1` for both the dependency-install and FFmpeg build
steps. This builds AVM and bundles `avmenc` and `avmdec` into the package.
AVM is built only on request because it is a large experimental reference
implementation. It is not exposed through FFmpeg's `-c:v` interface.

AV2's AVM reference software is a separate project. FFmpeg 9.1 does not expose
an AVM encoder/decoder configure option, so AVM must not be reported as an
FFmpeg encoder or decoder. ECM and NNVC are research work and are not treated
as supported production codecs by this build.

LCEVC is also not equivalent to a standalone encoder integration. The presence
of LCEVC bitstream/filter handling does not mean that FFmpeg can create an
LCEVC enhancement stream from ordinary video.

## Hardware acceleration

NVIDIA NVENC/NVDEC headers are enabled in native amd64, amd64-v3 and arm64 builds. Actual use requires a compatible NVIDIA GPU and a suitable driver on the VPS.

VAAPI, VDPAU, Vulkan, Intel and other hardware interfaces are enabled only when their development libraries are available. A compiled interface does not mean the VPS has compatible hardware or drivers.

## CPU baseline notes

- amd64-v3 needs AVX, AVX2, BMI1, BMI2, F16C, FMA, MOVBE and LZCNT/ABM support. Do not install it on an older x86-64 CPU.
- ppc64el targets POWER9 or newer.
- s390x targets z15 or newer.
- armhf requires a 32-bit ARM hard-float userspace.
- riscv64 uses the Ubuntu 26.04 compiler baseline.

## Licensing

The build enables GPL and version-3 components. It does not enable --enable-nonfree and does not include libfdk-aac. FFmpeg and each third-party library have their own license and redistribution conditions. Review those conditions before distributing packages.
