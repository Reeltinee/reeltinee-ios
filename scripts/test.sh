#!/bin/sh
# Builds both apps and runs their tests on the simulators: the unit tests
# (client, retry rules, guide maths) and the XCUITest flows, all against the
# app's canned server, so no Reeltinee server, account or signing is needed.
#
#   scripts/test.sh            # iPhone, then Apple TV
#   scripts/test.sh ios        # one of them
#   scripts/test.sh tv
#   scripts/test.sh ipad       # the iPhone scheme on an iPad simulator
#
# IOS_DEST, TV_DEST and IPAD_DEST pick other simulators (IPAD_DEST defaults
# to the first available iPad Pro 13-inch, else any iPad Pro, else any
# iPad); results (.xcresult bundles) go to $RESULTS (build/results).
set -eu
cd "$(dirname "$0")/.."

IOS_DEST=${IOS_DEST:-platform=iOS Simulator,name=iPhone 18 Pro}
TV_DEST=${TV_DEST:-platform=tvOS Simulator,name=Apple TV 4K (4th generation)}
RESULTS=${RESULTS:-build/results}

# An available iPad simulator's name, by preference.
ipad_dest() {
    devices=$(xcrun simctl list devices available | sed -n 's/^ *\(iPad.*\) ([0-9A-F-]\{36\}) (.*) *$/\1/p')
    name=$(printf '%s\n' "$devices" | grep -m1 'iPad Pro 13' ||
           printf '%s\n' "$devices" | grep -m1 'iPad Pro' ||
           printf '%s\n' "$devices" | grep -m1 'iPad') || {
        echo "no iPad simulator available (xcrun simctl list devices available)" >&2
        return 1
    }
    echo "platform=iOS Simulator,name=$name"
}
which=${1:-all}

xcodegen generate --quiet
mkdir -p "$RESULTS"

status=0
# One simulator at a time, one test runner in it: simulators running side by
# side starve a small Mac. Before a lane, every other booted simulator is shut
# down, and the lane's own is left booted; the CI Mac shuts idle simulators down
# itself a couple of minutes after a job. Tests don't run in parallel clones.

# Shuts down the booted simulators other than `name`, then boots `name`
# if it isn't already and waits for it. A cold boot at background priority
# keeps SpringBoard busy for a while after bootstatus returns ("Application
# failed preflight checks" when the test runner launches): it gets a minute
# to settle. Best effort: xcodebuild boots the simulator anyway.
boot_simulator() { # destination
    name=$(printf '%s' "$1" | sed -n 's/.*name=\([^,]*\).*/\1/p')
    [ -n "$name" ] || return 0
    xcrun simctl list devices booted |
        sed -n 's/^ *\(.*\) (\([0-9A-F-]\{36\}\)) (Booted) *$/\2 \1/p' |
        while read -r udid device; do
            if [ "$device" != "$name" ]; then
                echo "== shutting down $device"
                xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
            fi
        done
    if xcrun simctl list devices booted | grep -qF "$name ("; then
        echo "== $name already booted"
        return 0
    fi
    echo "== booting $name"
    xcrun simctl bootstatus "$name" -b >/dev/null 2>&1 || echo "== $name: bootstatus failed; xcodebuild boots it"
    sleep 60
}

run() { # scheme destination name
    echo "== $1 on $2"
    boot_simulator "$2"
    log="$RESULTS/$3.log"
    ok=0
    for attempt in 1 2; do
        rm -rf "$RESULTS/$3.xcresult"
        # Simulator builds need no signing identity; none is used.
        if xcodebuild test -project Reeltinee.xcodeproj -scheme "$1" -destination "$2" \
            -derivedDataPath "build/dd-$3" -resultBundlePath "$RESULTS/$3.xcresult" \
            -parallel-testing-enabled NO -parallel-testing-worker-count 1 \
            -maximum-concurrent-test-simulator-destinations 1 \
            CODE_SIGNING_ALLOWED=NO -quiet >"$log" 2>&1; then
            ok=1
        fi
        cat "$log"
        [ $ok = 1 ] && break
        # Only the simulator refusing the runner is worth a second go.
        if [ $attempt = 1 ] && grep -q "failed preflight checks" "$log"; then
            echo "== $1: the simulator was busy and refused the test runner; once more"
            sleep 60
            continue
        fi
        break
    done
    if [ $ok = 0 ]; then
        # -quiet leaves out why a test failed: the result bundle has it.
        xcrun xcresulttool get test-results summary --path "$RESULTS/$3.xcresult" --compact 2>/dev/null |
            grep -o '"failureText":"[^"]*"\|"testName":"[^"]*"' || true
        echo "== $1: FAILED (see $RESULTS/$3.xcresult)"
        status=1
    fi
}

case $which in
all) run Reeltinee "$IOS_DEST" ios; run "Reeltinee TV" "$TV_DEST" tv ;;
ipad)
    dest=${IPAD_DEST:-$(ipad_dest || true)}
    [ -n "$dest" ] || { echo "== iPad: FAILED (no iPad simulator; set IPAD_DEST)"; exit 1; }
    run Reeltinee "$dest" ipad ;;
ios) run Reeltinee "$IOS_DEST" ios ;;
tv) run "Reeltinee TV" "$TV_DEST" tv ;;
*) echo "usage: $0 [all|ios|tv|ipad]" >&2; exit 2 ;;
esac
exit $status
