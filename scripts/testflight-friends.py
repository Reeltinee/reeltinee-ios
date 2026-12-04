#!/usr/bin/env python3
"""External TestFlight testing for Reeltinee: the "Friends" group and its public link.

Run by the `testflight` workflow on the release Mac. Each step is idempotent, so a
rerun picks up where the last one stopped:

1. finds the app record (one record for iPhone, iPad and Apple TV);
2. makes the external beta group (default "Friends") if it's missing;
3. fills in the beta test information only where App Store Connect has none:
   the beta description and feedback email, and Beta App Review's contact and
   sign-in details (the demo server's `appreview` account);
4. adds the newest valid build of each platform to the group, with a "what to
   test" note, and submits each one for Beta App Review unless it already was;
5. turns on the group's public link with a tester limit (default 25). Apple
   may refuse the link until a build in the group has passed Beta App Review;
   the script says so and the next run turns it on;
6. adds the same builds to the team's internal groups that don't get every build;
7. prints the group, each build's review state and the public link.

Environment:
  ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID   the App Store Connect API key (.p8 on disk, 0600)
  REELTINEE_DEMO_APPREVIEW_PASSWORD         the demo server's `appreview` password
Options: --group NAME, --limit N, --min-build VERSION, --dry-run (read and report only).

Standard library only: the API token is an ES256 JWT signed with the Mac's
`openssl`, which reads the key from its file. The token and the key stay in
this process; nothing secret is printed.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = os.environ.get("REELTINEE_BUNDLE_ID", "io.github.reeltinee.app")
LOCALE = "en-US"
DEMO_SERVER = "https://demo.reeltinee.app"
DEMO_USER = "appreview"
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

BETA_DESCRIPTION = (
    "Reeltinee plays live TV, films and series from a Reeltinee server, a self-hosted media "
    "server, on iPhone, iPad and Apple TV. Sign in with the server address and the account "
    "your server's operator gave you."
)
WHAT_TO_TEST = (
    "Thanks for trying Reeltinee! Sign in to the server you were invited to, then try the "
    "live TV guide, a film or an episode, and Continue watching. Tell us about anything that "
    "doesn't play, looks wrong or is hard to find: take a screenshot in TestFlight to send "
    "feedback."
)


class AppleError(RuntimeError):
    pass


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """An ECDSA DER signature (SEQUENCE of two INTEGERs) as JWS's 64-byte r||s."""
    def read_len(buf: bytes, i: int) -> tuple[int, int]:
        n = buf[i]
        if n < 0x80:
            return n, i + 1
        count = n & 0x7F
        return int.from_bytes(buf[i + 1:i + 1 + count], "big"), i + 1 + count

    if der[0] != 0x30:
        raise ValueError("not a DER sequence")
    _, i = read_len(der, 1)
    parts = []
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("not a DER integer")
        n, i = read_len(der, i + 1)
        parts.append(int.from_bytes(der[i:i + n], "big"))
        i += n
    return b"".join(p.to_bytes(32, "big") for p in parts)


def mint_token(key_path: str, key_id: str, issuer: str) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64url(json.dumps({"iss": issuer, "iat": now, "exp": now + 1080,
                                "aud": "appstoreconnect-v1"}).encode())
    signing_input = f"{header}.{claims}".encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path],
                         input=signing_input, capture_output=True, check=True).stdout
    return f"{header}.{claims}.{b64url(der_to_raw(der))}"


class Client:
    def __init__(self, key_path: str, key_id: str, issuer: str, dry_run: bool):
        self.key = (key_path, key_id, issuer)
        self.dry_run = dry_run
        self._token, self._minted = "", 0.0

    def token(self) -> str:
        if time.time() - self._minted > 900:
            self._token, self._minted = mint_token(*self.key), time.time()
        return self._token

    def call(self, method: str, path: str, params: dict | None = None,
             body: dict | None = None) -> dict:
        url = API + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        if method != "GET" and self.dry_run:
            print(f"   (dry run: {method} {path} skipped)")
            return {}
        request = urllib.request.Request(
            url, method=method, data=None if body is None else json.dumps(body).encode(),
            headers={"Authorization": f"Bearer {self.token()}", "Accept": "application/json",
                     "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                payload = response.read()
        except urllib.error.HTTPError as error:
            raise AppleError(f"{method} {path}: HTTP {error.code}: {apple_errors(error.read())}")
        return json.loads(payload) if payload else {}

    def get(self, path: str, **params) -> dict:
        return self.call("GET", path, params or None)


def apple_errors(payload: bytes) -> str:
    """Apple's error codes and details only: never echo a request body back."""
    try:
        errors = json.loads(payload).get("errors", [])
    except ValueError:
        return "(no JSON error body)"
    return "; ".join(f"{e.get('code', '?')}: {e.get('detail') or e.get('title', '')}"
                     for e in errors) or "(no errors listed)"


def first(items: list) -> dict | None:
    return items[0] if items else None


def metadata(name: str) -> str:
    """A fastlane review_information value, empty when it's a placeholder."""
    path = os.path.join(REPO_ROOT, "fastlane/metadata/review_information", name)
    try:
        value = open(path, encoding="utf-8").read().strip()
    except OSError:
        return ""
    return "" if "PLACEHOLDER" in value else value


def find_app(api: Client) -> dict:
    app = first(api.get("/v1/apps", **{"filter[bundleId]": BUNDLE_ID})["data"])
    if not app:
        raise AppleError(f"no app record for {BUNDLE_ID}")
    print(f"app: {app['attributes'].get('name')} ({BUNDLE_ID}, id {app['id']})")
    return app


def ensure_group(api: Client, app_id: str, name: str) -> dict:
    groups = api.get(f"/v1/apps/{app_id}/betaGroups", limit=200)["data"]
    group = next((g for g in groups if g["attributes"]["name"] == name), None)
    if group:
        if group["attributes"].get("isInternalGroup"):
            raise AppleError(f'"{name}" is an internal group; pick another --group name')
        print(f'group "{name}": exists (id {group["id"]})')
        return group
    print(f'group "{name}": creating (external)')
    made = api.call("POST", "/v1/betaGroups", body={"data": {
        "type": "betaGroups",
        "attributes": {"name": name, "feedbackEnabled": True},
        "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
    }})
    return made.get("data") or {"id": "(dry run)", "attributes": {"name": name}}


def review_contact_sources(api: Client, app_id: str) -> dict:
    """Contact fields App Store Connect already holds: the App Store review detail."""
    found: dict = {}
    versions = api.get(f"/v1/apps/{app_id}/appStoreVersions", limit=10)["data"]
    for version in versions:
        try:
            detail = api.get(f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail")
        except AppleError:
            continue
        attrs = (detail.get("data") or {}).get("attributes") or {}
        for field in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"):
            if attrs.get(field) and not found.get(field):
                found[field] = attrs[field]
    return found


def account_holder_email(api: Client) -> str:
    try:
        users = api.get("/v1/users", **{"filter[roles]": "ACCOUNT_HOLDER", "limit": 5})["data"]
    except AppleError:
        return ""  # the key may not be an Admin key
    user = first(users)
    return (user or {}).get("attributes", {}).get("username", "") if user else ""


def ensure_beta_info(api: Client, app_id: str, password: str) -> list[str]:
    """Fill in missing beta test information; return what is still missing."""
    missing: list[str] = []
    contact = review_contact_sources(api, app_id)
    for field, name in (("contactFirstName", "first_name.txt"), ("contactLastName", "last_name.txt"),
                        ("contactPhone", "phone_number.txt"), ("contactEmail", "email_address.txt")):
        if not contact.get(field):
            contact[field] = metadata(name)

    review = api.get(f"/v1/apps/{app_id}/betaAppReviewDetail")["data"]
    attrs = review.get("attributes") or {}
    if not attrs.get("contactEmail") and not contact.get("contactEmail"):
        contact["contactEmail"] = account_holder_email(api)
    changes: dict = {}
    # Apple refuses a change that leaves any contact field empty (409 ATTRIBUTE.REQUIRED), so
    # every request carries all four, and none is sent until all four are known.
    for field in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"):
        value = attrs.get(field) or contact.get(field)
        if value:
            changes[field] = value
        else:
            missing.append(f"Beta App Review {field}")
    if attrs.get("demoAccountName") != DEMO_USER or not attrs.get("demoAccountRequired"):
        changes.update(demoAccountName=DEMO_USER, demoAccountRequired=True)
    # The password is always set: Apple never returns it, and the demo's reconciler is the
    # source of truth for it.
    changes["demoAccountPassword"] = password
    if not attrs.get("notes"):
        notes = metadata("notes.txt")
        changes["notes"] = notes[:4000] if notes else (
            f"Server address: {DEMO_SERVER}. Sign in with the demo account above.")
    if missing:
        print(f"beta app review: not changed until App Store Connect holds {', '.join(missing)} "
              "(TestFlight > Test Information > Beta App Review Information)")
    else:
        api.call("PATCH", f"/v1/betaAppReviewDetails/{review['id']}", body={"data": {
            "type": "betaAppReviewDetails", "id": review["id"], "attributes": changes}})
        shown = sorted(k for k in changes if k != "demoAccountPassword" and not attrs.get(k))
        print(f"beta app review: sign-in {DEMO_USER} set; filled {', '.join(shown) or 'nothing else'}")

    locs = api.get(f"/v1/apps/{app_id}/betaAppLocalizations", limit=50)["data"]
    loc = next((l for l in locs if l["attributes"].get("locale") == LOCALE), None)
    existing = (loc or {}).get("attributes") or {}
    email = (existing.get("feedbackEmail")
             or next((l["attributes"].get("feedbackEmail") for l in locs
                      if l["attributes"].get("feedbackEmail")), "")
             or attrs.get("contactEmail") or contact.get("contactEmail")
             or account_holder_email(api))
    wanted = {}
    if not existing.get("feedbackEmail"):
        if email:
            wanted["feedbackEmail"] = email
        else:
            missing.append("beta feedback email")
    if not existing.get("description"):
        wanted["description"] = BETA_DESCRIPTION
    for field, value in (("marketingUrl", "https://reeltinee.app/"),
                         ("privacyPolicyUrl", "https://reeltinee.app/privacy/")):
        if not existing.get(field):
            wanted[field] = value
    if loc and wanted:
        api.call("PATCH", f"/v1/betaAppLocalizations/{loc['id']}", body={"data": {
            "type": "betaAppLocalizations", "id": loc["id"], "attributes": wanted}})
    elif not loc:
        api.call("POST", "/v1/betaAppLocalizations", body={"data": {
            "type": "betaAppLocalizations", "attributes": {"locale": LOCALE, **wanted},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
    print(f"beta app information ({LOCALE}): filled {', '.join(sorted(wanted)) or 'nothing'}")
    return missing


def version_key(version: str) -> tuple:
    return tuple(int(p) if p.isdigit() else 0 for p in version.split("."))


def newest_builds(api: Client, app_id: str, min_build: str) -> dict[str, dict]:
    """The newest valid, unexpired build per platform (IOS, TV_OS)."""
    data = api.get("/v1/builds", **{
        "filter[app]": app_id, "filter[processingState]": "VALID", "filter[expired]": "false",
        "sort": "-uploadedDate", "include": "preReleaseVersion", "limit": 50})
    versions = {v["id"]: v["attributes"] for v in data.get("included", [])
                if v["type"] == "preReleaseVersions"}
    newest: dict[str, dict] = {}
    for build in data["data"]:
        rel = build["relationships"]["preReleaseVersion"].get("data") or {}
        platform = versions.get(rel.get("id"), {}).get("platform", "?")
        number = build["attributes"]["version"]
        if version_key(number) < version_key(min_build):
            continue
        short = versions.get(rel.get("id"), {}).get("version", "?")
        # By version, then build: build numbers restarted shorter with 1.0.1
        # (YYMMDD.HHMM after 1.0.0's YYYYMMDD.HHMM, scripts/build-number.sh).
        key = (version_key(short), version_key(number))
        if platform not in newest or key > newest[platform]["sort_key"]:
            build["platform"] = platform
            build["short_version"] = short
            build["sort_key"] = key
            newest[platform] = build
    return newest


def ensure_build(api: Client, group_id: str, build: dict, submit: bool = True) -> None:
    build_id = build["id"]
    label = f"{build['platform']} {build['short_version']} ({build['attributes']['version']})"
    locs = api.get(f"/v1/builds/{build_id}/betaBuildLocalizations", limit=50)["data"]
    loc = next((l for l in locs if l["attributes"].get("locale") == LOCALE), None)
    if not loc:
        api.call("POST", "/v1/betaBuildLocalizations", body={"data": {
            "type": "betaBuildLocalizations", "attributes": {"locale": LOCALE, "whatsNew": WHAT_TO_TEST},
            "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
    elif not loc["attributes"].get("whatsNew"):
        api.call("PATCH", f"/v1/betaBuildLocalizations/{loc['id']}", body={"data": {
            "type": "betaBuildLocalizations", "id": loc["id"], "attributes": {"whatsNew": WHAT_TO_TEST}}})
    if build["attributes"].get("usesNonExemptEncryption") is None:
        # Only HTTPS and Apple's own encryption (ITSAppUsesNonExemptEncryption NO).
        api.call("PATCH", f"/v1/builds/{build_id}", body={"data": {
            "type": "builds", "id": build_id, "attributes": {"usesNonExemptEncryption": False}}})
    in_group = {b["id"] for b in api.get(f"/v1/betaGroups/{group_id}/builds", limit=200)["data"]} \
        if not group_id.startswith("(") else set()
    if build_id not in in_group:
        api.call("POST", f"/v1/betaGroups/{group_id}/relationships/builds",
                 body={"data": [{"type": "builds", "id": build_id}]})
    submission = api.get("/v1/betaAppReviewSubmissions", **{"filter[build]": build_id})["data"]
    if not submission and submit:
        try:
            made = api.call("POST", "/v1/betaAppReviewSubmissions", body={"data": {
                "type": "betaAppReviewSubmissions",
                "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
            submission = [made["data"]] if made.get("data") else []
        except AppleError as error:
            print(f"build {label}: in the group, submission refused: {error}")
            return
    state = (first(submission) or {}).get("attributes", {}).get("betaReviewState", "not submitted")
    detail = api.get(f"/v1/builds/{build_id}/buildBetaDetail")["data"]["attributes"]
    print(f"build {label}: in the group; beta review {state}; "
          f"external state {detail.get('externalBuildState')}")


def ensure_internal_groups(api: Client, app_id: str, builds: dict[str, dict]) -> None:
    """The team's internal groups get the same newest builds (no review for them)."""
    groups = api.get(f"/v1/apps/{app_id}/betaGroups", limit=200)["data"]
    for group in (g for g in groups if g["attributes"].get("isInternalGroup")):
        name = group["attributes"].get("name")
        if group["attributes"].get("hasAccessToAllBuilds"):
            print(f'internal group "{name}": gets every build')
            continue
        have = {b["id"] for b in api.get(f"/v1/betaGroups/{group['id']}/builds", limit=200)["data"]}
        new = [b for b in builds.values() if b["id"] not in have]
        if new:
            api.call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds",
                     body={"data": [{"type": "builds", "id": b["id"]} for b in new]})
        print(f'internal group "{name}": ' + ", ".join(
            f"{b['platform']} {b['short_version']} ({b['attributes']['version']})"
            + (" added" if b in new else " already in") for b in builds.values()))


def ensure_public_link(api: Client, group: dict, limit: int) -> None:
    if group["id"].startswith("("):
        return
    attrs = api.get(f"/v1/betaGroups/{group['id']}")["data"]["attributes"]
    wanted = {"publicLinkEnabled": True, "publicLinkLimitEnabled": True, "publicLinkLimit": limit}
    if any(attrs.get(k) != v for k, v in wanted.items()):
        try:
            api.call("PATCH", f"/v1/betaGroups/{group['id']}", body={"data": {
                "type": "betaGroups", "id": group["id"], "attributes": wanted}})
        except AppleError as error:
            print(f"public link: not on yet ({error}). Apple turns it on once a build in the "
                  "group passes Beta App Review: run this workflow again then.")
            return
        attrs = api.get(f"/v1/betaGroups/{group['id']}")["data"]["attributes"]
    print(f"public link: {'on' if attrs.get('publicLinkEnabled') else 'off'}, limit "
          f"{attrs.get('publicLinkLimit') if attrs.get('publicLinkLimitEnabled') else 'none'}: "
          f"{attrs.get('publicLink') or '(none yet)'}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--group", default="Friends")
    parser.add_argument("--limit", type=int, default=25)
    parser.add_argument("--min-build", default="0")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if not 1 <= args.limit <= 10000:
        parser.error("--limit must be 1 to 10000")
    env = {name: os.environ.get(name, "") for name in
           ("ASC_KEY_PATH", "ASC_KEY_ID", "ASC_ISSUER_ID", "REELTINEE_DEMO_APPREVIEW_PASSWORD")}
    unset = [name for name, value in env.items() if not value]
    if unset:
        print(f"not set: {', '.join(unset)} (the testflight workflow's secrets)")
        return 2
    password = env.pop("REELTINEE_DEMO_APPREVIEW_PASSWORD")
    os.environ.pop("REELTINEE_DEMO_APPREVIEW_PASSWORD", None)
    api = Client(env["ASC_KEY_PATH"], env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], args.dry_run)
    try:
        app = find_app(api)
        group = ensure_group(api, app["id"], args.group)
        missing = ensure_beta_info(api, app["id"], password)
        builds = newest_builds(api, app["id"], args.min_build)
        if not builds:
            print(f"no valid build at or after {args.min_build}")
        for platform in sorted(builds):
            if missing:
                print(f"build {platform}: added to the group, not submitted until these are "
                      f"filled in: {', '.join(missing)}")
            ensure_build(api, group["id"], builds[platform], submit=not missing)
        if builds:
            ensure_internal_groups(api, app["id"], builds)
        ensure_public_link(api, group, args.limit)
    except AppleError as error:
        print(f"App Store Connect refused: {error}")
        return 1
    if missing:
        print(f"still missing (the owner enters these in App Store Connect): {', '.join(missing)}")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
