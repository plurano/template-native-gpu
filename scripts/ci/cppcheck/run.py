#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Run cppcheck over every compile database, with findings as errors.

The check fails when a database is missing, cppcheck reports any finding not
in .cppcheck-suppressions.txt, or cppcheck runs past its deadline. With
--planted it first proves the setup still catches a planted defect.

Usage:
    run.py [--planted] BUILD_DIR [BUILD_DIR ...]
"""

import json
import os
import subprocess
import sys
import tempfile

# A full run over both databases takes a few seconds; a hung cppcheck fails here, not at the job limit.
CPPCHECK_TIMEOUT_S = 300
CHECKS = "warning,style,performance,portability"
# The shape the dispatch test had: a parse call inside assert(), which NDEBUG would drop.
PLANTED = """#include <assert.h>

static int parse(const char *env, int *idx)
{
    if (!env)
        return 0;
    *idx = 1;
    return 1;
}

int planted(void)
{
    int idx = 0;
    assert(parse("x", &idx) == 1);
    return idx;
}
"""


def cppcheck(database: str, suppressions: str | None) -> subprocess.CompletedProcess:
    """Run cppcheck on one compile database; raise subprocess.TimeoutExpired past the deadline."""
    cmd = [
        "cppcheck",
        f"--project={database}",
        f"--enable={CHECKS}",
        "--inline-suppr",
        "--error-exitcode=1",
        "--std=c11",
        "--quiet",
    ]
    if suppressions:
        cmd.append(f"--suppressions-list={suppressions}")
    # Fixed argv, no shell: cppcheck plus paths this script builds.
    return subprocess.run(  # noqa: S603  # nosec B603
        cmd, capture_output=True, text=True, timeout=CPPCHECK_TIMEOUT_S, check=False
    )


def planted_caught() -> bool:
    """True when cppcheck, with these flags, fails on a file holding a known defect."""
    with tempfile.TemporaryDirectory(prefix="project-cppcheck-planted.") as work:
        source = os.path.join(work, "planted.c")
        with open(source, "w", encoding="utf-8") as out:
            out.write(PLANTED)
        database = os.path.join(work, "compile_commands.json")
        with open(database, "w", encoding="utf-8") as out:
            json.dump([{"directory": work, "file": "planted.c", "arguments": ["cc", "-c", "planted.c"]}], out)
        result = cppcheck(database, None)
    caught = result.returncode != 0 and "assertWithSideEffect" in result.stdout + result.stderr
    if not caught:
        print(f"cppcheck: planted defect not caught (rc {result.returncode})", file=sys.stderr)
    return caught


def check(build_dir: str, suppressions: str) -> int:
    """0 when the build dir's database is clean, 1 on a finding, a missing database or a timeout."""
    database = os.path.join(build_dir, "compile_commands.json")
    if not os.path.isfile(database):
        print(f"cppcheck: {database}: missing", file=sys.stderr)
        return 1
    try:
        result = cppcheck(database, suppressions)
    except subprocess.TimeoutExpired:
        print(f"cppcheck: {build_dir}: no result after {CPPCHECK_TIMEOUT_S} s", file=sys.stderr)
        return 1
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    if result.returncode != 0:
        print(f"cppcheck: {build_dir}: findings (rc {result.returncode})", file=sys.stderr)
        return 1
    print(f"cppcheck: {build_dir}: clean")
    return 0


def main(argv: list[str]) -> int:
    """Check every build dir; with --planted, first require the planted defect to fail."""
    planted = bool(argv) and argv[0] == "--planted"
    build_dirs = argv[1:] if planted else argv
    if not build_dirs:
        print("usage: run.py [--planted] BUILD_DIR [BUILD_DIR ...]", file=sys.stderr)
        return 2
    if planted and not planted_caught():
        return 1
    suppressions = os.path.join(os.getcwd(), ".cppcheck-suppressions.txt")
    failed = [build_dir for build_dir in build_dirs if check(build_dir, suppressions) != 0]
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
