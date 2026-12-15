#!/bin/bash
# Builds Strela.app: Rust core (static library) + SwiftUI shell, ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Strela.app"
ARCH="$(uname -m)"
# Rust's C dependencies must target the same macOS version as the Swift shell.
export MACOSX_DEPLOYMENT_TARGET=15.0

# Crash reports through Sentry are for the released builds only. The address comes from
# outside the repository; without it the app is built with no Sentry code at all.
# STRELA_SENTRY=0 turns it off on a machine that has the file.
SENTRY_CONFIG="${STRELA_SENTRY_CONFIG:-$HOME/.config/strela/sentry.env}"
SENTRY_FLAGS=()
STRELA_SENTRY_DSN="${STRELA_SENTRY_DSN:-}"
if [[ "${STRELA_SENTRY:-1}" == 0 ]]; then
    STRELA_SENTRY_DSN=""
elif [[ -z "$STRELA_SENTRY_DSN" && -f "$SENTRY_CONFIG" ]]; then
    source "$SENTRY_CONFIG"
fi
if [[ -n "$STRELA_SENTRY_DSN" ]]; then
    SENTRY_VERSION="9.37.0"
    SENTRY_SHA256="93ce95ade665fa27cc05c9b3e644cc4c9c599b39aaa49dae5b9b79041db30126"
    SENTRY_DIR="$HOME/Library/Caches/strela-build/sentry-$SENTRY_VERSION"
    if [[ ! -d "$SENTRY_DIR/Sentry.framework" ]]; then
        echo "==> Sentry SDK $SENTRY_VERSION"
        TMP="$(mktemp -d)"
        curl -fsSL -o "$TMP/sentry.zip" \
            "https://github.com/getsentry/sentry-cocoa/releases/download/$SENTRY_VERSION/Sentry.xcframework.zip"
        echo "$SENTRY_SHA256  $TMP/sentry.zip" | shasum -a 256 -c - >/dev/null
        ditto -x -k "$TMP/sentry.zip" "$TMP/sdk"
        mkdir -p "$SENTRY_DIR"
        ditto "$TMP/sdk/Sentry.xcframework/macos-arm64_arm64e_x86_64/Sentry.framework" "$SENTRY_DIR/Sentry.framework"
        rm -rf "$TMP"
    fi
    SENTRY_FLAGS=(-g -F "$SENTRY_DIR" -framework Sentry -lc++ -Xlinker -ObjC)
    # Line numbers for the engine. They go to the .dSYM, not into the app.
    export CARGO_PROFILE_RELEASE_DEBUG=line-tables-only CARGO_PROFILE_RELEASE_STRIP=none
fi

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
    ${SENTRY_FLAGS[@]+"${SENTRY_FLAGS[@]}"} \
    -o "$APP/Contents/MacOS/Strela"
rm -rf build/Strela.dSYM
if [[ -n "$STRELA_SENTRY_DSN" ]]; then
    # swiftc leaves it next to the binary. Sentry needs it to name functions and lines.
    mv "$APP/Contents/MacOS/Strela.dSYM" build/Strela.dSYM
fi
# Function names stay in, crash reports are unreadable without them.
strip -S "$APP/Contents/MacOS/Strela"

echo "==> Bundle"
cp app/Info.plist "$APP/Contents/Info.plist"
if [[ -n "$STRELA_SENTRY_DSN" ]]; then
    plutil -insert SentryDSN -string "$STRELA_SENTRY_DSN" "$APP/Contents/Info.plist"
fi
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
