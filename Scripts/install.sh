#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/dist/PulseBar.app"
DEST_DIR="$HOME/Applications/PulseBar.app"
if [[ ! -d "$APP_DIR" ]]; then bash "$PROJECT_DIR/Scripts/build.sh"; fi
# Updating a running executable in-place can leave an inconsistent code signature.
if pgrep -x PulseBar >/dev/null; then
    printf '请先从 PulseBar 菜单退出应用，然后重新运行安装脚本。\n' >&2
    exit 1
fi
if [[ -e "$DEST_DIR" ]]; then
    EXISTING_ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$DEST_DIR/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$EXISTING_ID" != "local.pulsebar.monitor" ]]; then
        printf '目标路径已有其他应用，未进行覆盖：%s\n' "$DEST_DIR" >&2
        exit 1
    fi
fi
mkdir -p "$HOME/Applications"
ditto "$APP_DIR" "$DEST_DIR"
codesign --verify --deep --strict "$DEST_DIR"
"$DEST_DIR/Contents/MacOS/PulseBar" --detect
open "$DEST_DIR"
printf 'Installed %s\n' "$DEST_DIR"
