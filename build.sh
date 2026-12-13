#!/bin/bash
# Builds FloatingTodo.app from the .swift files in this folder.
#
#   bash build.sh            Build for this Mac and open it (quits a running copy first)
#   bash build.sh install    Build for Apple silicon + Intel, copy to /Applications and open it
#   bash build.sh build      Build for Apple silicon + Intel and stop there (used by CI)
#
# Keep this file plain ASCII: macOS's bash 3.2 can misread non-ASCII text next to a $VARIABLE.
set -euo pipefail
cd "$(dirname "$0")"

APP="FloatingTodo"
BUNDLE_ID="com.example.FloatingTodo"   # change to your own reverse-DNS id before publishing
VERSION="2.1.1"
MIN_MACOS="14.0"
MODE="${1:-run}"

case "${MODE}" in
  run|install|build) ;;
  *) echo "Usage: bash build.sh [run|install|build]" >&2; exit 2 ;;
esac

if ! command -v swiftc >/dev/null; then
  echo "swiftc not found. Install Xcode, or run: xcode-select --install" >&2
  exit 1
fi

if [[ "${MODE}" != "run" ]]; then
  ARCHS=(arm64 x86_64)
else
  ARCHS=("$(uname -m)")
fi

rm -rf "${APP}.app" .build-tmp
mkdir -p .build-tmp "${APP}.app/Contents/MacOS" "${APP}.app/Contents/Resources"

for ARCH in "${ARCHS[@]}"; do
  echo "Compiling for ${ARCH}..."
  swiftc -O -swift-version 5 -parse-as-library \
    -target "${ARCH}-apple-macos${MIN_MACOS}" \
    -o ".build-tmp/${APP}-${ARCH}" ./*.swift -lsqlite3
done
lipo -create .build-tmp/"${APP}"-* -output "${APP}.app/Contents/MacOS/${APP}"
rm -rf .build-tmp

# Optional app icon: put an AppIcon.icns next to this script.
ICON_KEY=""
if [[ -f AppIcon.icns ]]; then
  cp AppIcon.icns "${APP}.app/Contents/Resources/"
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "${APP}.app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>         <string>${APP}</string>
  <key>CFBundleIdentifier</key>         <string>${BUNDLE_ID}</string>
  <key>CFBundleName</key>               <string>${APP}</string>
  <key>CFBundleDisplayName</key>        <string>${APP}</string>
  <key>CFBundlePackageType</key>        <string>APPL</string>
  <key>CFBundleShortVersionString</key> <string>${VERSION}</string>
  <key>CFBundleVersion</key>            <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>     <string>${MIN_MACOS}</string>
  <key>LSUIElement</key>                <true/>
  <key>NSHighResolutionCapable</key>    <true/>
  <key>NSHumanReadableCopyright</key>   <string>Copyright $(date +%Y)</string>
  ${ICON_KEY}
</dict>
</plist>
PLIST

# Ad-hoc signature so macOS will launch it locally.
codesign --force --sign - "${APP}.app"
echo "Built ${APP}.app"

if [[ "${MODE}" == "build" ]]; then
  exit 0
fi

# Quit a running copy first; otherwise macOS keeps the old one running instead of this build.
pkill -x "${APP}" 2>/dev/null || true
sleep 0.5

if [[ "${MODE}" == "install" ]]; then
  rm -rf "/Applications/${APP}.app"
  cp -R "${APP}.app" /Applications/
  open "/Applications/${APP}.app"
  echo "Installed to /Applications and opened it"
else
  open "${APP}.app"
fi
