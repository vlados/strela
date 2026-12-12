#!/bin/bash
# Builds Strela.app: Rust core (static library) + SwiftUI shell, ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Strela.app"
ARCH="$(uname -m)"
# Rust's C dependencies must target the same macOS version as the Swift shell.
export MACOSX_DEPLOYMENT_TARGET=15.0

echo "==> Rust core"
cargo build --release -p strela-core

echo "==> SwiftUI shell"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The trailing frameworks/libs are what `cargo rustc -- --print native-static-libs` reports.
swiftc -O -swift-version 5 -parse-as-library \
    -target "$ARCH-apple-macos15.0" \
    -import-objc-header app/Bridge/strela.h \
    app/Sources/*.swift \
    target/release/libstrela_core.a \
    -framework Security -framework CoreFoundation -liconv \
    -o "$APP/Contents/MacOS/Strela"
strip -x "$APP/Contents/MacOS/Strela"

echo "==> Bundle"
cp app/Info.plist "$APP/Contents/Info.plist"
cp -R app/bg.lproj "$APP/Contents/Resources/"
MASTER="app/Assets/AppIcon-1024.png"
ICONSET="build/AppIcon.iconset"
test -r "$MASTER"
if [[ ! -f build/AppIcon.icns || ! -d "$ICONSET" || "$MASTER" -nt build/AppIcon.icns || build.sh -nt build/AppIcon.icns ]]; then
    mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$MASTER" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        d=$((s * 2))
        if [[ $d == 1024 ]]; then
            cp "$MASTER" "$ICONSET/icon_${s}x${s}@2x.png"
        else
            sips -z $d $d "$MASTER" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
        fi
    done
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "==> $APP ($(du -sh "$APP" | cut -f1))"
