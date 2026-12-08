#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Run clang-tidy with warnings as errors over every in-tree unit of a compile database.

Units outside the repository (meson subprojects, generated sources under the
build tree) are skipped. The check fails when a database is missing, lists no
in-tree unit, or clang-tidy reports any finding.

Usage:
    run.py BUILD_DIR [BUILD_DIR ...]
"""

import contextlib
import json
import os
import signal
import subprocess
import sys

# The whole CI step takes about 33 s; a hung clang-tidy fails here, not at the 20-minute job limit.
TIDY_TIMEOUT_S = 300
# SIGKILL needs no cooperation; this only bounds the reap of the killed group leader.
REAP_TIMEOUT_S = 10


def kill_group(proc: subprocess.Popen) -> None:
    """SIGKILL the session-leader child's whole group, then reap the leader within REAP_TIMEOUT_S."""
    # start_new_session made the group id the child pid; > 1 keeps init and "all" out of reach.
    # Popen.wait's Ctrl-C grace can reap a leader that exits at once; its group is then empty.
    with contextlib.suppress(ProcessLookupError):
        if hasattr(os, "killpg") and proc.pid > 1:
            os.killpg(proc.pid, signal.SIGKILL)
        else:
            proc.kill()
    proc.wait(timeout=REAP_TIMEOUT_S)


def run_tidy(cmd: list[str]) -> int:
    """Run cmd as a session leader; on timeout or interrupt kill its group (wrapper and native child), re-raise."""
    # Fixed argv, no shell: clang-tidy plus the in-tree units read from the compile database.
    # No with-block: Popen.__exit__ waits without a deadline.
    proc = subprocess.Popen(cmd, start_new_session=True)  # noqa: S603  # nosec B603
    try:
        return proc.wait(timeout=TIDY_TIMEOUT_S)
    except (subprocess.TimeoutExpired, KeyboardInterrupt):
        # The new session hides clang-tidy from the terminal's Ctrl-C, so the runner stops the group itself.
        kill_group(proc)
        raise


def in_tree_units(build_dir: str, root: str) -> list[str]:
    with open(os.path.join(build_dir, "compile_commands.json"), encoding="utf-8") as db_file:
        entries = json.load(db_file)
    units = []
    for entry in entries:
        path = os.path.normpath(os.path.join(entry["directory"], entry["file"]))
        rel = os.path.relpath(path, root)
        if rel.startswith("..") or rel.startswith(build_dir.rstrip("/") + os.sep):
            continue
        if rel not in units:
            units.append(rel)
    return units


def main(argv: list[str]) -> int:
    """Check every build dir's in-tree units; return 0 only when each clang-tidy run is clean."""
    if not argv:
        print("usage: run.py BUILD_DIR [BUILD_DIR ...]", file=sys.stderr)
        return 2
    root = os.getcwd()
    for build_dir in argv:
        units = in_tree_units(build_dir, root)
        if not units:
            print(f"clang-tidy: {build_dir}: no in-tree unit in the compile database", file=sys.stderr)
            return 1
        cmd = ["clang-tidy", "-p", build_dir, "--warnings-as-errors=*", *units]
        try:
            returncode = run_tidy(cmd)
        except subprocess.TimeoutExpired:
            print(f"clang-tidy: {build_dir}: no result after {TIDY_TIMEOUT_S} s", file=sys.stderr)
            return 1
        if returncode != 0:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
