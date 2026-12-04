"""Checks a Reeltinee .xcarchive for what App Store Connect rejects or asks
about at upload, before there is an account to upload to (scripts/archive.sh).

    python3 -I scripts/check-archive.py build/archives/Reeltinee-ios.xcarchive ios 261128.1530

Exits 1 with every failure listed. Checks:
- the bundle ID, version and build number, and that the build number is
  one to three period-separated integers;
- the display name, the minimum OS, ITSAppUsesNonExemptEncryption = NO, and
  the usage strings the app's features need;
- the iPhone app's device families (iPhone and iPad), its 1024 px store icon
  in the compiled catalog, and the tvOS app's layered icon and Top Shelf;
- a privacy manifest in the app, and in each embedded framework that has one;
- every embedded framework's architectures are device-only (no simulator
  slice left), and nothing of the UI tests' canned server is in the
  release binary.
"""

import os
import plistlib
import re
import subprocess
import sys

EXPECT = {
    "ios": {"bundle": "io.github.reeltinee.app", "app": "Reeltinee.app", "binary": "Reeltinee", "min": "18.0"},
    "tv": {"bundle": "io.github.reeltinee.app", "app": "ReeltineeTV.app", "binary": "ReeltineeTV", "min": "18.0"},
}

failures = []


def fail(message):
    failures.append(message)
    print(f"  FAIL {message}")


def ok(message):
    print(f"  ok   {message}")


def run(*args):
    return subprocess.run(args, capture_output=True, text=True, check=False)


def main():
    archive, platform, build = sys.argv[1], sys.argv[2], sys.argv[3]
    want = EXPECT[platform]
    app = os.path.join(archive, "Products", "Applications", want["app"])
    print(f"== checking {app}")
    if not os.path.isdir(app):
        fail(f"no {want['app']} in the archive")
        return
    with open(os.path.join(app, "Info.plist"), "rb") as f:
        info = plistlib.load(f)

    def expect(key, value):
        got = info.get(key)
        (ok if got == value else fail)(f"{key} = {got!r}" + ("" if got == value else f", want {value!r}"))

    expect("CFBundleIdentifier", want["bundle"])
    expect("CFBundleDisplayName", "Reeltinee")
    expect("CFBundleVersion", build)
    expect("MinimumOSVersion", want["min"])
    expect("ITSAppUsesNonExemptEncryption", False)
    version = info.get("CFBundleShortVersionString", "")
    marketing = re.search(r'MARKETING_VERSION:\s*"([^"]+)"', open("project.yml").read())
    want_version = marketing.group(1) if marketing else None
    (ok if version == want_version and re.fullmatch(r"\d+(\.\d+){0,2}", version) else fail)(
        f"CFBundleShortVersionString = {version!r} (project.yml MARKETING_VERSION {want_version!r})")
    (ok if re.fullmatch(r"\d+(\.\d+){0,2}", build) else fail)(f"build number {build!r} is one to three integers")
    # Google Cast aborts the app when a part of CFBundleVersion has more than six
    # digits (TestFlight build 20261201.1635); the TV app gets the same scheme.
    (ok if all(len(p) <= 6 for p in build.split(".")) else fail)(
        f"every part of build number {build!r} has at most six digits (Google Cast)")

    if platform == "ios":
        expect("UIDeviceFamily", [1, 2])
        for key in ("NSLocalNetworkUsageDescription", "NSBonjourServices"):
            (ok if info.get(key) else fail)(f"{key} present")
        icons = info.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
        (ok if icons.get("CFBundleIconName") == "AppIcon" else fail)(f"primary icon {icons.get('CFBundleIconName')!r}")
        alternates = info.get("CFBundleIcons", {}).get("CFBundleAlternateIcons", {})
        (ok if "AppIconSunset" in alternates else fail)("the Sunset alternate icon is listed")
    else:
        expect("UIDeviceFamily", [3])

    # The compiled catalog: assetutil lists what Assets.car holds.
    car = os.path.join(app, "Assets.car")
    listing = run("xcrun", "--sdk", "iphoneos", "assetutil", "--info", car).stdout if os.path.exists(car) else ""
    if platform == "ios":
        (ok if re.search(r'"PixelWidth"\s*:\s*1024', listing) else fail)("a 1024 px store icon in Assets.car")
    else:
        for name in ("App Icon - App Store", "Top Shelf Image Wide", "Top Shelf Image"):
            (ok if name in listing else fail)(f"{name!r} in Assets.car")

    (ok if os.path.exists(os.path.join(app, "PrivacyInfo.xcprivacy")) else fail)("the app's PrivacyInfo.xcprivacy")
    for name in ("PrivacyPolicy.txt", "AetherEngine.txt", "FFmpeg.txt", "GPL-3.0.txt"):
        (ok if os.path.exists(os.path.join(app, name)) else fail)(f"{name} bundled (Settings)")

    frameworks = os.path.join(app, "Frameworks")
    for fw in sorted(os.listdir(frameworks)) if os.path.isdir(frameworks) else []:
        path = os.path.join(frameworks, fw)
        if not fw.endswith(".framework"):
            continue
        binary = os.path.join(path, fw[: -len(".framework")])
        archs = run("lipo", "-archs", binary).stdout.split()
        (ok if archs and set(archs) <= {"arm64", "arm64e"} else fail)(f"{fw}: {' '.join(archs) or 'no binary'}")
        if os.path.exists(os.path.join(path, "PrivacyInfo.xcprivacy")):
            ok(f"{fw}: has its own privacy manifest")

    binary = os.path.join(app, want["binary"])
    strings = run("strings", "-a", binary).stdout
    for marker in ("/fixture-art/", "fixture-refresh", "The Long Light"):
        (ok if marker not in strings else fail)(f"no {marker!r} (UI tests' canned server) in the release binary")


if __name__ == "__main__":
    main()
    if failures:
        print(f"== {len(failures)} check(s) failed")
        sys.exit(1)
    print("== all checks passed")
