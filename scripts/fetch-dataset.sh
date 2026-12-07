#!/bin/sh
# Downloads the contest dataset at a pinned commit and checks every file
# against data/SHA256SUMS, so the build always loads exactly the same data.
#   usage: fetch-dataset.sh <base-url> <target-dir>
set -eu
BASE="$1"
DIR="$2"
mkdir -p "$DIR"
cd "$DIR"
for f in $(awk '{print $2}' SHA256SUMS); do
  if [ ! -f "$f" ]; then
    curl -fsSL --retry 3 -o "$f" "$BASE/$f"
  fi
done
sha256sum -c SHA256SUMS
