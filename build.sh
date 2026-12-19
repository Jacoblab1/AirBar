#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/AirBar.app"
mkdir -p .build/modules .build/AirBar.iconset "$app/Contents/MacOS" "$app/Contents/Resources"
flags=(-module-cache-path .build/modules -target "$(uname -m)-apple-macos14.0")
swiftc "${flags[@]}" Sources/Quality.swift Sources/Stations.swift Sources/Service.swift Tests/Checks.swift -o .build/check
.build/check
swiftc "${flags[@]}" Tools/Icon.swift -o .build/icon
.build/icon Resources/Aurora.png .build/AirBar.iconset
iconutil -c icns .build/AirBar.iconset -o "$app/Contents/Resources/AirBar.icns"
cp Resources/Info.plist "$app/Contents/"
swiftc "${flags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/AirBar"
codesign --force --sign - --identifier local.airbar.MenuBar "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
