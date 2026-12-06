#!/bin/sh
# Rebuilds the app icon from make_icon.swift. It writes icon/AppIcon.icon, an Icon Composer document with a light and a
# dark version; actool compiles that into Resources/Assets.car, which build.sh copies into the app, plus a small
# Resources/AppIcon.icns for older readers. Also writes 1024-pixel pictures of both versions
# (Resources/AppIcon-1024.png and AppIcon-1024-dark.png) for the website. Needs Xcode 26 or later, not just the
# command line tools.
set -eu
cd "$(dirname "$0")"
if [ -d /Applications/Xcode.app/Contents/Developer ]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
developer=${DEVELOPER_DIR:-$(xcode-select -p)}
ictool="$developer/../Applications/Icon Composer.app/Contents/Executables/ictool"
# actool passes the work to a helper that may already be running from another folder, so give it full paths.
here=$(pwd -P)
xcrun swift make_icon.swift "$here/AppIcon.icon"
tmp=$(mktemp -d)
xcrun actool "$here/AppIcon.icon" --compile "$tmp" --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$tmp/partial.plist" >"$tmp/actool.log" || { cat "$tmp/actool.log"; exit 1; }
if [ ! -f "$tmp/Assets.car" ]; then cat "$tmp/actool.log"; exit 1; fi
cp "$tmp/Assets.car" "$tmp/AppIcon.icns" "$here/../Resources/"
for version in Default Dark; do
  case $version in Default) file=AppIcon-1024.png ;; Dark) file=AppIcon-1024-dark.png ;; esac
  "$ictool" "$here/AppIcon.icon" --export-image --output-file "$here/../Resources/$file" --platform macOS \
    --rendition $version --width 1024 --height 1024 --scale 1 >/dev/null
done
rm -rf "$tmp"
echo "Wrote icon/AppIcon.icon, Resources/Assets.car, AppIcon.icns, AppIcon-1024.png and AppIcon-1024-dark.png"
