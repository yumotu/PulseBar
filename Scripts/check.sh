#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
# CLT ships Swift Testing separately from the SDK; XCTest requires full Xcode.
TEST_FRAMEWORKS="$(xcode-select -p)/Library/Developer/Frameworks"
if [[ -d "$TEST_FRAMEWORKS/Testing.framework" ]]; then
    OVERLAY_FLAGS=()
    # Some CLT releases omit the optional Foundation overlay's Swift module.
    if [[ ! -d "$TEST_FRAMEWORKS/_Testing_Foundation.framework/Modules" ]]; then
        OVERLAY_FLAGS=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays)
    fi
    swift test --disable-xctest \
        "${OVERLAY_FLAGS[@]}" \
        -Xswiftc -F -Xswiftc "$TEST_FRAMEWORKS" \
        -Xlinker -F -Xlinker "$TEST_FRAMEWORKS" \
        -Xlinker -rpath -Xlinker "$TEST_FRAMEWORKS"
else
    swift test --disable-xctest
fi
