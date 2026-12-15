#!/bin/bash
# Create a private, notarized direct download using Xcode's signed-in team.
# Usage: tools/release-mac.sh /absolute/path/to/new-release-directory
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
out="${1:?Supply a new absolute output directory outside the repo}"
[[ "$out" == /* && ! -e "$out" && "$out/" != "$PWD/"* ]] || exit 2
mkdir -p "$out"
archive="$out/Otoni.xcarchive"
xcodebuild -project Otoni.xcodeproj -scheme OtoniMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$archive" -allowProvisioningUpdates archive
# Use the team that signed this archive for both notarization and verification.
team="$(plutil -extract ApplicationProperties.Team raw -o - "$archive/Info.plist")"
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || exit 1
cat > "$out/options.plist" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>destination</key><string>upload</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string></string>
</dict></plist>
XML
plutil -replace teamID -string "$team" "$out/options.plist"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/options.plist" \
  -exportPath "$out/submission" -allowProvisioningUpdates
# Apple's upload and ticket availability are separate. Never distribute the archive itself.
for attempt in {1..30}; do
  if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$out/verified-$attempt" -allowProvisioningUpdates; then
    app="$out/verified-$attempt/Otoni.app"
    break
  fi
  sleep 20
done
test -d "${app:?No notarization ticket yet. Check the archive in Xcode Organizer.}"
codesign --verify --strict --deep "$app"
signature="$(codesign -dvv "$app" 2>&1)"
grep -q '^Authority=Developer ID Application: ' <<< "$signature"
grep -Fxq "TeamIdentifier=$team" <<< "$signature"
xcrun stapler validate "$app"
syspolicy_check distribution "$app"
ditto -c -k --keepParent --sequesterRsrc "$app" "$out/check.zip"
ditto -x -k "$out/check.zip" "$out/check"
codesign --verify --strict --deep "$out/check/Otoni.app"
xcrun stapler validate "$out/check/Otoni.app"
spctl -a -vv -t exec "$out/check/Otoni.app"
mv "$out/check.zip" "$out/Otoni-Mac.zip"
shasum -a 256 "$out/Otoni-Mac.zip"
