#!/usr/bin/env python3
"""TestFlight feedback for Reeltinee: crash reports and screenshot feedback, to files.

Run by the `feedback` workflow on the release Mac (the releasing notes,
"Tester feedback"). Reads the App Store Connect API's beta feedback for the app
(one record for iPhone, iPad and Apple TV) from the last --days days and writes,
into --out:

  <n>-crash-<build>.json   the submission's attributes (no email), its build
  <n>-crash-<build>.crash  the crash log App Store Connect holds for it
  <n>-shot-<build>.json    a screenshot submission's attributes (no email)
  <n>-shot-<build>-<i>.png its screenshots

Testers' comments, devices and screenshots go only to those files, which the
workflow publishes as a run artifact of this private repository; the job log
gets counts, build numbers and dates. Nothing secret is printed.

Environment: ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID (the API key, as in
scripts/testflight-friends.py, whose client this reuses).
"""

from __future__ import annotations

import argparse
import datetime
import importlib.util
import json
import os
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("friends", os.path.join(HERE, "testflight-friends.py"))
friends = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(friends)  # type: ignore[union-attr]

PRIVATE = {"email"}


def pages(api, path: str, **params):
    data = api.get(path, **params)
    while True:
        yield data
        nxt = (data.get("links") or {}).get("next")
        if not nxt:
            return
        data = api.call("GET", nxt.replace(friends.API, ""))


def submissions(api, app_id: str, kind: str, since: datetime.datetime):
    out = []
    for page in pages(api, f"/v1/apps/{app_id}/{kind}", limit=50, include="build",
                      sort="-createdDate"):
        builds = {i["id"]: i["attributes"].get("version")
                  for i in page.get("included", []) if i["type"] == "builds"}
        for item in page["data"]:
            created = item["attributes"].get("createdDate", "")
            when = datetime.datetime.fromisoformat(created.replace("Z", "+00:00")) if created else None
            if when and when < since:
                return out
            build_id = ((item.get("relationships") or {}).get("build") or {}).get("data") or {}
            item["_build"] = builds.get(build_id.get("id"), "unknown")
            out.append(item)
    return out


def save(path: str, data) -> None:
    with open(path, "w" if isinstance(data, str) else "wb") as fh:
        fh.write(data)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--days", type=int, default=3)
    parser.add_argument("--out", default="build/feedback")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    api = friends.Client(os.environ["ASC_KEY_PATH"], os.environ["ASC_KEY_ID"],
                         os.environ["ASC_ISSUER_ID"], dry_run=True)
    app = friends.find_app(api)
    since = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=args.days)

    n = 0
    crashes = submissions(api, app["id"], "betaFeedbackCrashSubmissions", since)
    print(f"crash feedback since {since:%Y-%m-%d %H:%M}Z: {len(crashes)}")
    for item in crashes:
        n += 1
        attrs = {k: v for k, v in item["attributes"].items() if k not in PRIVATE}
        attrs["build"] = item["_build"]
        stem = os.path.join(args.out, f"{n:02d}-crash-{item['_build']}")
        save(stem + ".json", json.dumps(attrs, indent=2))
        try:
            log = api.get(f"/v1/betaFeedbackCrashSubmissions/{item['id']}/crashLog")
            text = log["data"]["attributes"].get("logText") or ""
        except friends.AppleError as error:
            text = ""
            print(f"  {n:02d}: crash log unavailable: {error}")
        if text:
            save(stem + ".crash", text)
        print(f"  {n:02d}: build {item['_build']}, {attrs.get('createdDate')}, "
              f"{attrs.get('appPlatform', '?')}, log {len(text)} bytes, "
              f"comment {'yes' if attrs.get('comment') else 'no'}")

    shots = submissions(api, app["id"], "betaFeedbackScreenshotSubmissions", since)
    print(f"screenshot feedback since {since:%Y-%m-%d %H:%M}Z: {len(shots)}")
    for item in shots:
        n += 1
        attrs = {k: v for k, v in item["attributes"].items() if k not in PRIVATE}
        attrs["build"] = item["_build"]
        stem = os.path.join(args.out, f"{n:02d}-shot-{item['_build']}")
        images = attrs.pop("screenshots", None) or []
        save(stem + ".json", json.dumps(attrs, indent=2))
        for i, image in enumerate(images):
            url = image.get("url")
            if not url:
                continue
            try:
                with urllib.request.urlopen(url, timeout=60) as response:
                    save(f"{stem}-{i}.png", response.read())
            except OSError as error:
                print(f"  {n:02d}: screenshot {i} not fetched: {type(error).__name__}")
        print(f"  {n:02d}: build {item['_build']}, {attrs.get('createdDate')}, "
              f"{len(images)} screenshots, comment {'yes' if attrs.get('comment') else 'no'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
