#!/bin/bash
# Renders the quota page from every fixture: page alone, full panel, and the demo window.
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
swift build --product PulseBar
BIN_DIR="$(swift build --show-bin-path)"
OUT_DIR="${1:-$PROJECT_DIR/dist/quota-preview}"
mkdir -p "$OUT_DIR"
for fixture in normal loading idle empty unauthorized offline failed edge partial; do
    "$BIN_DIR/PulseBar" --quota-preview "$fixture" "$OUT_DIR/$fixture.png"
    "$BIN_DIR/PulseBar" --fixture "$fixture" --show-quota --preview "$OUT_DIR/panel-$fixture.png"
done
"$BIN_DIR/PulseBar" --quota-preview normal "$OUT_DIR/normal-dark.png" --dark
"$BIN_DIR/PulseBar" --fixture normal --show-quota --preview "$OUT_DIR/panel-normal-dark.png" --dark
"$BIN_DIR/PulseBar" --quota-demo-preview "$OUT_DIR/demo.png" --fixture normal
"$BIN_DIR/PulseBar" --quota-demo-preview "$OUT_DIR/demo-dark.png" --fixture edge --dark
