#!/bin/sh
# The App Store screenshots, on the simulators: each lane runs its UI tests'
# testStoreScreenshots against the drawn catalog of Shared/StoreFixture.swift
# (every title, poster and logo made up, so nobody else's artwork shows), then
# turns the captures into the sizes App Store Connect takes, as JPEG (no alpha),
# under fastlane/screenshots/ for `fastlane metadata` (README.md, "App Store").
#
#   scripts/store-screenshots.sh            # iphone, ipad, tv
#   scripts/store-screenshots.sh iphone     # one lane
#
# iphone: the 6.9" set (1320x2868) from the largest iPhone simulator, and the
#         6.5" set (1284x2778) scaled from it; ipad: 13" (2064x2752);
#         tv: 1920x1080. IPHONE_SIM, IPAD_SIM and TV_SIM name other simulators.
# Results: $RESULTS/store-<lane>.xcresult (build/results); the JPEGs in
# fastlane/screenshots/{ios,tvos}/en-US/.
# With REELTINEE_DEMO_URL and REELTINEE_DEMO_PASSWORD (and REELTINEE_DEMO_USER,
# default "screenshots") the captures come from that demo server instead.
# The password goes only to the test runner; the published sets are the JPEGs.
set -eu
cd "$(dirname "$0")/.."

RESULTS=${RESULTS:-build/results}
OUT=fastlane/screenshots
which=${1:-all}

# The first available simulator whose name matches one of the patterns, in order.
pick() { # pattern...
    devices=$(xcrun simctl list devices available | sed -n 's/^ *\(.*\) ([0-9A-F-]\{36\}) (.*) *$/\1/p')
    for pattern in "$@"; do
        name=$(printf '%s\n' "$devices" | grep -m1 -E "$pattern" || true)
        [ -n "$name" ] && { echo "$name"; return 0; }
    done
    return 1
}

# Boots `name` alone (one simulator at a time on the CI Mac),
# with a clean status bar: 9:41, full battery and signal.
boot() { # name
    xcrun simctl list devices booted | sed -n 's/^ *\(.*\) (\([0-9A-F-]\{36\}\)) (Booted) *$/\2 \1/p' |
        while read -r udid device; do
            [ "$device" = "$1" ] || xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        done
    if ! xcrun simctl list devices booted | grep -qF "$1 ("; then
        xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
        sleep 60
    fi
    # iPad: Full Screen Apps, so no window-resize grip and no windowed-mode
    # app name in the shots (verified with Xcode
    # 27.2 and an iPad Pro 13-inch). The setting stays on the device; it
    # takes a reboot, so it is set once and the device restarted.
    case "$1" in *iPad*)
        if [ "$(xcrun simctl spawn "$1" defaults read com.apple.springboard SBMedusaMultitaskingEnabled 2>/dev/null)" != 0 ]; then
            echo "== $1: Full Screen Apps on"
            xcrun simctl spawn "$1" defaults write com.apple.springboard SBMedusaMultitaskingEnabled -bool NO
            xcrun simctl shutdown "$1" >/dev/null 2>&1 || true
            xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
            sleep 30
        fi ;;
    esac
    xcrun simctl status_bar booted override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 >/dev/null 2>&1 || true
}

# Runs one scheme's testStoreScreenshots and exports its store-* captures to $3.
capture() { # scheme test-id simulator dir lane
    echo "== $5: $3"
    boot "$3"
    rm -rf "$RESULTS/store-$5.xcresult" "$4"
    mkdir -p "$RESULTS" "$4"
    # TEST_RUNNER_ hands REELTINEE_STORE_SHOTS to the test runner, which
    # otherwise skips the test, and the demo server's account when this run
    # has it (REELTINEE_DEMO_URL and REELTINEE_DEMO_PASSWORD: real, openly
    # licensed titles instead of the drawn catalog; Tests/UITestsShared).
    TEST_RUNNER_REELTINEE_STORE_SHOTS=1 \
    TEST_RUNNER_REELTINEE_DEMO_URL="${REELTINEE_DEMO_URL:-}" \
    TEST_RUNNER_REELTINEE_DEMO_USER="${REELTINEE_DEMO_USER:-}" \
    TEST_RUNNER_REELTINEE_DEMO_PASSWORD="${REELTINEE_DEMO_PASSWORD:-}" \
    xcodebuild test -project Reeltinee.xcodeproj -scheme "$1" \
        -destination "platform=$( [ "$5" = tv ] && echo tvOS || echo iOS ) Simulator,name=$3" \
        -only-testing:"$2" -derivedDataPath "build/dd-store-$5" -resultBundlePath "$RESULTS/store-$5.xcresult" \
        -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO -quiet >"$RESULTS/store-$5.log" 2>&1 ||
        { cat "$RESULTS/store-$5.log"; echo "== $5: the capture test failed (see $RESULTS/store-$5.xcresult)"
          # The log says only "TEST FAILED": print why, which the job log otherwise never shows.
          xcrun xcresulttool get test-results summary --path "$RESULTS/store-$5.xcresult" --format json 2>/dev/null |
              /usr/bin/python3 -I -c 'import json, sys
for f in json.load(sys.stdin).get("testFailures", []):
    print("== " + f.get("testName", "?") + ": " + f.get("failureText", "?"))' || true
          return 1; }
    work=$(mktemp -d "${TMPDIR:-/tmp}/store.XXXXXX")
    xcrun xcresulttool export attachments --path "$RESULTS/store-$5.xcresult" --output-path "$work" >/dev/null
    /usr/bin/python3 -I - "$work" "$4" <<'PY'
import json, os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
for test in json.load(open(os.path.join(src, "manifest.json"))):
    for a in test.get("attachments", []):
        human = os.path.basename(a.get("suggestedHumanReadableName") or "")
        if human.startswith("store-") and a["exportedFileName"].lower().endswith(".png"):
            # "store-01-home_0_<uuid>.png" -> "store-01-home.png"
            shutil.copyfile(os.path.join(src, a["exportedFileName"]), os.path.join(dst, human.split("_")[0] + ".png"))
PY
    rm -rf "$work"
    count=$(ls "$4" | wc -l | tr -d ' ')
    [ "$count" -gt 0 ] || { echo "== $5: no store-* captures in the bundle"; return 1; }
    echo "== $5: $count captures"
}

# Scales `src` to `width` and crops it to `height` from the middle (at most a
# few pixels when the aspect ratios differ), then writes JPEG, which has no alpha.
fit() { # src dst width height
    tmp="$2.tmp.png"
    sips --resampleWidth "$3" "$1" --out "$tmp" >/dev/null
    h=$(sips -g pixelHeight "$tmp" | awk '/pixelHeight/ {print $2}')
    if [ "$h" -lt "$4" ]; then
        sips --resampleHeight "$4" "$1" --out "$tmp" >/dev/null
    fi
    sips --cropToHeightWidth "$4" "$3" "$tmp" --out "$tmp" >/dev/null
    sips -s format jpeg -s formatOptions 92 "$tmp" --out "$2" >/dev/null
    rm -f "$tmp"
    size=$(sips -g pixelWidth -g pixelHeight "$2" | awk '/pixel/ {printf "%s ", $2}')
    [ "$size" = "$3 $4 " ] || { echo "== $2 came out $size, not $3x$4" >&2; return 1; }
}

# One set: every capture in `dir`, fitted, as <prefix>-<name>.jpg in `out`.
set_of() { # dir out prefix width height
    mkdir -p "$2"
    rm -f "$2/$3"-*.jpg
    for f in "$1"/store-*.png; do
        name=$(basename "$f" .png)
        fit "$f" "$2/$3-${name#store-}.jpg" "$4" "$5"
    done
    echo "== $3: $(ls "$2/$3"-*.jpg | wc -l | tr -d ' ') screenshots at $4x$5 in $2"
}

xcodegen generate --quiet
status=0
lane() {
    case $1 in
    iphone)
        sim=${IPHONE_SIM:-$(pick 'iPhone [0-9]+ Pro Max' 'iPhone [0-9]+ Plus' 'iPhone Air')} ||
            { echo "== iphone: no large iPhone simulator"; return 1; }
        capture Reeltinee ReeltineeUITests/ReeltineeUITests/testStoreScreenshots "$sim" build/store/iphone iphone &&
            set_of build/store/iphone "$OUT/ios/en-US" iphone69 1320 2868 &&
            set_of build/store/iphone "$OUT/ios/en-US" iphone65 1284 2778 ;;
    ipad)
        sim=${IPAD_SIM:-$(pick 'iPad Pro 13' 'iPad Air 13')} || { echo "== ipad: no 13-inch iPad simulator"; return 1; }
        capture Reeltinee ReeltineeUITests/ReeltineeUITests/testStoreScreenshots "$sim" build/store/ipad ipad &&
            set_of build/store/ipad "$OUT/ios/en-US" ipad13 2064 2752 ;;
    tv)
        sim=${TV_SIM:-$(pick 'Apple TV 4K \(3rd generation\)' 'Apple TV 4K' 'Apple TV')} ||
            { echo "== tv: no Apple TV simulator"; return 1; }
        capture "Reeltinee TV" ReeltineeTVUITests/ReeltineeTVUITests/testStoreScreenshots "$sim" build/store/tv tv &&
            set_of build/store/tv "$OUT/tvos/en-US" appletv 1920 1080 ;;
    *) echo "usage: $0 [all|iphone|ipad|tv]" >&2; exit 2 ;;
    esac
}
case $which in
all) for l in iphone ipad tv; do lane $l || status=1; done ;;
*) lane "$which" || status=1 ;;
esac
exit $status
