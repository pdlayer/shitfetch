# shitfetch WidgetKit widget (macOS)

Native macOS desktop & Notification Center widget rendering real `shitfetch` terminal output (ASCII logo, ANSI colors, module rows) with no reimplemented UI.

## Features

- **Widget families**: `small` (no logo, 9 short modules), `medium` (mini logo, 12 modules), `large` (no logo, 16 modules) — text scales to fit and never wraps.
- **ANSI renderer** (`Sources/ShitfetchWidget.swift`): 16/256-color and truecolor SGR, bold/dim, embedded 5×7 bitmap glyphs.
- **Xcode project** (`ShitfetchWidget.xcodeproj`): `ShitfetchWidget` host app, `ShitfetchWidgetExtension` appex, `reload-widget` CLI, ad-hoc signed, shared schemes.
- **Sandboxed cache feed**: reads `~/Library/Application Support/ShitfetchWidget/status{,-medium,-small}.txt`.
- **LaunchAgent** (`com.shitfetch.widget.cache`): refreshes the cache every 5 minutes, plus manual `update-cache.sh`.

## Build & Install

```sh
make build              # build /path/to/shitfetch binary
./widget/build.sh       # xcodebuild + install + LaunchAgent + first snapshot
./widget/build.sh --no-install   # build widget products only
```

The script installs:

- `~/Applications/ShitfetchWidget.app` (host app + embedded extension);
- `~/Library/Application Support/ShitfetchWidget/{bin/shitfetch,bin/reload-widget,update-cache.sh,config.json}`;
- `~/Library/LaunchAgents/com.shitfetch.widget.cache.plist`.

Alternatively, open `widget/ShitfetchWidget.xcodeproj` in Xcode and build the `ShitfetchWidget` or `reload-widget` scheme.

After installation, open the macOS widget gallery (right-click the desktop → Edit Widgets) and add **shitfetch**.

## Uninstall

```sh
launchctl bootout "gui/$(id -u)/com.shitfetch.widget.cache" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.shitfetch.widget.cache.plist"
rm -rf "$HOME/Applications/ShitfetchWidget.app"
rm -rf "$HOME/Library/Application Support/ShitfetchWidget"
```
