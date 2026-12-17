#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

NAME="Sound Control"
APP="build/$NAME.app"
DRIVER="build/SoundControl.driver"
ICNS=Resources/AppIcon.icns
TARGET=macos14.4

if [[ "${1:-}" == "--icon" || ! -f "$ICNS" ]]; then
  echo "→ иконка"
  tmp=$(mktemp -d)
  swiftc -O Tools/MakeIcon.swift -o "$tmp/makeicon"
  "$tmp/makeicon" "$tmp/icon.png"
  set="$tmp/AppIcon.iconset"; mkdir "$set"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$tmp/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$tmp/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$ICNS"
  rm -rf "$tmp"
fi

rm -rf "$APP" "$DRIVER"

echo "→ драйвер SoundControl.driver"
mkdir -p "$DRIVER/Contents/MacOS"
clang -Wall -Wextra -Wno-unused-parameter -O2 -bundle -arch arm64 -arch x86_64 -mmacosx-version-min=14.4 \
  -framework CoreFoundation -framework CoreAudio \
  Driver/SoundControlDriver.c -o "$DRIVER/Contents/MacOS/SoundControl"
cp Driver/Info.plist "$DRIVER/Contents/"
codesign --force --sign - "$DRIVER"

echo "→ приложение"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library App/*.swift \
    -framework SwiftUI -framework AppKit -framework CoreAudio -framework AudioToolbox -framework ServiceManagement \
    -target $arch-apple-$TARGET -o "build/SoundControl-$arch"
done
lipo -create build/SoundControl-arm64 build/SoundControl-x86_64 -output "$APP/Contents/MacOS/SoundControl"
rm build/SoundControl-arm64 build/SoundControl-x86_64
cp Resources/Info.plist "$APP/Contents/"
cp "$ICNS" "$APP/Contents/Resources/"
cp -R "$DRIVER" "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

echo "Готово: $APP"

if [[ "${1:-}" == "--dmg" ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
  DMG="build/SoundControl-$VERSION.dmg"
  echo "→ образ $DMG"
  tmp=$(mktemp -d)
  stage="$tmp/stage"
  mkdir -p "$stage/.background"
  cp -R "$APP" "$stage/"
  ln -s /Applications "$stage/Applications"
  swiftc -O Tools/MakeDMGBackground.swift -o "$tmp/makebg"
  "$tmp/makebg" "$tmp"
  tiffutil -cathidpicheck "$tmp/bg.png" "$tmp/bg@2x.png" -out "$stage/.background/bg.tiff" >/dev/null 2>&1
  hdiutil detach "/Volumes/$NAME" -quiet 2>/dev/null || true
  hdiutil create -quiet -srcfolder "$stage" -volname "$NAME" -fs HFS+ -format UDRW -ov "$tmp/rw.dmg"
  hdiutil attach -quiet -readwrite -noverify -noautoopen "$tmp/rw.dmg"
  osascript <<EOF || echo "  (не удалось оформить окно, образ будет без фона)"
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set sidebar width of container window to 0
    set bounds of container window to {200, 120, 800, 580}
    set opts to icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:bg.tiff"
    set extension hidden of item "$NAME.app" to true
    set position of item "$NAME.app" of container window to {160, 170}
    set position of item "Applications" of container window to {440, 170}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
  cp "$ICNS" "/Volumes/$NAME/.VolumeIcon.icns"
  SetFile -a C "/Volumes/$NAME"
  sync
  hdiutil detach -quiet "/Volumes/$NAME"
  rm -f "$DMG"
  hdiutil convert -quiet "$tmp/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
  rm -rf "$tmp"
  echo "Готово: $DMG"
fi

if [[ "${1:-}" == "--install" ]]; then
  pkill -x SoundControl 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" /Applications/
  echo "Установлено: /Applications/$NAME.app"
  open "/Applications/$NAME.app"
fi
