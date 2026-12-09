#!/usr/bin/env bash
# Puts Jacket in $DIR/$ROOT unless the cache already holds it. Takes it from this repository's unmodified mirror of the
# upstream release (see .github/workflows/mirror-jacket.yml), and checks it against the checksums committed next to
# this script, so a replaced asset fails the job.
set -euo pipefail
base="${JACKET_MIRROR:-https://github.com/PowerUser64/jai-libs/releases/download}/jacket-$VERSION"

if [ -f "$DIR/$ROOT/.setup-complete" ]; then
  echo "Using the cached Jacket $VERSION in $DIR"
  exit 0
fi

expected="$(awk -v f="$ARCHIVE" '$2 == f { print $1 }' "$SUMS")"
if [ -z "$expected" ]; then
  echo "::error::$SUMS has no checksum for $ARCHIVE" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading $base/$ARCHIVE"
curl -fsSL --retry 3 --proto '=https,file' -o "$tmp/$ARCHIVE" "$base/$ARCHIVE" || {
  echo "::error::could not download $base/$ARCHIVE" >&2
  exit 1
}
if command -v sha256sum > /dev/null; then actual="$(sha256sum "$tmp/$ARCHIVE" | awk '{print $1}')"
else actual="$(shasum -a 256 "$tmp/$ARCHIVE" | awk '{print $1}')"; fi
if [ "$actual" != "$expected" ]; then
  echo "::error::checksum mismatch for $ARCHIVE: expected $expected, got $actual" >&2
  exit 1
fi
echo "Verified SHA-256 $actual"

mkdir "$tmp/unpack"
case "$ARCHIVE" in
  *.zip)
    if command -v 7z > /dev/null; then 7z x -y -o"$tmp/unpack" "$tmp/$ARCHIVE" > /dev/null
    else powershell.exe -NoProfile -Command "Expand-Archive -LiteralPath '$(cygpath -w "$tmp/$ARCHIVE")' -DestinationPath '$(cygpath -w "$tmp/unpack")' -Force"; fi ;;
  *) tar -xzf "$tmp/$ARCHIVE" -C "$tmp/unpack" ;;
esac
if [ ! -d "$tmp/unpack/$ROOT/stdlib" ]; then
  echo "::error::$ARCHIVE does not contain $ROOT/stdlib" >&2
  exit 1
fi

rm -rf "$DIR"
mkdir -p "$DIR"
mv "$tmp/unpack/$ROOT" "$DIR/$ROOT"
touch "$DIR/$ROOT/.setup-complete"
echo "Installed Jacket $VERSION in $DIR/$ROOT"
