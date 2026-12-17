#!/usr/bin/env bash
set -euo pipefail

# Downloads the pinned Sparkle 2 release into vendor/Sparkle (gitignored; tu su generate_keys i sign_update) and verifies it
# against a pinned SHA-256 before unpacking. Idempotent: does nothing if already present.

SPARKLE_VERSION="2.10.1"
SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT_DIR/vendor/Sparkle"
STAMP="$DEST/.version"

if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$SPARKLE_VERSION" && -d "$DEST/Sparkle.framework" ]]; then
  echo "OK: Sparkle $SPARKLE_VERSION already in vendor/Sparkle."
  exit 0
fi

WORK="$(mktemp -d -t sparkle-fetch)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Downloading Sparkle $SPARKLE_VERSION..."
curl --proto '=https' --tlsv1.2 -fsSL "$SPARKLE_URL" -o "$WORK/sparkle.tar.xz"

ACTUAL="$(shasum -a 256 "$WORK/sparkle.tar.xz" | awk '{print $1}')"
if [[ "$ACTUAL" != "$SPARKLE_SHA256" ]]; then
  echo "ERROR: Sparkle checksum mismatch (expected $SPARKLE_SHA256, got $ACTUAL)." >&2
  exit 1
fi

mkdir -p "$WORK/out"
tar -xJf "$WORK/sparkle.tar.xz" -C "$WORK/out"
rm -rf "$DEST"
mkdir -p "$(dirname "$DEST")"
mv "$WORK/out" "$DEST"
echo "$SPARKLE_VERSION" > "$STAMP"
echo "OK: Sparkle $SPARKLE_VERSION unpacked to vendor/Sparkle (sha256 verified)."
