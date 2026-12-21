#!/bin/bash
# Create an unsigned Release artifact only. Installable builds use Xcode signing.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/javaforum.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
out="$PWD/build/JavaForum-unsigned.ipa"

xcodebuild -version
xcodebuild -quiet -project JavaForum.xcodeproj -scheme JavaForum \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$work/DerivedData" CODE_SIGNING_ALLOWED=NO \
    JAVA_FORUM_BUNDLE_ID=org.example.JavaForum DEVELOPMENT_TEAM= build

app="$work/DerivedData/Build/Products/Release-iphoneos/JavaForum.app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = org.example.JavaForum
test -x "$app/JavaForum"
for resource in Assets.car Favorite.js ParseForum.js ReadPage.js ResourceLinks.js; do
    test -s "$app/$resource"
done
if codesign -d "$app" 2>/dev/null || [[ -n "$(find "$app" \( -iname '*.mobileprovision' -o -name _CodeSignature \
    -o -iname '*.p12' -o -iname '*.p8' -o -iname '*.pem' -o -iname '*.key' -o -iname '*.xcconfig' \
    -o -name '*.xctest' -o -name '*.log' -o -type l \) -print -quit)" ]]; then
    echo 'Refusing to publish a signed package or unexpected files.' >&2
    exit 1
fi

mkdir "$work/Payload"
mv "$app" "$work/Payload/"
(cd "$work" && /usr/bin/zip -q -X -r package.ipa Payload)
unzip -tq "$work/package.ipa"
mkdir -p build
mv "$work/package.ipa" "$out"
shasum -a 256 "$out"
