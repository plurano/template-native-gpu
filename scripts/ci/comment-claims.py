#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Check flags, environment names and paths in comments against the working tree."""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

YAML = {".yml", ".yaml"}
SOURCES = YAML | {".py", ".sh"}
ENDINGS = (
    ".sh", ".py", ".yml", ".yaml", ".json", ".toml", ".txt", ".md",
    ".c", ".h", ".cpp", ".cu", ".comp", ".build", ".patch",
)
COMMENT = re.compile(r"(?<!\S)#")
FLAG = re.compile(r"(?<![\w-])--[a-z][a-z0-9-]+(?![\w-])")
NAME = re.compile(r"\b[A-Z][A-Z0-9_]{2,}\b")
ENV = re.compile(r"\$\{?([A-Z][A-Z0-9_]{2,})\b\}?|\b([A-Z][A-Z0-9_]{2,})=")
ENTRY = re.compile(r"(flag|env):\s+(\S+)\s+#\s+[^\s:][^:]*:\s+\S.*")


def git(*args: str) -> str:
    """Read Git output without shell expansion or an unbounded wait."""
    result = subprocess.run(["git", *args], capture_output=True, encoding="utf-8", timeout=30)
    if result.returncode:
        raise ValueError(result.stderr.strip() or f"git exited {result.returncode}")
    return result.stdout


def allowed(path: Path) -> tuple[set[str], set[str]]:
    """Read external flags and variables with their required tool and reason."""
    flags, names = set(), set()
    if not path.exists():
        return flags, names
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        match = ENTRY.fullmatch(line)
        if match and match[1] == "flag" and FLAG.fullmatch(match[2]):
            flags.add(match[2])
        elif match and match[1] == "env" and NAME.fullmatch(match[2]):
            names.add(match[2])
        else:
            raise ValueError(f"{path}:{number}: expected flag or env entry with tool and reason")
    return flags, names


def source(path: Path) -> tuple[str, list[tuple[int, str]]]:
    """Keep the code before an inline comment so a claim cannot back itself."""
    code, comments = [], []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith(("#!", "# SPDX-")):
            continue
        parts = COMMENT.split(line, maxsplit=1)
        code.append(parts[0])
        if len(parts) == 2:
            comments.append((number, parts[1]))
    return "\n".join(code), comments


def repository_path(root: Path, token: str) -> bool:
    """Only explicit relative paths and known top-level entries identify this checkout."""
    if "/" not in token or "://" in token or not token.endswith(ENDINGS):
        return False
    if Path(token).is_absolute() or any(mark in token for mark in "*?<>{}$"):
        return False
    first = token.partition("/")[0]
    return first in (".", "..") or (root / first).exists()


def claims(root: Path, comment: str):
    """Extract flags, variable names and file references from comment text."""
    for word in comment.split():
        for flag in FLAG.findall(word):
            yield "flag", flag
        for read, assignment in ENV.findall(word):
            yield "env", read or assignment
        token = word.lstrip("(`'\"[").rstrip("`'\".,:;!)]")
        if repository_path(root, token):
            yield "path", token


def exists(root: Path, parent: Path, token: str) -> bool:
    """Resolve relative references without accepting paths outside the checkout."""
    if Path(token).is_absolute():
        return False
    for base in (root, parent):
        candidate = (base / token).resolve()
        if candidate.is_relative_to(root) and candidate.exists():
            return True
    return False


def check(root: Path, path: Path, flags: set[str], names: set[str]) -> int:
    """Report each unsupported claim at its source line."""
    code, comments = source(path)
    known = {"flag": flags.union(FLAG.findall(code)), "env": names.union(NAME.findall(code))}
    failures = 0
    for number, comment in comments:
        for kind, token in claims(root, comment):
            if kind == "path":
                found = exists(root, path.parent, token)
            else:
                found = token in known[kind]
            if not found:
                print(f"{path}:{number}: {kind} '{token}' not found", file=sys.stderr)
                failures += 1
    return failures


def main(args: list[str]) -> int:
    """Check supplied files or the tracked scripts and GitHub configuration."""
    try:
        if any(arg.startswith("-") for arg in args):
            raise ValueError("usage: comment-claims.py [FILE ...]")
        root = Path(git("rev-parse", "--show-toplevel").rstrip("\n"))
        if not args:
            os.chdir(root)
            tracked = git("ls-files", "-z", "--", "scripts/", ".github/")
            args = [name for name in tracked.split("\0") if name]
        flags, names = allowed(root / ".config/comment-claims.txt")
        for workflow in (root / ".github/workflows").rglob("*"):
            if workflow.suffix in YAML and workflow.is_file():
                code, _ = source(workflow)
                names.update(NAME.findall(code))
        failures = 0
        for path in map(Path, args):
            if path.suffix in SOURCES:
                failures += check(root, path, flags, names)
        return int(failures > 0)
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        print(f"comment-claims: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
