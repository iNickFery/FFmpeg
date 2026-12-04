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

# Check and install optional archive extractors. tar/gzip support is provided by tar.
# If package installation fails, continue with formats whose tools are available.
MISSING_PACKAGES=()
for tool_package in "xz:xz-utils" "zstd:zstd" "unzip:unzip"; do
  tool_name="${tool_package%%:*}"
  package_name="${tool_package#*:}"
  if ! command -v "$tool_name" >/dev/null 2>&1; then
    MISSING_PACKAGES+=("$package_name")
  fi
done
if (( ${#MISSING_PACKAGES[@]} > 0 )); then
  echo "Missing archive tools: ${MISSING_PACKAGES[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    if apt-get update && apt-get install -y --no-install-recommends "${MISSING_PACKAGES[@]}"; then
      echo "Archive tools installed."
    else
      echo "Could not install all archive tools; available formats will still be tried."
    fi
  else
    echo "apt-get is unavailable; only formats with existing extractors will be tried."
  fi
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
# Parse the space-separated architecture candidates passed by Bash.
architectures = sys.argv[3].split()
out = pathlib.Path(sys.argv[4])
assets = metadata.get("assets", [])
candidates = []

# Prefer XZ for each CPU target. Keep tar.gz as a compatibility fallback.
for arch in architectures:
    for extension in ("tar.xz", "tar.zst", "zip", "tar.gz"):
        suffix = f"-ubuntu{baseline}-{arch}-full.{extension}"
        package = next(
            (asset for asset in assets
             if asset["name"].startswith("ffmpeg-")
             and asset["name"].endswith(suffix)),
            None,
        )
        if package is None:
            continue
        checksum = next(
            (asset for asset in assets
             if asset["name"] == package["name"] + ".sha256"),
            None,
        )
        if checksum is None:
            print(f"Skipping {package['name']}: checksum asset is missing", file=sys.stderr)
            continue
        candidates.append("\t".join((
            package["name"],
            package["browser_download_url"],
            checksum["browser_download_url"],
        )))
if not candidates:
    available = "\n".join(
        asset["name"] for asset in assets
        if asset["name"].endswith((".tar.xz", ".tar.zst", ".zip", ".tar.gz"))
    ) or "(no packages found)"
    raise SystemExit(
        f"No matching package for Ubuntu {baseline} / {', '.join(architectures)}. "
        f"Available packages:\n{available}"
    )
(out / "package-candidates.tsv").write_text("\n".join(candidates) + "\n")
(out / "release-tag.txt").write_text(metadata.get("tag_name", "unknown"))
PY

mkdir -p "$TMP_DIR/extracted"
ARCHIVE_NAME=""
NEW_PREFIX=""
while IFS=$'\t' read -r candidate_name candidate_url checksum_url; do
  if [[ "$candidate_name" == *.tar.xz ]] && ! command -v xz >/dev/null 2>&1; then
    echo "Skipping $candidate_name: XZ support is not available."
    continue
  fi
  if [[ "$candidate_name" == *.tar.zst ]] && ! command -v zstd >/dev/null 2>&1; then
    echo "Skipping $candidate_name: Zstandard support is not available."
    continue
  fi
  if [[ "$candidate_name" == *.zip ]] && ! command -v unzip >/dev/null 2>&1; then
    echo "Skipping $candidate_name: ZIP support is not available."
    continue
  fi

  echo "Trying package: $candidate_name"
  if ! curl --fail --silent --show-error --location --retry 2 \
      "$candidate_url" -o "$TMP_DIR/$candidate_name"; then
    echo "Download failed for $candidate_name; trying the next format."
    continue
  fi
  if ! curl --fail --silent --show-error --location --retry 2 \
      "$checksum_url" -o "$TMP_DIR/$candidate_name.sha256"; then
    echo "Checksum download failed for $candidate_name; trying the next format."
    continue
  fi
  if ! (cd "$TMP_DIR" && sha256sum --check "$candidate_name.sha256"); then
    echo "Checksum validation failed for $candidate_name; trying the next format."
    continue
  fi

  rm -rf "$TMP_DIR/extracted"
  mkdir -p "$TMP_DIR/extracted"
  case "$candidate_name" in
    *.tar.xz)
      if ! tar -xJf "$TMP_DIR/$candidate_name" -C "$TMP_DIR/extracted"; then
        echo "Could not extract $candidate_name; trying the next format."
        continue
      fi
      ;;
    *.tar.zst)
      if ! tar --zstd -xf "$TMP_DIR/$candidate_name" -C "$TMP_DIR/extracted"; then
        echo "Could not extract $candidate_name; trying the next format."
        continue
      fi
      ;;
    *.zip)
      if ! unzip -q "$TMP_DIR/$candidate_name" -d "$TMP_DIR/extracted"; then
        echo "Could not extract $candidate_name; trying the next format."
        continue
      fi
      ;;
    *.tar.gz)
      if ! tar -xzf "$TMP_DIR/$candidate_name" -C "$TMP_DIR/extracted"; then
        echo "Could not extract $candidate_name; trying the next format."
        continue
      fi
      ;;
  esac

  candidate_prefix="$TMP_DIR/extracted/opt/ffmpeg-full"
  package_valid=true
  for executable in ffmpeg ffprobe ffplay; do
    if [[ ! -x "$candidate_prefix/bin/$executable" ]]; then
      package_valid=false
      break
    fi
  done
  if [[ "$package_valid" != true ]]; then
    echo "Package $candidate_name is incomplete; trying the next format."
    continue
  fi

  ARCHIVE_NAME="$candidate_name"
  NEW_PREFIX="$candidate_prefix"
  break
done < "$TMP_DIR/package-candidates.tsv"

if [[ -z "$ARCHIVE_NAME" || -z "$NEW_PREFIX" ]]; then
  echo "Could not download, verify, and extract any compatible FFmpeg package." >&2
  exit 1
fi
echo "Using verified package: $ARCHIVE_NAME"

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

printf '\nInstalled %s (%s) for Ubuntu %s / %s\n' "$(cat "$TMP_DIR/release-tag.txt")" "$ARCHIVE_NAME" "$UBUNTU_BASELINE" "$ARCH"
printf 'FFmpeg:  '; ffmpeg -hide_banner -version | head -n 1
printf 'FFprobe: '; ffprobe -hide_banner -version | head -n 1
printf 'FFplay:  '; ffplay -hide_banner -version | head -n 1
[[ -z "$BACKUP" ]] || echo "Previous installation backup: $BACKUP"
