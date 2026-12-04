#!/usr/bin/env python3
"""Symbolicates the crash logs scripts/testflight-feedback.py wrote, on the Mac.

  symbolicate-crashes.py <feedback dir> <dSYM dir>...

For each <n>-crash-<build>.crash in the feedback dir, writes <n>-crash-<build>.txt:
the exception, the termination reason and every thread's frames, with app and
framework frames resolved by `atos` against a dSYM of the same name found in the
given directories. A dSYM whose UUID matches the crashed binary is used as is; a
dSYM rebuilt from the build's commit (another UUID) is used by offset and the
output says so, since a rebuild lays code out the same way but isn't the same file.

Reads Apple's two crash formats: .ips (a JSON header line, then a JSON body) and
the older text report.
"""

from __future__ import annotations

import glob
import json
import os
import re
import subprocess
import sys


def dsym_index(dirs: list[str]) -> dict[str, list[tuple[str, str]]]:
    """Binary name -> [(UUID, DWARF path)] for every dSYM under dirs."""
    index: dict[str, list[tuple[str, str]]] = {}
    for d in dirs:
        for dsym in glob.glob(os.path.join(d, "**", "*.dSYM"), recursive=True):
            for dwarf in glob.glob(os.path.join(dsym, "Contents", "Resources", "DWARF", "*")):
                out = subprocess.run(["dwarfdump", "--uuid", dwarf], capture_output=True,
                                     text=True).stdout
                for m in re.finditer(r"UUID: ([0-9A-F-]+) \((\w+)\)", out):
                    if m.group(2) == "arm64":
                        index.setdefault(os.path.basename(dwarf), []).append(
                            (m.group(1).upper(), dwarf))
    return index


def pick(index, name: str, uuid: str) -> tuple[str, bool] | None:
    found = index.get(name) or []
    for u, path in found:
        if u.replace("-", "") == uuid.replace("-", "").upper():
            return path, True
    return (found[0][1], False) if found else None


def atos(dwarf: str, offsets: list[int]) -> list[str]:
    base = 0x100000000
    out = subprocess.run(["atos", "-arch", "arm64", "-o", dwarf, "-l", hex(base)]
                         + [hex(base + o) for o in offsets], capture_output=True, text=True)
    lines = out.stdout.splitlines()
    return lines if len(lines) == len(offsets) else [""] * len(offsets)


def from_ips(text: str):
    header_line, _, body = text.partition("\n")
    try:
        header = json.loads(header_line)
        report = json.loads(body)
    except ValueError:
        return None
    images = report.get("usedImages", [])
    threads = []
    for t in report.get("threads", []):
        frames = []
        for f in t.get("frames", []):
            img = images[f["imageIndex"]] if f.get("imageIndex", -1) < len(images) else {}
            frames.append({"image": img.get("name", "?"), "uuid": img.get("uuid", ""),
                           "offset": f.get("imageOffset", 0), "symbol": f.get("symbol", ""),
                           "symbolLocation": f.get("symbolLocation")})
        threads.append({"name": t.get("name") or t.get("queue") or "",
                        "triggered": t.get("triggered", False), "frames": frames})
    summary = {
        "app": f"{header.get('app_name')} {header.get('app_version')} ({header.get('build_version')})",
        "os": header.get("os_version"),
        "exception": report.get("exception"),
        "termination": report.get("termination"),
        "asi": report.get("asi"),
        "lastExceptionBacktrace": report.get("lastExceptionBacktrace"),
        "ktriageinfo": report.get("ktriageinfo"),
    }
    if report.get("lastExceptionBacktrace"):
        frames = []
        for f in report["lastExceptionBacktrace"]:
            img = images[f["imageIndex"]] if f.get("imageIndex", -1) < len(images) else {}
            frames.append({"image": img.get("name", "?"), "uuid": img.get("uuid", ""),
                           "offset": f.get("imageOffset", 0), "symbol": f.get("symbol", "")})
        threads.insert(0, {"name": "Last Exception Backtrace", "triggered": False, "frames": frames})
    return summary, threads


FRAME = re.compile(r"^(\d+)\s+(\S+)\s+0x([0-9a-f]+)\s+0x([0-9a-f]+)\s+\+\s+(\d+)")
SYMBOLICATED = re.compile(r"^(\d+)\s+(\S+)\s+0x([0-9a-f]+)\s+(\D.*)$")
UUIDLINE = re.compile(r"0x([0-9a-f]+)\s+-\s+0x[0-9a-f]+\s+\+?(\S+)\s+arm64e?\s+<([0-9a-f]+)>")


def from_text(text: str):
    uuids = {m.group(2): m.group(3) for m in UUIDLINE.finditer(text)}
    threads, current = [], None
    for line in text.splitlines():
        if re.match(r"^(Thread \d+.*|Last Exception Backtrace):?", line) and "State" not in line:
            current = {"name": line.strip(), "triggered": "Crashed" in line, "frames": []}
            threads.append(current)
            continue
        m = FRAME.match(line)
        if m and current is not None:
            current["frames"].append({"image": m.group(2), "uuid": uuids.get(m.group(2), ""),
                                      "offset": int(m.group(5)), "symbol": ""})
            continue
        m = SYMBOLICATED.match(line)
        if m and current is not None:
            # Already symbolicated by Apple: keep its symbol; no offset to resolve.
            current["frames"].append({"image": m.group(2), "uuid": "", "offset": 0,
                                      "symbol": m.group(4), "done": True})
    head = "\n".join(line for line in text.splitlines()[:60]
                     if re.match(r"^(Exception|Termination|Crashed Thread|Triggered|Version|OS Version|Application Specific)", line))
    return {"header": head}, threads


def main() -> int:
    feedback, dirs = sys.argv[1], sys.argv[2:]
    index = dsym_index(dirs)
    print("dSYMs: " + ", ".join(f"{k} {u}" for k, v in index.items() for u, _ in v) or "dSYMs: none")
    for path in sorted(glob.glob(os.path.join(feedback, "*.crash"))):
        text = open(path, encoding="utf-8", errors="replace").read()
        parsed = from_ips(text) or from_text(text)
        summary, threads = parsed
        notes = []
        for t in threads:
            by_image: dict[str, list[dict]] = {}
            for f in t["frames"]:
                by_image.setdefault(f["image"], []).append(f)
            for image, frames in by_image.items():
                frames = [f for f in frames if not f.get("done")]
                if not frames:
                    continue
                hit = pick(index, image, frames[0]["uuid"])
                if not hit:
                    continue
                dwarf, exact = hit
                if not exact:
                    notes.append(f"{image}: no dSYM with UUID {frames[0]['uuid']}; used a rebuild by offset")
                for f, sym in zip(frames, atos(dwarf, [f["offset"] for f in frames])):
                    if sym:
                        f["symbol"] = sym + ("" if exact else "  [rebuild]")
        out = [os.path.basename(path), json.dumps(summary, indent=2)]
        out += sorted(set(notes))
        for t in threads:
            out.append(f"\n== {'CRASHED ' if t['triggered'] else ''}{t['name']}")
            for i, f in enumerate(t["frames"]):
                out.append(f"{i:3d} {f['image']:<28} +{f['offset']:<10} {f['symbol']}")
        with open(path[:-len(".crash")] + ".txt", "w") as fh:
            fh.write("\n".join(out) + "\n")
        crashed = next((t for t in threads if t["triggered"]), threads[0] if threads else None)
        print(f"{os.path.basename(path)}: {len(threads)} threads; crashed thread top frames:")
        for f in (crashed["frames"][:12] if crashed else []):
            # Frames only: the binary, its offset and the symbol, no device details.
            print(f"   {f['image']:<28} {f['symbol'][:160]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
