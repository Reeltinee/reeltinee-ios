"""Checks the App Store listing drafts in fastlane/metadata against App Store
Connect's limits and the listing's own rules (README.md, "App Store"):
a neutral "your own server" client, so no source, service or provider
names, nothing that promises content, and no old product name.

    python3 -I scripts/check-metadata.py            # drafts: placeholders allowed
    python3 -I scripts/check-metadata.py --strict   # before upload: no placeholders

Also checks the privacy policy in the app (Support/Shared/Legal/PrivacyPolicy.txt),
which is the tvOS listing's policy text as well.
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
META = os.path.join(ROOT, "fastlane", "metadata")
POLICY = os.path.join(ROOT, "Support", "Shared", "Legal", "PrivacyPolicy.txt")

# field: (min chars, max chars, max bytes)
LIMITS = {
    "name.txt": (2, 30, None),
    "subtitle.txt": (0, 30, None),
    "keywords.txt": (0, None, 100),
    "promotional_text.txt": (0, 170, None),
    "description.txt": (10, 4000, None),
    "release_notes.txt": (0, 4000, None),
}
URLS = ("support_url.txt", "marketing_url.txt", "privacy_url.txt")
# Never in the listing or the policy: the old name, content sources and
# services (guideline 5.2), and promises
# of content the app doesn't have.
FORBIDDEN = [
    r"\bklieg\b", r"aiostreams?", r"\bdebrid", r"torrent", r"\biptv\b", r"stremio", r"\bxtream",
    r"\bm3u\b", r"\bjellyfin\b", r"\bemby\b", r"\bplex\b", r"\bkodi\b", r"\bnetflix\b", r"\bhbo\b",
    r"\bhulu\b", r"\bdisney", r"\bprime video\b", r"free (movies|films|tv|channels)", r"\bunlimited\b",
    r"\bpremium channels\b", r"\bpay[- ]per[- ]view\b",
]
# Apple's own names stay out of keywords (guideline 2.3.7).
KEYWORD_FORBIDDEN = [r"\bapple\b", r"\biphone\b", r"\bipad\b", r"\bairplay\b"]


def main():
    strict = "--strict" in sys.argv
    failures = []

    def read(path):
        with open(path, encoding="utf-8") as f:
            return f.read()

    texts = {}
    for root, _, files in os.walk(META):
        for name in files:
            if name.endswith(".txt"):
                texts[os.path.relpath(os.path.join(root, name), META)] = read(os.path.join(root, name))
    texts["(app) PrivacyPolicy.txt"] = read(POLICY)

    for rel, text in sorted(texts.items()):
        base = os.path.basename(rel)
        if base in LIMITS and rel.startswith("en-US"):
            lo, hi, max_bytes = LIMITS[base]
            n, b = len(text.strip()), len(text.strip().encode("utf-8"))
            if n < lo or (hi and n > hi) or (max_bytes and b > max_bytes):
                failures.append(f"{rel}: {n} chars / {b} bytes, limits {lo}-{hi or '-'} chars, {max_bytes or '-'} bytes")
        if base in URLS and not re.fullmatch(r"https://\S+", text.strip()):
            failures.append(f"{rel}: not a full https:// URL")
        if not rel.startswith("review_information"):
            for pattern in FORBIDDEN:
                if re.search(pattern, text, re.IGNORECASE):
                    failures.append(f"{rel}: contains {pattern!r}")
        if base == "keywords.txt":
            for pattern in KEYWORD_FORBIDDEN:
                if re.search(pattern, text, re.IGNORECASE):
                    failures.append(f"{rel}: keyword {pattern!r}")
            name = texts.get("en-US/name.txt", "").strip().lower()
            if name and name in text.lower():
                failures.append(f"{rel}: repeats the app's name, which is indexed already")
        if strict and "PLACEHOLDER" in text:
            failures.append(f"{rel}: still a placeholder")
        elif "PLACEHOLDER" in text:
            print(f"  placeholder {rel}")

    if texts.get("review_information/notes.txt") and re.search(r"\bklieg\b", texts["review_information/notes.txt"], re.I):
        failures.append("review_information/notes.txt: old name")

    for f in failures:
        print(f"  FAIL {f}")
    print(f"== {len(texts)} files, {len(failures)} problem(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
