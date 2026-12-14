#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Check that the release claims in .bestpractices.json agree with the repository's tags.

The justifications are prose, so a release can make one false without any file changing:
"no release was published" stayed after v0.2.0 shipped. This check reads every
*_justification value and refuses, against the v-prefixed SemVer tags of the repository:
  - a named version (v1.2.3) that is no tag
  - "vX is the only release" unless vX is the one tag
  - "vX is the first" unless vX is the lowest tag
  - "no release has been published" and similar wording while a tag exists
It reads tags with git, so the checkout needs them (CI: fetch-depth 0).

Usage:
    bestpractices-claims.py [--tags v1.0.0,v1.1.0] [FILE]   # default: this repository's file
Exit 0 = claims agree, 1 = a stale or unbacked claim, 2 = input this check cannot read.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

GIT_TIMEOUT_S = 30
MAX_KEYS = 1000
VERSION = re.compile(r"\bv(\d+)\.(\d+)\.(\d+)\b")
ONLY = re.compile(r"\b(v\d+\.\d+\.\d+) is the only release\b", re.IGNORECASE)
FIRST = re.compile(r"\b(v\d+\.\d+\.\d+) is the first\b", re.IGNORECASE)
NO_RELEASE = re.compile(
    r"\bno (?:tagged )?releases?\b(?! artifacts?)"
    r"|\bnot (?:yet )?(?:been )?released\b"
    r"|\bno release (?:has|was) (?:yet )?(?:been )?published\b"
    r"|\bhas(?: not|n't) (?:yet )?published a release\b",
    re.IGNORECASE,
)


def semver(tag: str) -> tuple[int, int, int] | None:
    """Return the version triple of a full vX.Y.Z tag, else None."""
    match = VERSION.fullmatch(tag)
    return tuple(int(part) for part in match.groups()) if match else None


def repo_tags(root: Path) -> set[str]:
    """Return the vX.Y.Z tags of the git repository at root."""
    out = subprocess.run(
        ["git", "-C", str(root), "tag", "--list", "v*"],
        capture_output=True, text=True, check=True, timeout=GIT_TIMEOUT_S,
    )
    return {tag for tag in out.stdout.split() if semver(tag)}


def justifications(path: Path) -> dict[str, str]:
    """Return the *_justification strings of a .bestpractices.json file."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or len(data) > MAX_KEYS:
        raise ValueError(f"{path}: expected one JSON object of at most {MAX_KEYS} keys")
    return {k: v for k, v in data.items() if k.endswith("_justification") and isinstance(v, str)}


def problems(key: str, text: str, tags: set[str]) -> list[str]:
    """Return every release claim in one justification that the tags do not back."""
    found = []
    for match in VERSION.finditer(text):
        if match.group(0) not in tags:
            found.append(f"{key}: names {match.group(0)}, which is no tag")
    for match in ONLY.finditer(text):
        if tags != {match.group(1)}:
            found.append(f"{key}: says {match.group(1)} is the only release; tags: {', '.join(sorted(tags)) or 'none'}")
    lowest = min(tags, key=semver) if tags else None
    for match in FIRST.finditer(text):
        if match.group(1) != lowest:
            found.append(f"{key}: says {match.group(1)} is the first release; lowest tag: {lowest or 'none'}")
    match = NO_RELEASE.search(text)
    if match and tags:
        found.append(f"{key}: says '{match.group(0)}' but {len(tags)} release tag(s) exist")
    return found


def parse_args(argv: list[str]) -> tuple[Path, set[str] | None]:
    """Return (file, tags override) from argv; raises ValueError on bad usage."""
    args = argv[1:]
    tags = None
    if len(args) >= 2 and args[0] == "--tags":
        tags = {tag for tag in args[1].split(",") if tag}
        if any(semver(tag) is None for tag in tags):
            raise ValueError(f"--tags takes vX.Y.Z tags, got {args[1]}")
        args = args[2:]
    if len(args) > 1:
        raise ValueError("usage: bestpractices-claims.py [--tags v1.0.0,...] [FILE]")
    root = Path(__file__).resolve().parents[2]
    return (Path(args[0]) if args else root / ".bestpractices.json"), tags


def main(argv: list[str]) -> int:
    """Run the check; see the module docstring for exit codes."""
    try:
        path, tags = parse_args(argv)
        claims = justifications(path)
        if tags is None:
            tags = repo_tags(path.resolve().parent)
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        print(f"bestpractices-claims: {err}", file=sys.stderr)
        return 2
    found = [line for key, text in sorted(claims.items()) for line in problems(key, text, tags)]
    for line in found:
        print(f"bestpractices-claims: {line}", file=sys.stderr)
    if found:
        return 1
    print(f"bestpractices-claims: {len(claims)} justifications agree with {len(tags)} release tag(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
