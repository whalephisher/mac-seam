#!/bin/bash
# Quit any running Mac Seam, rebuild build/Mac Seam.app, and launch it with Settings open.
# Use this after code changes so macOS does not keep an old process alive.
#
#   Scripts/run-app.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Mac Seam.app"
BUNDLE_ID="com.whalephisher.MacSeam"

# Prefer a clean quit so preferences (e.g. native screenshot thumbnail) can restore.
if pgrep -f "/Mac Seam.app/Contents/MacOS/MacSeam" >/dev/null 2>&1 \
    || pgrep -x MacSeam >/dev/null 2>&1; then
    echo "Quitting Mac Seam…"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" 2>/dev/null || true
    for _ in $(seq 1 20); do
        pgrep -f "/Mac Seam.app/Contents/MacOS/MacSeam" >/dev/null 2>&1 || pgrep -x MacSeam >/dev/null 2>&1 || break
        sleep 0.1
    done
    # Still around (hung, or no AppleEvent response): force it.
    pkill -f "/Mac Seam.app/Contents/MacOS/MacSeam" 2>/dev/null || true
    pkill -x MacSeam 2>/dev/null || true
    sleep 0.2
fi

Scripts/build-app.sh

# LSUIElement apps do not show a window on plain launch. Pass --settings so Settings opens.
open "$APP" --args --settings
echo "Launched $APP (Settings should open; menu bar icon is Mac Seam)"
