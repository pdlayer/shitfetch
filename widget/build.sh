#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIDGET="$ROOT/widget"
RES="$WIDGET/Resources"
BUILD="$WIDGET/build"
DERIVED="$BUILD/DerivedData"
PROJECT="$WIDGET/ShitfetchWidget.xcodeproj"
APP="$DERIVED/Build/Products/Release/ShitfetchWidget.app"
RELOAD="$DERIVED/Build/Products/Release/reload-widget"
INSTALL=1
if [ "${1:-}" = "--no-install" ]; then
    INSTALL=0
fi

if [ ! -x "$ROOT/shitfetch" ]; then
    (cd "$ROOT" && make build)
fi

echo "==> building widget with Xcode"
rm -rf "$BUILD"
mkdir -p "$BUILD"
xcodebuild -project "$PROJECT" -scheme ShitfetchWidget -configuration Release \
    -derivedDataPath "$DERIVED" build
xcodebuild -project "$PROJECT" -scheme reload-widget -configuration Release \
    -derivedDataPath "$DERIVED" build

if [ ! -d "$APP" ] || [ ! -x "$RELOAD" ]; then
    echo "xcodebuild did not produce the expected products" >&2
    exit 1
fi

if [ "$INSTALL" = "0" ]; then
    echo "built: $APP"
    exit 0
fi

DEST="$HOME/Applications/ShitfetchWidget.app"
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "$APP" "$DEST"

SUPPORT="$HOME/Library/Application Support/ShitfetchWidget"
mkdir -p "$SUPPORT/bin"
cp "$ROOT/shitfetch" "$SUPPORT/bin/shitfetch"
cp "$RELOAD" "$SUPPORT/bin/reload-widget"
cp "$WIDGET/update-cache.sh" "$SUPPORT/update-cache.sh"
cp "$RES/widget-config.json" "$SUPPORT/config.json"
chmod +x "$SUPPORT/bin/shitfetch" "$SUPPORT/bin/reload-widget" "$SUPPORT/update-cache.sh"
"$SUPPORT/update-cache.sh"

PLIST="$HOME/Library/LaunchAgents/com.shitfetch.widget.cache.plist"
mkdir -p "$HOME/Library/LaunchAgents"
python3 - "$RES/com.shitfetch.widget.cache.plist.in" "$PLIST" "$SUPPORT/update-cache.sh" "$SUPPORT/cache.log" <<'PY'
import sys
src, dst, script, log = sys.argv[1:5]
s = open(src).read()
s = s.replace('SHITFETCH_WIDGET_UPDATE_SCRIPT', script).replace('SHITFETCH_WIDGET_LOG', log)
open(dst, 'w').write(s)
PY
launchctl bootout "gui/$(id -u)/com.shitfetch.widget.cache" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST" || true

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -f "$DEST" || true
fi
APPEX_INSTALLED="$DEST/Contents/PlugIns/ShitfetchWidgetExtension.appex"
pluginkit -a "$APPEX_INSTALLED" >/dev/null 2>&1 || true
pluginkit -e use -i com.shitfetch.widget.extension >/dev/null 2>&1 || true

echo "Installed: $DEST"
echo "Open the macOS widget gallery (right-click the desktop → Edit Widgets) and add shitfetch."
echo "Data refreshes every 5 minutes; manually: \"$SUPPORT/update-cache.sh\""
