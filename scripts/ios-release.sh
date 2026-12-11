#!/usr/bin/env bash
# Build AACFree for iPhone and iPad on this Mac, sign it and upload it to App Store Connect
# (it then appears in TestFlight).
#
#   npm run ios:release                 version from package.json
#   npm run ios:release -- 1.0.1        a specific App Store version
#   UPLOAD=0 npm run ios:release        build and sign only: the .ipa lands in build/ios/export
#
# The Apple Team ID is asked once and remembered in .ios-team (git-ignored), or set APPLE_TEAM_ID.
# Uploading needs App Store Connect access. Either sign in under Xcode → Settings → Accounts, or
# (more reliable for unattended uploads) use an App Store Connect API key: put AuthKey_<KEY_ID>.p8 in
# the project's .keys/ folder or ~/.appstoreconnect/private_keys/, and write the two IDs to .ios-asc
# (both git-ignored):
#   ASC_KEY_ID=ABC123DEFG
#   ASC_ISSUER_ID=69a6de7e-....
# ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH can also be set in the environment.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname)" != Darwin ]]; then echo "Run this on a Mac with Xcode installed."; exit 1; fi
if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Xcode isn't set up. Install Xcode from the App Store, open it once, then run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
XCODE=$(xcodebuild -version | sed -n 's/^Xcode \([0-9]*\).*/\1/p')
if (( XCODE < 26 )); then echo "Xcode $XCODE is too old: the App Store needs Xcode 26 or newer."; exit 1; fi

TEAM=${APPLE_TEAM_ID:-}
if [[ -z "$TEAM" && -f .ios-team ]]; then TEAM=$(<.ios-team); fi
if [[ -z "$TEAM" ]]; then
  read -rp "Apple Team ID (developer.apple.com → Account → Membership details, 10 characters): " TEAM
  echo "$TEAM" > .ios-team
fi

VERSION=${1:-$(node -p "require('./package.json').version")}
CODE=$(node -p "const [a,b,c]=require('./package.json').version.split('.').map(Number); a*10000+b*100+c")
# Every upload needs a new, higher build number: version code + date + time (e.g. 800.26345.1530).
BUILD="$CODE.$(date +%y%j).$(date +%H%M)"
echo "AACFree $VERSION (build $BUILD), team $TEAM, Xcode $XCODE"

echo "→ Building the app…"
[[ -d node_modules ]] || npm ci
npm run build
npx cap sync ios

if [[ -f .ios-asc ]]; then
  ASC_KEY_ID=${ASC_KEY_ID:-$(sed -n 's/^ASC_KEY_ID=//p' .ios-asc)}
  ASC_ISSUER_ID=${ASC_ISSUER_ID:-$(sed -n 's/^ASC_ISSUER_ID=//p' .ios-asc)}
fi
if [[ -n "${ASC_KEY_ID:-}" && -z "${ASC_KEY_PATH:-}" ]]; then
  # The project's own .keys folder (git-ignored) is checked first: a sandboxed agent can read it.
  ASC_KEY_PATH="$PWD/.keys/AuthKey_${ASC_KEY_ID}.p8"
  [[ -f "$ASC_KEY_PATH" ]] || ASC_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
fi
AUTH=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${ASC_KEY_PATH:-}" ]]; then
  if [[ ! -f "$ASC_KEY_PATH" ]]; then echo "API key file not found: $ASC_KEY_PATH"; exit 1; fi
  [[ "$ASC_KEY_PATH" = /* ]] || ASC_KEY_PATH="$PWD/$ASC_KEY_PATH"   # xcodebuild needs an absolute path
  AUTH+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  echo "Using App Store Connect API key $ASC_KEY_ID"
fi

OUT=build/ios
rm -rf "$OUT" && mkdir -p "$OUT"
echo "→ Archiving (a few minutes)…"
# Archive unsigned and sign at export for App Store distribution: no development profile needed.
xcodebuild -project ios/App/App.xcodeproj -scheme App -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/AACFree.xcarchive" archive \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" -quiet

DEST=upload
[[ "${UPLOAD:-1}" == 0 ]] && DEST=export
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$DEST</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST

echo "→ Signing$([[ $DEST == upload ]] && echo ' and uploading to App Store Connect')…"
xcodebuild -exportArchive -archivePath "$OUT/AACFree.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" "${AUTH[@]}"

if [[ $DEST == upload ]]; then
  echo "✓ Uploaded AACFree $VERSION ($BUILD). It appears in App Store Connect → TestFlight after processing (10–30 minutes)."
else
  echo "✓ Signed app: $OUT/export/App.ipa"
fi
