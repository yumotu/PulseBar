#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
swift build --product PulseBar
BIN_DIR="$(swift build --show-bin-path)"
OUT_DIR="${1:-$PROJECT_DIR/dist/quota-preview}"
mkdir -p "$OUT_DIR"
for fixture in normal loading idle empty unauthorized offline failed edge partial; do
    "$BIN_DIR/PulseBar" --quota-preview "$fixture" "$OUT_DIR/$fixture.png"
done
"$BIN_DIR/PulseBar" --quota-preview normal "$OUT_DIR/normal-dark.png" --dark
