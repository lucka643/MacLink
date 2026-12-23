#!/bin/bash
# Prepare a signed release using the original publisher's Sparkle key in Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
./script/build_and_run.sh --package
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
identifier=$(plutil -extract CFBundleIdentifier raw Info.plist)
tools=.build/artifacts/maclink/Sparkle/bin
[[ "$("$tools/generate_keys" --account "$identifier" -p)" == "$(plutil -extract SUPublicEDKey raw Info.plist)" ]]
dmg=MacLink-$version.dmg
"${DMGBUILD:-dmgbuild}" -s script/dmg.py MacLink "dist/$dmg"
hdiutil verify "dist/$dmg"
attrs=$("$tools/sign_update" --account "$identifier" "dist/$dmg")
cat >dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MacLink</title>
    <sparkle:bundleIdentifier>$identifier</sparkle:bundleIdentifier>
    <item>
      <title>MacLink $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/lucka643/MacLink/releases/download/v$version/$dmg" $attrs type="application/octet-stream" />
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" --account "$identifier" dist/appcast.xml
"$tools/sign_update" --account "$identifier" --verify dist/appcast.xml
