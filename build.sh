#!/bin/zsh
# Builds Panel Hub.app with the Command Line Tools (no Xcode needed). Runs the tests first.
#   ./build.sh           build into build/
#   ./build.sh install   build, copy to /Applications and open it
#   ./build.sh icon      redraw Resources/AppIcon.icns from tools/make_icon.swift
set -euo pipefail
cd "${0:A:h}"

if [ "${1:-}" = "icon" ]; then
  mkdir -p build
  swiftc tools/make_icon.swift -o build/make_icon
  ./build/make_icon build/icon_1024.png
  /bin/rm -rf build/AppIcon.iconset
  mkdir build/AppIcon.iconset
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
  echo "Wrote Resources/AppIcon.icns"
  exit
fi

mkdir -p build
swiftc -O Sources/Core.swift tests/main.swift -o build/tests
./build/tests

APP="build/Panel Hub.app"
/bin/rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Universal: one binary for Apple Silicon and Intel Macs.
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -target $arch-apple-macos13.0 Sources/*.swift -o build/PanelHub-$arch
  clang -O2 -target $arch-apple-macos13.0 Helpers/TangentHub.c -o build/TangentHub-$arch
done
lipo -create build/PanelHub-arm64 build/PanelHub-x86_64 -output "$APP/Contents/MacOS/PanelHub"
lipo -create build/TangentHub-arm64 build/TangentHub-x86_64 -output "$APP/Contents/MacOS/TangentHub"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/Profiles "$APP/Contents/Resources/"
cp Resources/AppIcon.icns Resources/OzColor-*.png "$APP/Contents/Resources/"
# Signing identity: SIGN_ID if set, else Developer ID Application, else Apple Development, else ad hoc.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | grep -m1 -o '"Developer ID Application: [^"]*"' | tr -d '"' || true)}"
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"' || true)}"
case "$SIGN_ID" in
  "Developer ID Application:"*) OPTS=(--options runtime --timestamp) ;;
  "")                           OPTS=(); SIGN_ID=- ;;
  *)                            OPTS=(--options runtime) ;;
esac
codesign --force $OPTS --sign "$SIGN_ID" "$APP/Contents/MacOS/TangentHub"
codesign --force $OPTS --sign "$SIGN_ID" "$APP"
echo "Built $APP, signed: $SIGN_ID"

if [ "${1:-}" = "install" ]; then
  # Quit this app and the old builds it replaces (Tangent Emulator kept the same bundle ID), then install.
  for id in fr.oz-color.tangentemulator fr.oz-color.blacktangent; do
    /usr/bin/osascript -e "tell application id \"$id\" to quit" 2>/dev/null || true
  done
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x PanelHub >/dev/null || pgrep -x TangentEmulator >/dev/null || pgrep -x BlackTangent >/dev/null || break; sleep 0.5; done
  /bin/rm -rf "/Applications/Panel Hub.app" "/Applications/Tangent Emulator.app" "/Applications/BlackTangent.app"
  /usr/bin/ditto "$APP" "/Applications/Panel Hub.app"
  open "/Applications/Panel Hub.app"
  echo "Installed in /Applications"
fi
