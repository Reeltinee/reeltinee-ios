#!/bin/sh
# Release archives of both apps (README.md, "App Store"), and the checks
# App Store Connect would otherwise fail an upload on, run on the archive
# itself (scripts/check-archive.py).
#
#   scripts/archive.sh --unsigned          # both apps, no signing (the check CI runs)
#   scripts/archive.sh                     # both apps, signed for the App Store
#   scripts/archive.sh ios|tv [--unsigned] # one of them
#
# Signed archives need the paid team and an App Store Connect API key, read
# from files and variables, never from the repository:
#   REELTINEE_TEAM_ID          the team's ID (Membership details)
#   ASC_KEY_PATH               the key's AuthKey_<id>.p8, on disk with mode 0600
#   ASC_KEY_ID, ASC_ISSUER_ID  the key's ID and its issuer ID
# Xcode signs automatically with cloud-managed certificates
# (-allowProvisioningUpdates), so no certificate or profile is kept anywhere.
#
# BUILD_NUMBER overrides the build number, which is otherwise the UTC time,
# YYMMDD.HHMM (scripts/build-number.sh): always rising, the same scheme for
# both apps, no history needed (CI checks out one commit), and each part
# short enough for the Google Cast SDK.
# Archives: build/archives/Reeltinee-<ios|tv>.xcarchive.
set -eu
cd "$(dirname "$0")/.."

which=all
signed=1
for arg in "$@"; do
    case $arg in
    --unsigned) signed=0 ;;
    ios|tv|all) which=$arg ;;
    *) echo "usage: $0 [ios|tv|all] [--unsigned]" >&2; exit 2 ;;
    esac
done

BUILD_NUMBER=${BUILD_NUMBER:-$(scripts/build-number.sh)}
OUT=build/archives

if [ $signed = 1 ]; then
    : "${REELTINEE_TEAM_ID:?the paid team's ID (README.md, "App Store")}"
    : "${ASC_KEY_PATH:?the App Store Connect API key's .p8 file}"
    : "${ASC_KEY_ID:?the API key's ID}"
    : "${ASC_ISSUER_ID:?the API key's issuer ID}"
    [ -f "$ASC_KEY_PATH" ] || { echo "no key file at ASC_KEY_PATH" >&2; exit 1; }
fi

xcodegen generate --quiet
mkdir -p "$OUT"

archive() { # scheme platform name
    path="$OUT/Reeltinee-$3.xcarchive"
    rm -rf "$path"
    echo "== archiving $1 ($2), build $BUILD_NUMBER"
    if [ $signed = 1 ]; then
        xcodebuild archive -project Reeltinee.xcodeproj -scheme "$1" -configuration Release \
            -destination "generic/platform=$2" -archivePath "$path" \
            -derivedDataPath "build/dd-archive-$3" \
            -allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" \
            -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
            DEVELOPMENT_TEAM="$REELTINEE_TEAM_ID" CODE_SIGN_STYLE=Automatic \
            CURRENT_PROJECT_VERSION="$BUILD_NUMBER" -quiet
    else
        xcodebuild archive -project Reeltinee.xcodeproj -scheme "$1" -configuration Release \
            -destination "generic/platform=$2" -archivePath "$path" \
            -derivedDataPath "build/dd-archive-$3" \
            CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
            CURRENT_PROJECT_VERSION="$BUILD_NUMBER" -quiet
    fi
    /usr/bin/python3 -I scripts/check-archive.py "$path" "$3" "$BUILD_NUMBER"
}

case $which in
all) archive Reeltinee iOS ios; archive "Reeltinee TV" tvOS tv ;;
ios) archive Reeltinee iOS ios ;;
tv) archive "Reeltinee TV" tvOS tv ;;
esac
echo "== archives in $OUT (build $BUILD_NUMBER)"
