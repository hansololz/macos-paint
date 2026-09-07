#!/bin/zsh
# Builds Paint.app into ./build. Usage: ./build.sh [--run]
set -e
cd "$(dirname "$0")"

if ! swift build -c release 2>&1 | grep -v '^\[' ; then :; fi
BIN=".build/release/Paint"
# swift build's exit status is lost in the pipe; verify via a second, cheap invocation.
swift build -c release >/dev/null 2>&1 || { echo "Build failed"; exit 1; }

APP="build/Paint.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Paint"
cp Info.plist "$APP/Contents/Info.plist"
[ -f Resources/Paint.icns ] && cp Resources/Paint.icns "$APP/Contents/Resources/Paint.icns"
echo "APPL????" > "$APP/Contents/PkgInfo"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

if [ "$1" = "--run" ]; then
  open "$APP"
fi
