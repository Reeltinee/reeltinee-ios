#!/bin/sh
# Uploads the signed archives from scripts/archive.sh to App Store Connect,
# where they appear in TestFlight once processed (README.md, "App Store").
# Uploading isn't submitting: App Review only sees a build someone submits.
#
#   scripts/upload.sh            # both apps
#   scripts/upload.sh ios|tv
#
# Needs the same REELTINEE_TEAM_ID, ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID
# as a signed scripts/archive.sh. `xcodebuild -exportArchive` with
# destination "upload" signs for distribution and sends the build in one step.
set -eu
cd "$(dirname "$0")/.."

: "${REELTINEE_TEAM_ID:?the paid team's ID}"
: "${ASC_KEY_PATH:?the App Store Connect API key's .p8 file}"
: "${ASC_KEY_ID:?the API key's ID}"
: "${ASC_ISSUER_ID:?the API key's issuer ID}"
which=${1:-all}

options=$(mktemp "${TMPDIR:-/tmp}/export-options.XXXXXX")
trap 'rm -f "$options"' EXIT
cat >"$options" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>teamID</key>
	<string>$REELTINEE_TEAM_ID</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>testFlightInternalTestingOnly</key>
	<false/>
</dict>
</plist>
EOF

upload() { # name
    path="build/archives/Reeltinee-$1.xcarchive"
    [ -d "$path" ] || { echo "no $path: run scripts/archive.sh $1 first" >&2; return 1; }
    echo "== uploading $path"
    xcodebuild -exportArchive -archivePath "$path" -exportOptionsPlist "$options" \
        -exportPath "build/export-$1" -allowProvisioningUpdates \
        -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" \
        -authenticationKeyIssuerID "$ASC_ISSUER_ID" -quiet
}

case $which in
all) upload ios; upload tv ;;
ios|tv) upload "$which" ;;
*) echo "usage: $0 [ios|tv|all]" >&2; exit 2 ;;
esac
echo "== uploaded; builds show in App Store Connect → TestFlight after processing (minutes to an hour)"
