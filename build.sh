#!/bin/bash
# WiFiMonitor.app をビルドする
set -e
cd "$(dirname "$0")"

APP="WiFiMonitor.app"
BIN="WiFiMonitor"

echo "==> コンパイル中..."
swiftc -O main.swift -o "$BIN" \
    -framework Cocoa -framework CoreWLAN -framework CoreLocation

echo "==> .app バンドル作成中..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
mv "$BIN" "$APP/Contents/MacOS/$BIN"

echo "==> 署名 (ad-hoc)..."
codesign --force --deep --sign - "$APP" || echo "(署名スキップ)"

echo "==> 完了: $(pwd)/$APP"
echo "起動: open $APP"
