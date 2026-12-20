#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Check flags, environment names and paths in comments against the working tree."""

from __future__ import annotations

import io
import os
import re
import subprocess
import sys
import tokenize
from pathlib import Path

YAML = {".yml", ".yaml"}
SOURCES = YAML | {".py", ".sh"}
ENDINGS = (
    ".sh", ".py", ".yml", ".yaml", ".json", ".toml", ".txt", ".md",
    ".c", ".h", ".cpp", ".cu", ".comp", ".build", ".patch",
)
# YAML opens a quoted scalar only where a value starts; a quote inside plain text is literal.
YAML_STARTS = frozenset(":-[{,")
# Bash starts a new word after a blank or an unquoted control operator, so a hash there opens a comment.
SHELL_BREAKS = frozenset("|&;()<>")
FLAG = re.compile(r"(?<![\w-])--[a-z][a-z0-9-]*(?![\w-])")
NAME = re.compile(r"\b[A-Z][A-Z0-9_]*\b")
ENV = re.compile(r"\$\{?([A-Z][A-Z0-9_]*)\b\}?|\b([A-Z][A-Z0-9_]*)=")
# A block scalar header such as "run: |" or "- key: >-"; its deeper lines are data, not YAML comments.
BLOCK = re.compile(r"(\s*(?:-\s+)?)([\w.-]+):\s+[|>][-+0-9]*")
# A here-document starts at an unquoted << (not <<<) and ends at a line holding only its delimiter.
HEREDOC = re.compile(r"(?<!<)<<(-?)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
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


def opens_quote(line: str, index: int, yaml: bool, boundary: bool) -> bool:
    """Tell whether a quote character starts quoted text in shell or YAML."""
    if not yaml:
        return True
    before = line[:index].rstrip()
    return boundary and (not before or before[-1] in YAML_STARTS)


def split_comment(line: str, yaml: bool) -> tuple[str, str | None]:
    """Split shell or YAML code from a comment that starts outside quotes at a word boundary."""
    quote, escaped, boundary, ansi = "", False, True, False
    breaks = frozenset() if yaml else SHELL_BREAKS
    for index, char in enumerate(line):
        literal = escaped
        if escaped:
            escaped = False
        elif char == "\\" and (quote == '"' or ansi or not (quote or yaml)):
            escaped = True
        elif quote:
            quote = "" if char == quote else quote
            ansi = ansi and bool(quote)
        elif char in "'\"" and opens_quote(line, index, yaml, boundary):
            quote = char
            # Bash $'...' text takes backslash escapes, so \' there does not end it.
            ansi = not yaml and char == "'" and line[index - 1 : index] == "$"
        elif char == "#" and boundary:
            return line[:index], line[index + 1:]
        # An escaped blank or operator joins words in shell, so only an unescaped one starts a new word.
        boundary = (char.isspace() or char in breaks) and not (quote or literal)
    return line, None


def python_lines(path: Path, text: str, lines: list[str]) -> list[tuple[str, str | None]]:
    """Use the Python tokenizer so string contents never count as comments."""
    pairs: list[tuple[str, str | None]] = [(line, None) for line in lines]
    try:
        for token in tokenize.generate_tokens(io.StringIO(text).readline):
            if token.type == tokenize.COMMENT:
                row, column = token.start
                pairs[row - 1] = (pairs[row - 1][0][:column], token.string[1:])
    except (tokenize.TokenError, SyntaxError) as err:
        raise ValueError(f"{path}: cannot tokenize: {err}") from err
    return pairs


def heredocs(before: str) -> list[tuple[str, bool]]:
    """List here-documents a code line opens; a << inside quotes or (( )) arithmetic opens none."""
    found = []
    for match in HEREDOC.finditer(before):
        head = before[: match.start()]
        # The added hash is a comment only when the text before it ends outside quotes.
        unquoted = split_comment(head + " #", yaml=False)[1] == ""
        if unquoted and head.count("((") <= head.count("))"):
            found.append((match[3], match[1] == "-"))
    return found


def shell_lines(path: Path, lines: list[str]) -> list[tuple[str, str | None]]:
    """Keep here-document bodies as text, so a line there that starts with a hash is no comment."""
    pairs: list[tuple[str, str | None]] = []
    pending: list[tuple[str, bool]] = []
    for line in lines:
        if pending:
            delimiter, strip_tabs = pending[0]
            if (line.lstrip("\t") if strip_tabs else line) == delimiter:
                pending.pop(0)
            pairs.append((line, None))
            continue
        before, comment = split_comment(line, yaml=False)
        pending = heredocs(before)
        pairs.append((before, comment))
    if pending:
        raise ValueError(f"{path}: here-document '{pending[0][0]}' never ends")
    return pairs


def yaml_lines(lines: list[str]) -> list[tuple[str, str | None]]:
    """Read block scalars as data, except a run block, whose shell comments follow shell rules."""
    pairs: list[tuple[str, str | None]] = []
    indent, shell = -1, False
    for line in lines:
        depth = len(line) - len(line.lstrip())
        if indent >= 0 and (not line.strip() or depth > indent):
            pairs.append(split_comment(line, yaml=False) if shell else (line, None))
            continue
        before, comment = split_comment(line, yaml=True)
        block = BLOCK.fullmatch(before.rstrip())
        indent, shell = (len(block[1]), block[2] == "run") if block else (-1, False)
        pairs.append((before, comment))
    return pairs


def source(path: Path) -> tuple[str, list[tuple[int, str]]]:
    """Keep the code before an inline comment so a claim cannot back itself."""
    text = path.read_text(encoding="utf-8")
    # Split on newline only, as the tokenizer counts rows; splitlines also breaks at form feeds.
    lines = [line.rstrip("\r") for line in text.split("\n")]
    if path.suffix == ".py":
        pairs = python_lines(path, text, lines)
    elif path.suffix == ".sh":
        pairs = shell_lines(path, lines)
    else:
        pairs = yaml_lines(lines)
    code, comments = [], []
    for number, (line, (before, comment)) in enumerate(zip(lines, pairs), 1):
        if line.lstrip().startswith(("#!", "# SPDX-")):
            continue
        code.append(before)
        if comment is not None:
            comments.append((number, comment))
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


def check(root: Path, path: Path, known: tuple[set[str], set[str]], claimed: set[str]) -> int:
    """Report each unsupported claim at its source line and collect the names claimed."""
    code, comments = source(path)
    found_in = {"flag": known[0].union(FLAG.findall(code)), "env": known[1].union(NAME.findall(code))}
    failures = 0
    for number, comment in comments:
        for kind, token in claims(root, comment):
            if kind == "path":
                found = exists(root, path.parent, token)
            else:
                found = token in found_in[kind]
                claimed.add(token)
            if not found:
                print(f"{path}:{number}: {kind} '{token}' not found", file=sys.stderr)
                failures += 1
    return failures


def tracked() -> list[str]:
    """List tracked scripts and GitHub files; a deletion not yet staged is skipped, not an error."""
    names = git("ls-files", "-z", "--", "scripts/", ".github/").split("\0")
    return [name for name in names if name and Path(name).exists()]


def stale(path: Path, entries: set[str], claimed: set[str]) -> int:
    """Report allow-list entries no comment names, so the list cannot only grow."""
    unused = sorted(entries - claimed)
    for entry in unused:
        print(f"{path}: allow-list entry '{entry}' is named by no comment", file=sys.stderr)
    return len(unused)


def main(args: list[str]) -> int:
    """Check supplied files or the tracked scripts and GitHub configuration."""
    try:
        if any(arg.startswith("-") for arg in args):
            raise ValueError("usage: comment-claims.py [FILE ...]")
        root = Path(git("rev-parse", "--show-toplevel").rstrip("\n")).resolve()
        whole_tree = not args
        if whole_tree:
            os.chdir(root)
            args = tracked()
        allow_list = root / ".config/comment-claims.txt"
        flags, names = allowed(allow_list)
        entries = flags | names
        for workflow in (root / ".github/workflows").rglob("*"):
            if workflow.suffix in YAML and workflow.is_file():
                code, _ = source(workflow)
                names.update(NAME.findall(code))
        failures, claimed = 0, set()
        for path in map(Path, args):
            if path.suffix in SOURCES:
                failures += check(root, path, (flags, names), claimed)
        # Only a whole-tree run sees every comment, so only it can call an entry unused.
        if whole_tree:
            failures += stale(allow_list.relative_to(root), entries, claimed)
        return int(failures > 0)
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        print(f"comment-claims: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
