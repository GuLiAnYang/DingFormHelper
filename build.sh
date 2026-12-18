#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app="$PWD/build/填报助手.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.dingformhelper.community</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>FormHelper</string>
<key>CFBundleName</key><string>填报助手</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
icons="$PWD/build/AppIcon.iconset"
mkdir -p "$icons"
for n in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        size=$((n*scale))
        sips -z "$size" "$size" assets/AppIcon.png --out "$icons/icon_${n}x${n}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
swiftc main.swift ax.swift storage.swift -o "$app/Contents/MacOS/FormHelper"
codesign --force --sign - "$app"
"$app/Contents/MacOS/FormHelper" --test
