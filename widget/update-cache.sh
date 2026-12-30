#!/bin/sh
set -eu

DIR="$HOME/Library/Application Support/ShitfetchWidget"
BIN="$DIR/bin/shitfetch"

if [ ! -x "$BIN" ]; then
    if command -v shitfetch >/dev/null 2>&1; then
        BIN="$(command -v shitfetch)"
    elif [ -x /usr/local/bin/shitfetch ]; then
        BIN=/usr/local/bin/shitfetch
    elif [ -x /opt/homebrew/bin/shitfetch ]; then
        BIN=/opt/homebrew/bin/shitfetch
    else
        echo "shitfetch binary not found" >&2
        exit 1
    fi
fi

mkdir -p "$DIR"
rm -f "$DIR"/status.txt.tmp.* "$DIR"/status-medium.txt.tmp.* "$DIR"/status-small.txt.tmp.*

CFG="$DIR/config.json"

# Large widget: all modules, no logo, large readable text
if ! "$BIN" -l none -c "$CFG" --modules os,host,kernel,cpu,gpu,memory,swap,disk,shell,terminal,wm/de,init,pkgs,locale,local-ip,uptime >"$DIR/status.txt.tmp.$$" 2>/dev/null; then
    rm -f "$DIR/status.txt.tmp.$$"
    exit 1
fi
mv "$DIR/status.txt.tmp.$$" "$DIR/status.txt"

# Medium widget: mini logo + compact modules
if ! "$BIN" -t mini -c "$CFG" --modules os,host,kernel,cpu,gpu,memory,swap,disk,shell,init,pkgs,uptime >"$DIR/status-medium.txt.tmp.$$" 2>/dev/null; then
    rm -f "$DIR/status-medium.txt.tmp.$$"
    exit 1
fi
mv "$DIR/status-medium.txt.tmp.$$" "$DIR/status-medium.txt"

# Small widget: no logo, short module list
if ! "$BIN" -l none -c "$CFG" --modules os,host,kernel,shell,init,pkgs,locale,local-ip,uptime >"$DIR/status-small.txt.tmp.$$" 2>/dev/null; then
    rm -f "$DIR/status-small.txt.tmp.$$"
    exit 1
fi
mv "$DIR/status-small.txt.tmp.$$" "$DIR/status-small.txt"

if [ -x "$DIR/bin/reload-widget" ]; then
    "$DIR/bin/reload-widget" >/dev/null 2>&1 || true
fi
