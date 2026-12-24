#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
src=$PWD
mkdir -p build
cd build
dest="$PWD/Runnel.app"
if [[ -d "$dest" ]]; then mv "$dest" "$(mktemp -d ./previous.XXXXXX)/"; fi
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources" vpn.iconset
swift "$src/Icon.swift"
for n in 16 32 128 256 512;do
 sips -z "$n" "$n" icon.png --out "vpn.iconset/icon_${n}x${n}.png" >/dev/null
 sips -z $((2*n)) $((2*n)) icon.png --out "vpn.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns vpn.iconset -o "$dest/Contents/Resources/vpn.icns"
cat > "$dest/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Runnel</string>
<key>CFBundleExecutable</key><string>Runnel</string>
<key>CFBundleIdentifier</key><string>org.cloudtunnel.yc</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>vpn</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string></array>
</dict></plist>
PLIST
export MACOSX_DEPLOYMENT_TARGET=14.0
flags=(-O -parse-as-library -file-prefix-map "$src"=.)
identity=${SIGN_IDENTITY:--}
sign=(--force --sign "$identity")
if [[ "$identity" != - ]]; then
  sign+=(--timestamp --options runtime)
  version=2.11.1
  archive="Sparkle-$version.tar.xz"
  if [[ ! -f "$archive" ]]; then
    curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/$version/$archive" -o "$archive.part"
    mv "$archive.part" "$archive"
  fi
  echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $archive" | shasum -a 256 -c -
  mkdir -p sparkle "$dest/Contents/Frameworks"
  tar xf "$archive" -C sparkle
  ditto sparkle/Sparkle.framework "$dest/Contents/Frameworks/Sparkle.framework"
  cp sparkle/LICENSE "$dest/Contents/Resources/Sparkle-LICENSE.txt"
  framework="$dest/Contents/Frameworks/Sparkle.framework/Versions/B"
  for item in "$framework"/XPCServices/*.xpc "$framework"/Autoupdate "$framework"/Updater.app "$dest/Contents/Frameworks/Sparkle.framework"; do
    codesign "${sign[@]}" "$item"
  done
  plist="$dest/Contents/Info.plist"
  plutil -insert SUFeedURL -string 'https://github.com/vlaloban/Runnel/releases/latest/download/appcast.xml' "$plist"
  plutil -insert SUPublicEDKey -string '4r1GVuOeWGfUYBxkREVu+SLtVQFHY3Y7KF8gB+ItMV8=' "$plist"
  plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
  flags+=(-D RELEASE_UPDATES -F sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
  for arch in arm64 x86_64; do
    swiftc "${flags[@]}" -target "$arch-apple-macos14.0" "$src"/Sources/*.swift -o "Runnel-$arch"
  done
  lipo -create Runnel-arm64 Runnel-x86_64 -output "$dest/Contents/MacOS/Runnel"
else
  swiftc "${flags[@]}" "$src"/Sources/*.swift -o "$dest/Contents/MacOS/Runnel"
fi
xattr -cr "$dest"
codesign "${sign[@]}" "$dest"
codesign --verify --deep --strict "$dest"
