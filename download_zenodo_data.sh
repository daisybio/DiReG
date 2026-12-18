#!/bin/sh
# Download and extract the DiReG data from Zenodo (record 15458798, ~8.4 GB).
#
# Usage: ./download_zenodo_data.sh [OUTPUT_DIR] [FILE ...]
#   OUTPUT_DIR  where to extract (default: zenodo_data)
#   FILE        subset of: chromadb paperqa_data direg_data (default: all)
#
# Files are downloaded one by one (Zenodo's "files-archive" bulk endpoint
# returns HTTP 403), interrupted downloads are resumed, and every archive is
# checked against its MD5 checksum before extraction.

set -eu

RECORD=15458798
OUTPUT_DIR="${1:-zenodo_data}"
[ $# -gt 0 ] && shift
FILES="${*:-chromadb paperqa_data direg_data}"

# expected MD5 checksum per archive (from the Zenodo record)
checksum() {
  case "$1" in
    chromadb)     echo 49dbfbec86b0559259b1df412f9e2592 ;;
    paperqa_data) echo 286894e3796ff303ab45ca88ad5d8841 ;;
    direg_data)   echo 90c1c329bdffa837b5134ed0ac3e2521 ;;
    *) echo "Unknown file: $1 (expected chromadb, paperqa_data or direg_data)" >&2; exit 1 ;;
  esac
}

md5_of() {
  if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | cut -d' ' -f1
  else md5 -q "$1"; fi
}

command -v curl >/dev/null 2>&1 || { echo "curl is required" >&2; exit 1; }

mkdir -p "$OUTPUT_DIR"
cd "$OUTPUT_DIR"
echo "Downloading Zenodo record $RECORD to: $(pwd)"

for name in $FILES; do
  expected=$(checksum "$name")
  archive="$name.tar.gz"
  marker=".$name.extracted"

  if [ -f "$marker" ]; then
    echo "[$name] already extracted, skipping"
    continue
  fi

  echo "[$name] downloading..."
  attempt=1
  until curl -fL -C - --retry 10 --retry-delay 5 --retry-all-errors \
          -o "$archive" "https://zenodo.org/api/records/$RECORD/files/$archive/content"; do
    attempt=$((attempt + 1))
    [ $attempt -gt 5 ] && { echo "[$name] download failed" >&2; exit 1; }
    echo "[$name] download interrupted, resuming (attempt $attempt)..."
    sleep 5
  done

  echo "[$name] verifying checksum..."
  actual=$(md5_of "$archive")
  if [ "$actual" != "$expected" ]; then
    echo "[$name] checksum mismatch (got $actual, expected $expected)." >&2
    echo "[$name] Delete $OUTPUT_DIR/$archive and run the script again." >&2
    exit 1
  fi

  echo "[$name] extracting..."
  tar -xzf "$archive"
  rm "$archive"
  touch "$marker"
  echo "[$name] done"
done

echo "All requested Zenodo files are in: $(pwd)"
