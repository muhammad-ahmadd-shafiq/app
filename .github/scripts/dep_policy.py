#!/usr/bin/env python3
"""Dependency policy check: flags look-alike (typosquat) package names."""
import argparse
import json
import re
import sys
from pathlib import Path

SKIP_DIRS = {".git", ".venv", "venv", "node_modules", "__pycache__"}
NAME_RE = re.compile(r"^([A-Za-z0-9][A-Za-z0-9._-]*)")


def normalize(name):
    return re.sub(r"[-_.]+", "-", name).lower()

def read_text(path):
    raw = Path(path).read_bytes()
    if raw.startswith((b"\xff\xfe", b"\xfe\xff")):
        return raw.decode("utf-16")
    return raw.decode("utf-8-sig", errors="ignore")


def requirement_files(root):
    for p in sorted(root.rglob("requirements*.txt")):
        if not SKIP_DIRS.intersection(p.parts):
            yield p


def parse(path):
    names = []
    for raw in read_text(path).splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line or line.startswith("-") or "://" in line:
            continue
        m = NAME_RE.match(line)
        if m:
            names.append(normalize(m.group(1)))
    return names


def load_list(path):
    p = Path(path)
    if not p.exists():
        return set()
    out = set()
    for raw in read_text(p).splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            out.add(normalize(line))
    return out


def distance(a, b):
    """Damerau-Levenshtein (optimal string alignment): a swap counts as 1."""
    d = [[0] * (len(b) + 1) for _ in range(len(a) + 1)]
    for i in range(len(a) + 1):
        d[i][0] = i
    for j in range(len(b) + 1):
        d[0][j] = j
    for i in range(1, len(a) + 1):
        for j in range(1, len(b) + 1):
            cost = 0 if a[i - 1] == b[j - 1] else 1
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
            if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
    return d[-1][-1]


def nearest(name, popular):
    best = None
    for pop in popular:
        if pop == name or len(pop) < 4:
            continue
        limit = 1 if len(pop) < 8 else 2
        dist = distance(name, pop)
        if 0 < dist <= limit and (best is None or dist < best[1]):
            best = (pop, dist)
    return best


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=".")
    ap.add_argument("--allow", default=".github/policy/allowed-deps.txt")
    ap.add_argument("--popular", default=".github/policy/popular-packages.txt")
    ap.add_argument("--out", default="dep-policy-details.json")
    ap.add_argument("--init", action="store_true",
                    help="print the current dependency names, to seed the allowlist")
    args = ap.parse_args()

    root = Path(args.root)
    files = list(requirement_files(root))

    if args.init:
        names = sorted({n for f in files for n in parse(f)})
        print("\n".join(names))
        return 0

    allow = load_list(args.allow)
    popular = load_list(args.popular)

    typos, new_deps = [], []
    for f in files:
        for name in parse(f):
            if name in allow:
                continue
            near = None if name in popular else nearest(name, popular)
            if near:
                typos.append({"type": "typosquat", "package": name,
                              "resembles": near[0], "distance": near[1],
                              "file": str(f)})
            else:
                new_deps.append({"package": name, "file": str(f)})

    result = {"items": typos, "new_dependencies": new_deps,
              "files_scanned": [str(f) for f in files]}
    Path(args.out).write_text(json.dumps(result, indent=2))
    print(f"dep-policy: {len(files)} file(s), {len(typos)} typosquat finding(s), "
          f"{len(new_deps)} unlisted dependency(ies)")
    return 0


if __name__ == "__main__":
    sys.exit(main())