#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
: "${SIGN_IDENTITY:?Set a Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set a notarytool profile}"
export SIGN_IDENTITY
./test.sh
./build.sh
cd build
app=Runnel.app
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
number=$(plutil -extract CFBundleVersion raw "$plist")
work=$(mktemp -d ./release.XXXXXX)
ditto -c -k --keepParent "$app" "$work/submission.zip"
xcrun notarytool submit "$work/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$work/Runnel.zip"
signature=$(sparkle/bin/sign_update --account Runnel "$work/Runnel.zip")
cd "$work"
shasum -a 256 Runnel.zip > SHA256SUMS
cat >appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Runnel</title>
    <item>
      <title>Runnel $version</title>
      <sparkle:version>$number</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/vlaloban/Runnel/releases/download/v$version/Runnel.zip" type="application/octet-stream" $signature />
    </item>
  </channel>
</rss>
XML
xmllint --noout appcast.xml
echo "Ready for v$version in $PWD"
