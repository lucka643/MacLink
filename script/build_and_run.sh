#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/MacLink.app"
if [[ ${1:-} != --package ]]; then
  pkill -f "^$app/Contents/MacOS/MacLink( |$)" || true
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
swift build -c release --product MacLink
mkdir -p "$app/Contents/"{MacOS,Resources,Frameworks}
cp .build/release/MacLink "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
ditto .build/release/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
cp .build/artifacts/maclink/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
./script/bench.sh "$app/Contents"
swift script/icon.swift
iconutil -c icns .build/MacLink.iconset -o "$app/Contents/Resources/AppIcon.icns"
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
launch(){ open -n "$app" --args ${MACLINK_ARGS:-}; }
case "${1:-run}" in
  --package) ;;
  --debug) lldb -- "$app/Contents/MacOS/MacLink" ;;
  --verify) launch; sleep 2; pgrep -x MacLink ;;
  --logs|--telemetry) launch; /usr/bin/log stream --info --predicate 'process == "MacLink"' ;;
  run) launch ;;
  *) exit 2 ;;
esac
