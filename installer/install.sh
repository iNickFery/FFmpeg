#!/usr/bin/env bash
set -Eeuo pipefail

REPOSITORY="${FFMPEG_REPO:-iNickFery/FFmpeg}"
REQUESTED_VERSION="${FFMPEG_VERSION:-latest}"
UBUNTU_BASELINE="26.04"
INSTALL_DIR="/opt/ffmpeg-full"

if [[ "$EUID" -ne 0 ]]; then
  echo 'Run with sudo: sudo FFMPEG_REPO=owner/repository bash install.sh' >&2
  exit 1
fi
if [[ ! "$REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "Invalid FFMPEG_REPO: $REPOSITORY" >&2
  exit 2
fi

for command_name in curl python3 tar sha256sum; do
  command -v "$command_name" >/dev/null || {
    echo "$command_name is required. Install it with: apt-get install $command_name" >&2
    exit 1
  }
done

if [[ ! -r /etc/os-release ]]; then
  echo "Cannot identify this operating system (/etc/os-release missing)." >&2
  exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != ubuntu || "${VERSION_ID:-}" != "$UBUNTU_BASELINE" ]]; then
  echo "This package targets Ubuntu $UBUNTU_BASELINE only." >&2
  echo "Detected: ${PRETTY_NAME:-unknown}" >&2
  exit 1
fi

detect_amd64_v3() {
  python3 - <<'PY'
required = {"avx", "avx2", "bmi1", "bmi2", "f16c", "fma", "movbe"}
flags = set()
try:
    with open("/proc/cpuinfo", encoding="utf-8") as cpuinfo:
        for line in cpuinfo:
            if line.lower().startswith("flags"):
                flags.update(line.split(":", 1)[1].split())
                break
except OSError:
    raise SystemExit(1)
if not required.issubset(flags) or not ({"lzcnt", "abm"} & flags):
    raise SystemExit(1)
PY
}

KERNEL_ARCH="$(uname -m)"
case "$KERNEL_ARCH" in
  x86_64)
    ARCH="amd64"
    CANDIDATE_ARCHES=("amd64")
    if detect_amd64_v3; then
      CANDIDATE_ARCHES=("amd64-v3" "amd64")
    fi
    ;;
  aarch64|arm64)
    ARCH="arm64"
    CANDIDATE_ARCHES=("arm64")
    ;;
  armv7l|armv8l)
    if [[ "$(getconf LONG_BIT)" != "32" ]]; then
      echo "The armhf package requires a 32-bit ARM userspace." >&2
      exit 1
    fi
    ARCH="armhf"
    CANDIDATE_ARCHES=("armhf")
    ;;
  ppc64le)
    ARCH="ppc64el"
    CANDIDATE_ARCHES=("ppc64el")
    ;;
  s390x)
    ARCH="s390x"
    CANDIDATE_ARCHES=("s390x")
    ;;
  riscv64)
    ARCH="riscv64"
    CANDIDATE_ARCHES=("riscv64")
    ;;
  *)
    echo "Unsupported CPU architecture: $KERNEL_ARCH" >&2
    echo "Supported: amd64, amd64-v3, arm64, armhf, ppc64el, s390x, riscv64." >&2
    exit 1
    ;;
esac

if [[ "$REQUESTED_VERSION" == "latest" ]]; then
  RELEASE_API="https://api.github.com/repos/$REPOSITORY/releases/latest"
else
  REQUESTED_VERSION="${REQUESTED_VERSION#v}"
  RELEASE_API="https://api.github.com/repos/$REPOSITORY/releases/tags/v$REQUESTED_VERSION"
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

printf 'Finding FFmpeg release for Ubuntu %s / %s...\n' "$UBUNTU_BASELINE" "$ARCH"
curl --fail --silent --show-error --location --retry 3   -H 'Accept: application/vnd.github+json'   "$RELEASE_API" -o "$TMP_DIR/release.json"

python3 - "$TMP_DIR/release.json" "$UBUNTU_BASELINE" "${CANDIDATE_ARCHES[*]}" "$TMP_DIR" <<'PY'
import json, pathlib, sys
metadata = json.loads(pathlib.Path(sys.argv[1]).read_text())
baseline = sys.argv[2]
candidates = sys.argv[3].split()
out = pathlib.Path(sys.argv[4])
assets = metadata.get("assets", [])
selected = None
for arch in candidates:
    suffix = f"-ubuntu{baseline}-{arch}-full.tar.gz"
    selected = next(
        (asset for asset in assets
         if asset["name"].startswith("ffmpeg-") and asset["name"].endswith(suffix)),
        None,
    )
    if selected:
        break
if selected is None:
    available = "\n".join(
        asset["name"] for asset in assets if asset["name"].endswith(".tar.gz")
    ) or "(no packages found)"
    raise SystemExit(
        f"No matching package for Ubuntu {baseline} / {', '.join(candidates)}. "
        f"Available packages:\n{available}"
    )
checksum = next(
    (asset for asset in assets if asset["name"] == selected["name"] + ".sha256"),
    None,
)
if checksum is None:
    raise SystemExit(f"Checksum asset missing for {selected['name']}")
(out / "asset-url.txt").write_text(selected["browser_download_url"])
(out / "checksum-url.txt").write_text(checksum["browser_download_url"])
(out / "asset-name.txt").write_text(selected["name"])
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

if ! "$INSTALL_DIR/bin/ffmpeg" -hide_banner -version >/dev/null ||    ! "$INSTALL_DIR/bin/ffprobe" -hide_banner -version >/dev/null ||    ! "$INSTALL_DIR/bin/ffplay" -hide_banner -version >/dev/null; then
  rm -rf "$INSTALL_DIR"
  if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then
    mv "$BACKUP" "$INSTALL_DIR"
  fi
  echo "Runtime test failed; previous installation restored if available." >&2
  exit 1
fi

printf '\nInstalled %s for Ubuntu %s / %s\n' "$(cat "$TMP_DIR/release-tag.txt")" "$UBUNTU_BASELINE" "$ARCH"
printf 'FFmpeg:  '; ffmpeg -hide_banner -version | head -n 1
printf 'FFprobe: '; ffprobe -hide_banner -version | head -n 1
printf 'FFplay:  '; ffplay -hide_banner -version | head -n 1
[[ -z "$BACKUP" ]] || echo "Previous installation backup: $BACKUP"
