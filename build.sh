#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app=".build/Daylist.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Daylist.iconset .build/Modules
swiftc -module-cache-path .build/Modules Sources/Tasks.swift Tests/TaskBookTests.swift -o .build/test
.build/test
if [[ ! -e "$app/Contents/Resources/Daylist.icns" || Tools/Icon.swift -nt "$app/Contents/Resources/Daylist.icns" ]]; then
    swiftc -module-cache-path .build/Modules -parse-as-library Tools/Icon.swift -o .build/icons
    .build/icons
    iconutil -c icns .build/Daylist.iconset -o "$app/Contents/Resources/Daylist.icns"
fi
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
swiftc -module-cache-path .build/Modules -whole-module-optimization -O Sources/*.swift -o "$app/Contents/MacOS/Daylist"
codesign --force --sign - --identifier local.jiamac.Daylist "$app"
codesign --verify --strict --verbose=2 "$app"
