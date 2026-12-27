#!/bin/bash
# Signs PurrKeep Helper with your Developer ID and has Apple notarize it, so it opens without a warning.
# Usage: mac/notarize.sh "<path to PurrKeep Helper.app>"
#
# Once per Mac, first:
#   1. Xcode > Settings > Accounts > your team > Manage Certificates > + > Developer ID Application
#   2. xcrun notarytool store-credentials purrkeep   (asks for your Apple ID, team ID and an app-specific password)
set -euo pipefail
app=${1:?path to PurrKeep Helper.app}
zip="$(dirname "$app")/PurrKeep-Helper.zip"

identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
[ -n "$identity" ] || { echo "No Developer ID Application certificate found. See step 1 at the top of this script."; exit 1; }
echo "Signing as $identity"
codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/MacOS/purrkeep-helper"
codesign --force --options runtime --timestamp --sign "$identity" "$app"

upload=$(mktemp -d)
trap 'rm -rf "$upload"' EXIT
ditto -c -k --keepParent "$app" "$upload/app.zip"
xcrun notarytool submit "$upload/app.zip" --keychain-profile purrkeep --wait
xcrun stapler staple "$app" # fails if Apple turned it down
spctl --assess --type execute --verbose "$app"

rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
echo "Ready to share: $zip"
