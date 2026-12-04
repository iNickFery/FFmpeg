#!/usr/bin/env bash
set -Eeuo pipefail

# Ubuntu's packaged patchelf can be too old for some modern ELF objects.
# Use the upstream, architecture-specific release with a pinned checksum.
VERSION="0.19.3"
case "$(uname -m)" in
  x86_64)
    ARCH="x86_64"
    SHA256="38861b171079e440b25ac86483284f690d0ee7921dba98b0c8fe04a9b0a11667"
    ;;
  aarch64)
    ARCH="aarch64"
    SHA256="2281dd071995b449b9ce7c53c71d6d56ec3a280ae1cc66b779442abf624f7c10"
    ;;
  armv7l|armv7*)
    ARCH="armv7l"
    SHA256="9fd8cfe5eea206219cbc4a13bb3b1e051641976e2069a1146d3d015da0cdd01b"
    ;;
  ppc64le)
    ARCH="ppc64le"
    SHA256="f960f2f721004c29e324dcd32bf1f7e2273b8f4e8dd98bfd467b8a4fca962b10"
    ;;
  s390x)
    ARCH="s390x"
    SHA256="cce7950208424d54ff713176dd74f1352dde16a847d0f72ee7735a80e9626355"
    ;;
  riscv64)
    ARCH="riscv64"
    SHA256="365eb5e7370ac25bf42b6234a1f843233dbcc1682690b98be9c00a7d52244899"
    ;;
  *)
    echo "No pinned patchelf binary for architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ARCHIVE="$TMP_DIR/patchelf.tar.gz"
URL="https://github.com/NixOS/patchelf/releases/download/$VERSION/patchelf-$VERSION-$ARCH.tar.gz"

curl -fL --retry 3 "$URL" -o "$ARCHIVE"
echo "$SHA256  $ARCHIVE" | sha256sum --check -
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
PATCHELF_BIN="$(find "$TMP_DIR" -type f -name patchelf -perm -u+x -print -quit)"
if [[ -z "$PATCHELF_BIN" ]]; then
  echo "The upstream patchelf archive has no executable." >&2
  exit 1
fi
install -m 0755 "$PATCHELF_BIN" /usr/local/bin/patchelf
hash -r
patchelf --version
