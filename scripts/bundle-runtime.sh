#!/usr/bin/env bash
set -Eeuo pipefail

ROOTFS="${1:?Usage: bundle-runtime.sh <rootfs> <prefix> }"
PREFIX="${2:?Usage: bundle-runtime.sh <rootfs> <prefix> }"
LIBDIR="$ROOTFS$PREFIX/lib"
BINDIR="$ROOTFS$PREFIX/bin"
mkdir -p "$LIBDIR"

# Resolve FFmpeg libraries from the staged prefix while scanning dependencies.
# The binaries have not received their final $ORIGIN RUNPATH yet.
export LD_LIBRARY_PATH="$LIBDIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

for executable in ffmpeg ffprobe ffplay; do
  [[ -x "$BINDIR/$executable" ]] || {
    echo "Missing executable: $BINDIR/$executable" >&2
    exit 1
  }
done

# Bundle non-glibc shared-library dependencies so the release does not depend
# on the exact set of -dev packages installed on the destination VPS.
is_core_system_library() {
  local name="$1"
  case "$name" in
    libc.so.*|libm.so.*|libpthread.so.*|libdl.so.*|librt.so.*|\
    libresolv.so.*|libutil.so.*|libnss_*.so.*|ld-linux*.so.*|\
    libgcc_s.so.*|linux-vdso.so.*)
      return 0 ;;
    *) return 1 ;;
  esac
}

declare -A SEEN=()
QUEUE=("$BINDIR/ffmpeg" "$BINDIR/ffprobe" "$BINDIR/ffplay")
for optional_tool in avmenc avmdec; do
  [[ -x "$BINDIR/$optional_tool" ]] && QUEUE+=("$BINDIR/$optional_tool")
done
shopt -s nullglob
for library in "$LIBDIR"/*.so "$LIBDIR"/*.so.*; do
  [[ -f "$library" ]] && QUEUE+=("$library")
done

index=0
while (( index < ${#QUEUE[@]} )); do
  current="${QUEUE[$index]}"
  ((index+=1))
  [[ -n "${SEEN[$current]:-}" ]] && continue
  SEEN[$current]=1

  if ! output="$(ldd "$current" 2>&1)"; then
    echo "ldd failed for $current" >&2
    echo "$output" >&2
    exit 1
  fi
  if grep -q 'not found' <<<"$output"; then
    echo "Unresolved runtime dependency for $current:" >&2
    echo "$output" >&2
    exit 1
  fi

  mapfile -t dependencies < <(
    awk '
      $2 == "=>" && $3 ~ /^\// { print $3 }
      $1 ~ /^\// { print $1 }
    ' <<<"$output" | sort -u
  )

  for dependency in "${dependencies[@]}"; do
    [[ -e "$dependency" ]] || continue
    case "$dependency" in
      "$ROOTFS"/*) continue ;;
    esac
    name="$(basename "$dependency")"
    is_core_system_library "$name" && continue
    destination="$LIBDIR/$name"
    if [[ ! -e "$destination" ]]; then
      cp -L --preserve=mode,timestamps "$dependency" "$destination"
      QUEUE+=("$destination")
      echo "Bundled runtime library: $name"
    fi
  done
done

# Every bundled DSO searches beside itself; binaries search in ../lib.
while IFS= read -r -d '' elf; do
  # Ignore non-ELF files that happen to have a .so-like filename.
  if ! readelf -h "$elf" >/dev/null 2>&1; then
    echo "Skipping non-ELF runtime file: $elf"
    continue
  fi
  echo "Patching runtime library RPATH: $(basename "$elf")"
  patchelf --set-rpath '$ORIGIN' "$elf"
done < <(find "$LIBDIR" -maxdepth 1 -type f -name '*.so*' -print0)
for executable in ffmpeg ffprobe ffplay avmenc avmdec; do
  [[ -x "$BINDIR/$executable" ]] || continue
  echo "Patching executable RPATH: $executable"
  patchelf --set-rpath '$ORIGIN/../lib:$ORIGIN' "$BINDIR/$executable"
done

# Confirm there are no unresolved ELF dependencies after bundling.
for executable in ffmpeg ffprobe ffplay avmenc avmdec; do
  [[ -x "$BINDIR/$executable" ]] || continue
  output="$(ldd "$BINDIR/$executable")"
  if grep -q 'not found' <<<"$output"; then
    echo "Unresolved dependency remains in $executable:" >&2
    echo "$output" >&2
    exit 1
  fi
done
