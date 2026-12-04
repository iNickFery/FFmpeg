# FFmpeg Custom Full Build — Multi-architecture

This repository builds FFmpeg from the official source release and publishes separate Ubuntu packages for:

| CPU architecture | GitHub Actions runner | Package architecture |
|---|---|---|
| 64-bit Intel / AMD | `ubuntu-24.04` | `x86_64` |
| 64-bit ARM | `ubuntu-24.04-arm` | `aarch64` |

Both builds target Ubuntu 24.04 as the minimum baseline. The installer accepts Ubuntu 24.04 and 26.04. The packages include `ffmpeg`, `ffprobe`, `ffplay`, FFmpeg shared libraries, bundled non-glibc runtime dependencies, build configuration and feature inventories.

## 1. Create the GitHub repository

1. Create a repository on GitHub.
2. Upload all files and folders in this project to its root. Keep `.github/workflows/build.yml` in that exact path.
3. In **Settings → Actions → General**, allow workflows to create releases if your repository policy requires it. The workflow has `contents: write` permission.

## 2. Build both architectures

Open **Actions → Build FFmpeg Full (multi-architecture) → Run workflow** and enter the FFmpeg release version.

The workflow starts two native builds in parallel. Each build uploads a separate artifact. For a permanent GitHub Release, push a version tag:

```bash
git tag v9.1
git push origin v9.1
```

The release contains architecture-specific `.tar.gz` packages, SHA256 files, build inventories, and the installer. The tag must match the FFmpeg source release available at `https://ffmpeg.org/releases/`.

## 3. Install automatically on a VPS

The installer detects the CPU architecture (`x86_64` or `aarch64`), checks Ubuntu, selects the matching asset from the latest GitHub Release, downloads it, verifies SHA256, and installs it.

Set your repository once in the command. Replace `OWNER/REPOSITORY` with your GitHub repository path:

```bash
curl -fsSL https://raw.githubusercontent.com/OWNER/REPOSITORY/main/installer/install.sh -o install-ffmpeg.sh
sudo FFMPEG_REPO="OWNER/REPOSITORY" bash install-ffmpeg.sh
```

To install a specific release instead of the latest release:

```bash
sudo FFMPEG_REPO="OWNER/REPOSITORY" FFMPEG_VERSION="9.1" bash install-ffmpeg.sh
```

The installer supports Ubuntu 24.04 and 26.04. It installs into `/opt/ffmpeg-full` and creates command links in `/usr/local/bin`. It keeps the previous installation as a timestamped backup.

## 4. Supported architectures and operating systems

- `x86_64`: 64-bit Intel/AMD Linux.
- `aarch64`: 64-bit ARM Linux.
- Ubuntu 24.04 and Ubuntu 26.04 are supported by this package baseline.
- Other CPU architectures and distributions fail with a clear message. They need their own native build job and compatibility baseline.

The workflow uses native runners. This avoids unreliable cross-compilation and ensures each package is built for its actual CPU architecture. It does not create 32-bit ARM, RISC-V, PowerPC or Windows/macOS builds.

## 5. Build contents

The build leaves FFmpeg's normal internal components enabled and enables a broad set of external codecs, filters, protocols and device backends when their development libraries are available. It requires common libraries including x264, x265, libvpx, MP3, Opus, Vorbis, ASS subtitles, FreeType, Fontconfig, FriBidi and SDL2. Optional libraries are detected at build time. `build-info-<arch>.txt` records the actual configuration and available encoders, decoders, filters, formats and protocols for each architecture.

NVENC/NVDEC support is compiled from NVIDIA codec headers. Actual use requires a compatible NVIDIA GPU and driver on the VPS. Hardware backends are not guaranteed to exist on every CPU or hosted runner. A package only claims the features shown in its build inventory.

## 6. Licensing

This configuration enables GPL and version-3 components. It does not enable `--enable-nonfree` and does not include `libfdk-aac`. FFmpeg and third-party libraries have separate license and redistribution terms. Review and comply with those terms when you distribute the binaries.

## Repository layout

```text
.github/workflows/build.yml   Multi-architecture build and release workflow
scripts/install-deps.sh       Build dependencies
scripts/build.sh              FFmpeg build, tests and package creation
scripts/bundle-runtime.sh     Bundle non-glibc runtime libraries
installer/install.sh          Auto-detecting VPS installer
```
