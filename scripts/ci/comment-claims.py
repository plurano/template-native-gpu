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
from dataclasses import dataclass, field
from pathlib import Path

YAML = {".yml", ".yaml"}
SOURCES = YAML | {".py", ".sh"}
ENDINGS = (
    ".sh", ".py", ".yml", ".yaml", ".json", ".toml", ".txt", ".md",
    ".c", ".h", ".cpp", ".cu", ".comp", ".build", ".patch",
)
# YAML opens a quoted scalar only where a value starts; a quote inside plain text is literal.
YAML_STARTS = frozenset(":-[{")
# Bash starts a new word after a blank or an unquoted control operator, so a hash there opens a comment.
SHELL_BREAKS = frozenset("|&;()<>")
FLAG = re.compile(r"(?<![\w-])--[a-z][a-z0-9-]*(?![\w-])")
NAME = re.compile(r"\b[A-Z][A-Z0-9_]*\b")
ENV = re.compile(r"\$\{?([A-Z][A-Z0-9_]*)\b\}?|\b([A-Z][A-Z0-9_]*)=")
# A block scalar header such as "run: |", "- key: >-" or "- |"; its deeper lines are data, not YAML comments.
BLOCK = re.compile(r"(\s*(?:-\s+)?)(?:(['\"]?)([\w.-]+)\2:\s+)?[|>][-+0-9]*")
# A here-document starts at an unquoted << (not <<<) and ends at a line holding only its delimiter word.
HEREDOC = re.compile(r"<<(-?)[ \t]*")
# One piece of a shell word: single-quoted, double-quoted, backslash-escaped or plain text.
WORD_PART = re.compile(r"'([^']*)'|\"((?:[^\"\\]|\\.)*)\"|\\(.)|([^\s'\"\\<>|&;()]+)")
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


def starts_value(line: str, index: int, yaml: bool, boundary: bool, flow: int = 0) -> bool:
    """Tell whether a quote, or in YAML a [ or {, at index starts a value rather than sitting in plain text."""
    if not yaml:
        return True
    before = line[:index].rstrip()
    # Inside a [ ] or { } flow collection a value may follow [, { or a comma with no blank;
    # in block text a comma is plain scalar text.
    if flow > 0 and before and before[-1] in "[{,":
        return True
    return boundary and (not before or before[-1] in YAML_STARTS)


@dataclass
class Lexer:
    """Quote and arithmetic state of shell or YAML text, carried from line to line."""

    yaml: bool
    quote: str = ""
    ansi: bool = False
    arithmetic: int = 0
    # Open [ and { of YAML flow collections, carried across lines like the quote.
    flow: int = 0
    # Open parentheses of each "$( )" entered from double quotes; the quote resumes at its closing ).
    nested: list[int] = field(default_factory=list)

    def split(self, line: str) -> tuple[str, str | None, list[tuple[str, bool]]]:
        """Split code from a comment outside quotes at a word boundary; list here-documents opened."""
        escaped, boundary, opened = False, True, []
        breaks = frozenset() if self.yaml else SHELL_BREAKS
        for index, char in enumerate(line):
            literal = escaped
            if escaped:
                escaped = False
            elif char == "\\" and (self.quote == '"' or self.ansi or not (self.quote or self.yaml)):
                escaped = True
            elif self.yaml and self.quote == "'" and line.startswith("''", index):
                escaped = True  # YAML writes a quote inside single-quoted text as ''.
            elif self.quote:
                self.in_quote(line, index)
            elif char == "#" and boundary:
                return line[:index], line[index + 1:], opened
            else:
                self.code(line, index, boundary, opened)
            # An escaped blank or operator joins words in shell, so only an unescaped one starts a new word.
            boundary = (char.isspace() or char in breaks) and not (self.quote or literal)
        return line, None, opened

    def in_quote(self, line: str, index: int) -> None:
        """End the quote, or enter a "$( )" command inside double quotes, which bash reads as code."""
        if line[index] == self.quote:
            self.quote, self.ansi = "", False
        elif not self.yaml and self.quote == '"' and line.startswith("$(", index) and not line.startswith("$((", index):
            self.quote = ""
            self.nested.append(-1)

    def parenthesis(self, char: str) -> None:
        """Count parentheses inside a quoted "$( )" and resume the double quote at its end."""
        self.nested[-1] += 1 if char == "(" else -1
        if self.nested[-1] < 0:
            self.nested.pop()
            self.quote = '"'

    def code(self, line: str, index: int, boundary: bool, opened: list[tuple[str, bool]]) -> None:
        """Track quotes, (( )) arithmetic and here-documents in unquoted text."""
        char, previous = line[index], line[index - 1 : index]
        if char in "'\"" and starts_value(line, index, self.yaml, boundary, self.flow):
            self.quote = char
            # Bash $'...' text takes backslash escapes, so \' there does not end it.
            self.ansi = not self.yaml and char == "'" and previous == "$"
        elif self.yaml:
            if char in "[{" and starts_value(line, index, True, boundary, self.flow):
                self.flow += 1
            elif char in "]}" and self.flow:
                self.flow -= 1
        elif line.startswith("((", index) and previous != "(":
            self.arithmetic += 1
        elif line.startswith("))", index) and previous != ")" and self.arithmetic:
            self.arithmetic -= 1
        elif self.nested and char in "()":
            self.parenthesis(char)
        elif previous != "<" and not self.arithmetic and (match := HEREDOC.match(line, index)):
            if (delimiter := heredoc_word(line, match.end())) is not None:
                opened.append((delimiter, match[1] == "-"))


def heredoc_word(line: str, start: int) -> str | None:
    """Read the delimiter as one shell word with its quotes removed, as bash does; None when none follows."""
    word, index = [], start
    while index < len(line) and (part := WORD_PART.match(line, index)):
        if part[2] is not None:
            # Inside double quotes bash drops a backslash only before ", \, $ and a backtick.
            word.append(re.sub(r"\\([\"\\$`])", r"\1", part[2]))
        else:
            word.append(part[1] or part[3] or part[4] or "")
        index = part.end()
    return "".join(word) if index > start else None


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


@dataclass
class Shell:
    """Shell reading state across lines: lexer state, open here-documents and a block margin."""

    lexer: Lexer = field(default_factory=lambda: Lexer(yaml=False))
    pending: list[tuple[str, bool]] = field(default_factory=list)
    margin: int | None = None

    def read(self, line: str) -> tuple[str, str | None]:
        """Keep here-document bodies and multi-line strings as text, not comments."""
        if self.pending:
            delimiter, strip_tabs = self.pending[0]
            text = line[self.margin or 0 :]
            if (text.lstrip("\t") if strip_tabs else text) == delimiter:
                self.pending.pop(0)
            return line, None
        before, comment, self.pending = self.lexer.split(line)
        return before, comment

    def close(self, path: Path) -> None:
        """Refuse a here-document that never ends, as it would hide every later comment."""
        if self.pending:
            raise ValueError(f"{path}: here-document '{self.pending[0][0]}' never ends")


def shell_lines(path: Path, lines: list[str]) -> list[tuple[str, str | None]]:
    """Read a shell file line by line with its state carried across lines."""
    shell = Shell()
    pairs = [shell.read(line) for line in lines]
    shell.close(path)
    return pairs


def yaml_lines(path: Path, lines: list[str]) -> list[tuple[str, str | None]]:
    """Read block scalars as data, except a run block, which is read as shell."""
    pairs: list[tuple[str, str | None]] = []
    indent, lexer, shell = -1, Lexer(yaml=True), None
    for line in lines:
        depth = len(line) - len(line.lstrip())
        if indent >= 0 and (not line.strip() or depth > indent):
            if shell and shell.margin is None and line.strip():
                shell.margin = depth
            pairs.append(shell.read(line) if shell else (line, None))
            continue
        if shell:
            shell.close(path)
        before, comment, _ = lexer.split(line)
        block = BLOCK.fullmatch(before.rstrip())
        # A keyed block ends at its key column, a bare "- |" item at its dash column.
        indent = (len(block[1]) if block[3] else len(block[1]) - len(block[1].lstrip())) if block else -1
        shell = Shell() if block and block[3] == "run" else None
        pairs.append((before, comment))
    if shell:
        shell.close(path)
    return pairs


def source(path: Path) -> tuple[str, list[tuple[int, str]]]:
    """Keep the code before an inline comment so a claim cannot back itself."""
    text = path.read_text(encoding="utf-8")
    # Split on newline only, as the tokenizer counts rows; splitlines also breaks at form feeds.
    # The final newline ends the last line and opens none, so an empty here-document delimiter cannot match after it.
    lines = [line.rstrip("\r") for line in text.removesuffix("\n").split("\n")]
    if path.suffix == ".py":
        pairs = python_lines(path, text, lines)
    elif path.suffix == ".sh":
        pairs = shell_lines(path, lines)
    else:
        pairs = yaml_lines(path, lines)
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
