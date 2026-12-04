#!/usr/bin/env bash
set -Eeuo pipefail

# Set FFMPEG_REPO to "owner/repository" or edit the default below.
REPOSITORY="${FFMPEG_REPO:-YOUR_GITHUB_USERNAME/FFmpeg-Custom}"
REQUESTED_VERSION="${FFMPEG_VERSION:-latest}"
UBUNTU_BASELINE="24.04"
INSTALL_DIR="/opt/ffmpeg-full"

if [[ "$EUID" -ne 0 ]]; then
  echo "Run with sudo: sudo FFMPEG_REPO=owner/repository bash install.sh" >&2
  exit 1
fi
if [[ ! "$REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || [[ "$REPOSITORY" == YOUR_GITHUB_USERNAME/* ]]; then
  echo "Set FFMPEG_REPO to your GitHub owner/repository." >&2
  echo 'Example: sudo FFMPEG_REPO="mahdi/FFmpeg-Custom" bash install.sh' >&2
  exit 2
fi

command -v curl >/dev/null || { echo "curl is required. Install it with: apt-get install curl" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required. Install it with: apt-get install python3" >&2; exit 1; }
command -v tar >/dev/null || { echo "tar is required." >&2; exit 1; }

if [[ ! -r /etc/os-release ]]; then
  echo "Cannot identify this operating system (/etc/os-release missing)." >&2
  exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != ubuntu ]]; then
  echo "This release provides Ubuntu $UBUNTU_BASELINE builds; detected ${PRETTY_NAME:-unknown}." >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64) ARCH="x86_64" ;;
  aarch64|arm64) ARCH="aarch64" ;;
  *) echo "Unsupported CPU architecture: $(uname -m). Supported: x86_64, aarch64." >&2; exit 1 ;;
esac

# Packages are built on Ubuntu 24.04 and bundle non-glibc runtime libraries.
# Newer Ubuntu releases are supported by their backward-compatible glibc.
case "${VERSION_ID:-}" in
  24.04|26.04) ;;
  *) echo "This build targets Ubuntu 24.04 and is intended for Ubuntu 24.04/26.04. Detected ${VERSION_ID:-unknown}." >&2; exit 1 ;;
esac

if [[ "$REQUESTED_VERSION" == latest ]]; then
  RELEASE_API="https://api.github.com/repos/$REPOSITORY/releases/latest"
else
  REQUESTED_VERSION="${REQUESTED_VERSION#v}"
  RELEASE_API="https://api.github.com/repos/$REPOSITORY/releases/tags/v$REQUESTED_VERSION"
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

printf 'Finding FFmpeg release for Ubuntu %s / %s...\n' "$UBUNTU_BASELINE" "$ARCH"
curl --fail --silent --show-error --location --retry 3 \
  -H 'Accept: application/vnd.github+json' \
  "$RELEASE_API" -o "$TMP_DIR/release.json"

python3 - "$TMP_DIR/release.json" "$UBUNTU_BASELINE" "$ARCH" "$TMP_DIR" <<'PY'
import json, pathlib, sys
metadata = json.loads(pathlib.Path(sys.argv[1]).read_text())
baseline, arch, out = sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4])
assets = metadata.get("assets", [])
prefix = f"ffmpeg-"
suffix = f"-ubuntu{baseline}-{arch}-full.tar.gz"
archive = next((a for a in assets if a["name"].startswith(prefix) and a["name"].endswith(suffix)), None)
if archive is None:
    available = "\n".join(a["name"] for a in assets if a["name"].endswith(".tar.gz")) or "(no packages found)"
    raise SystemExit(f"No matching package for Ubuntu {baseline} / {arch}. Available packages:\n{available}")
checksum = next((a for a in assets if a["name"] == archive["name"] + ".sha256"), None)
if checksum is None:
    raise SystemExit(f"Checksum asset missing for {archive['name']}")
(out / "asset-url.txt").write_text(archive["browser_download_url"])
(out / "checksum-url.txt").write_text(checksum["browser_download_url"])
(out / "asset-name.txt").write_text(archive["name"])
(out / "release-tag.txt").write_text(metadata.get("tag_name", "unknown"))
PY

ARCHIVE_NAME="$(cat "$TMP_DIR/asset-name.txt")"
curl --fail --location --retry 3 "$(cat "$TMP_DIR/asset-url.txt")" -o "$TMP_DIR/$ARCHIVE_NAME"
curl --fail --location --retry 3 "$(cat "$TMP_DIR/checksum-url.txt")" -o "$TMP_DIR/$ARCHIVE_NAME.sha256"
(
  cd "$TMP_DIR"
  sha256sum --check "$ARCHIVE_NAME.sha256"
)

mkdir -p "$TMP_DIR/extracted"
tar -xzf "$TMP_DIR/$ARCHIVE_NAME" -C "$TMP_DIR/extracted"
NEW_PREFIX="$TMP_DIR/extracted/opt/ffmpeg-full"
for executable in ffmpeg ffprobe ffplay; do
  [[ -x "$NEW_PREFIX/bin/$executable" ]] || {
    echo "Package is missing $executable." >&2
    exit 1
  }
done

BACKUP=""
mkdir -p /opt
if [[ -e "$INSTALL_DIR" ]]; then
  BACKUP="${INSTALL_DIR}.backup.$(date +%Y%m%d%H%M%S)"
  mv "$INSTALL_DIR" "$BACKUP"
fi
if ! cp -a "$NEW_PREFIX" "$INSTALL_DIR"; then
  [[ -n "$BACKUP" && -d "$BACKUP" ]] && mv "$BACKUP" "$INSTALL_DIR"
  echo "Install failed; previous installation restored." >&2
  exit 1
fi

for executable in ffmpeg ffprobe ffplay; do
  ln -sfn "$INSTALL_DIR/bin/$executable" "/usr/local/bin/$executable"
done

if ! "$INSTALL_DIR/bin/ffmpeg" -hide_banner -version >/dev/null || \
   ! "$INSTALL_DIR/bin/ffprobe" -hide_banner -version >/dev/null || \
   ! "$INSTALL_DIR/bin/ffplay" -hide_banner -version >/dev/null; then
  rm -rf "$INSTALL_DIR"
  if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then mv "$BACKUP" "$INSTALL_DIR"; fi
  echo "Runtime test failed; previous installation restored if available." >&2
  exit 1
fi

printf '\nInstalled %s for Ubuntu %s / %s\n' "$(cat "$TMP_DIR/release-tag.txt")" "$UBUNTU_BASELINE" "$ARCH"
printf 'FFmpeg:  '; ffmpeg -hide_banner -version | head -n 1
printf 'FFprobe: '; ffprobe -hide_banner -version | head -n 1
printf 'FFplay:  '; ffplay -hide_banner -version | head -n 1
[[ -z "$BACKUP" ]] || echo "Previous installation backup: $BACKUP"
