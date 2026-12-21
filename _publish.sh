#!/bin/bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 <ig-suffix> [source-dir-name]"
  echo "  ig-suffix:      e.g. 'base', 'vitalsigns', 'lifestyle'"
  echo "  source-dir-name: source directory name (default: ig-lt-<ig-suffix>)"
  exit 1
fi

IG_SUFFIX="$1"
SOURCE_DIR="${2:-ig-lt-$IG_SUFFIX}"
BASE_DIR="/Users/igor/source/hl7lt"
PUB_DIR="$BASE_DIR/publication"

java -jar "$BASE_DIR/publisher.jar" -go-publish \
   -source    "$BASE_DIR/$SOURCE_DIR" \
   -web       "$PUB_DIR/docs" \
   -history   "$BASE_DIR/ig-history" \
   -registry  "$BASE_DIR/ig-registry/fhir-ig-list.json" \
   -temp      "$PUB_DIR/temp" \
   -templates "$PUB_DIR/templates"

# The publisher writes straight to docs/$IG_SUFFIX/ (see layout-rules in docs/publish-setup.json)
# and removes outdated files there itself. Confirm the release arrived before touching the root pages.
RELEASE=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["path"].rstrip("/").rsplit("/", 1)[-1])' \
   "$BASE_DIR/$SOURCE_DIR/publication-request.json")

if [ ! -d "$PUB_DIR/docs/$IG_SUFFIX/$RELEASE" ]; then
  echo "Release not found in docs/$IG_SUFFIX/$RELEASE. Check the publisher output above." >&2
  exit 1
fi

# Ensure root has index.html, history.html, en/lt redirects, and copies of package.tgz/full-ig.zip from latest
"$PUB_DIR/_ensure_ig_root.sh" "$IG_SUFFIX"

echo "Done publishing $IG_SUFFIX $RELEASE. Review the changes in docs/ before you commit."
