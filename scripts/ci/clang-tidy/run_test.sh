#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
#
# scripts/ci/clang-tidy/run_test.sh — planted cases for run.py: a clean and a
# failing clang-tidy keep their verdicts, and a hung one fails on the timeout
# or stops on Ctrl-C with its native child killed too (the pinned wheel is a
# wrapper that starts the native binary as a child process).

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
readonly repo_root
run_py="${1:-$repo_root/scripts/ci/clang-tidy/run.py}"
readonly run_py

# Physical path: run.py compares units against os.getcwd(), which resolves symlinks in TMPDIR.
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-tidy-run-test.XXXXXX")"
work_dir="$(cd "$work_dir" && pwd -P)"
readonly work_dir
pid_file="$work_dir/native.pid"
readonly pid_file
trap 'rm -rf "$work_dir"' EXIT

# A fake clang-tidy shaped like the wheel: a Python wrapper whose native
# child does the work; FAKE_TIDY_MODE is an exit code, "hang", or "lone"
# (a wrapper without a child that waits alone and records its own pid).
mkdir -p "$work_dir/bin" "$work_dir/tree/build"
cat >"$work_dir/bin/clang-tidy" <<'EOF'
#!/usr/bin/env python3
import os
import subprocess
import sys
import time

mode = os.environ["FAKE_TIDY_MODE"]
if mode == "lone":
    with open(os.environ["FAKE_TIDY_PIDFILE"], "w", encoding="utf-8") as pid_out:
        pid_out.write(str(os.getpid()))
    time.sleep(60)
    sys.exit(0)
if mode != "hang":
    sys.exit(int(mode))
native = subprocess.Popen(["sleep", "60"])
with open(os.environ["FAKE_TIDY_PIDFILE"], "w", encoding="utf-8") as pid_out:
    pid_out.write(str(native.pid))
sys.exit(native.wait())
EOF
chmod +x "$work_dir/bin/clang-tidy"
printf 'int main(void) { return 0; }\n' >"$work_dir/tree/a.c"
printf '[{"directory": "%s", "file": "a.c"}]\n' "$work_dir/tree" >"$work_dir/tree/build/compile_commands.json"

# Loads run.py with the timeout from TIDY_TIMEOUT; a background job of a
# non-interactive shell starts with SIGINT ignored, so restore Ctrl-C.
cat >"$work_dir/load.py" <<'EOF'
import importlib.util
import os
import signal
import sys

signal.signal(signal.SIGINT, signal.default_int_handler)
spec = importlib.util.spec_from_file_location("tidy_run", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
module.TIDY_TIMEOUT_S = int(os.environ["TIDY_TIMEOUT"])
sys.exit(module.main(sys.argv[2:]))
EOF

# start_run MODE TIMEOUT: exec run.py over the fake tree; output goes to files, because
# a surviving child holding a $(...) pipe would hide the leak.
start_run() {
  cd "$work_dir/tree"
  PATH="$work_dir/bin:$PATH" FAKE_TIDY_MODE="$1" FAKE_TIDY_PIDFILE="$pid_file" \
    TIDY_TIMEOUT="$2" exec python3 -B "$work_dir/load.py" "$run_py" build \
    >"$work_dir/stdout" 2>"$work_dir/stderr"
}

# run_with MODE: run.py with a 1 s timeout in a subshell; prints its exit code.
run_with() {
  local rc=0
  (start_run "$1" 1) || rc=$?
  echo "$rc"
}

# wait_gone PID: prints gone once PID no longer exists (a killed child is reaped by
# its new parent), else alive after 5 s.
wait_gone() {
  local _
  for _ in $(seq 50); do
    if ! kill -0 "$1" 2>/dev/null; then
      echo gone
      return 0
    fi
    sleep 0.1
  done
  echo alive
}

# native_state: gone, alive or missing for the fake's native child; kills a leak.
native_state() {
  local state=missing
  if [ -s "$pid_file" ]; then state="$(wait_gone "$(cat "$pid_file")")"; fi
  if [ "$state" = alive ]; then
    kill -9 "$(cat "$pid_file")" 2>/dev/null || echo "native child exited before the cleanup kill" >&2
  fi
  echo "$state"
}

fail=0
# expect NAME GOT WANT: prints ok or FAIL for one case; a mismatch sets fail=1.
expect() {
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected $3, got $2"
    fail=1
  fi
}

expect "clean clang-tidy passes" "$(run_with 0)" 0
expect "finding fails" "$(run_with 3)" 1
expect "hung clang-tidy fails" "$(run_with hang)" 1
if grep -q 'no result after 1 s' "$work_dir/stderr"; then
  echo "ok   hung clang-tidy names the timeout"
else
  echo "FAIL hung clang-tidy names the timeout"
  fail=1
fi
expect "native child is killed on timeout" "$(native_state)" gone

# Ctrl-C while clang-tidy hangs: the new session keeps the terminal's SIGINT
# from the child, so run.py must stop the group itself.
rm -f "$pid_file"
(start_run hang 30) &
runner=$!
started=no
for _ in $(seq 50); do
  if [ -s "$pid_file" ]; then
    started=yes
    break
  fi
  sleep 0.1
done
expect "hung clang-tidy starts before the interrupt" "$started" yes
kill -INT "$runner"
runner_state="$(wait_gone "$runner")"
expect "run.py exits on Ctrl-C" "$runner_state" gone
if [ "$runner_state" = alive ]; then
  kill -9 "$runner" 2>/dev/null || echo "run.py exited before the cleanup kill" >&2
fi
runner_rc=0
wait "$runner" || runner_rc=$?
echo "     run.py exit status on Ctrl-C: $runner_rc"
expect "native child is killed on Ctrl-C" "$(native_state)" gone

# Ctrl-C while the only process of the group exits at once: Popen.wait's
# grace period reaps it, so the group is empty when run.py kills it, and the
# interrupt must still end run.py (status 130), not a ProcessLookupError.
rm -f "$pid_file"
(start_run lone 30) &
runner=$!
started=no
for _ in $(seq 50); do
  if [ -s "$pid_file" ]; then
    started=yes
    break
  fi
  sleep 0.1
done
expect "lone clang-tidy starts before the interrupt" "$started" yes
kill -INT "$runner"
kill -TERM "$(cat "$pid_file")" 2>/dev/null || echo "lone clang-tidy exited before SIGTERM" >&2
runner_state="$(wait_gone "$runner")"
if [ "$runner_state" = alive ]; then
  kill -9 "$runner" 2>/dev/null || echo "run.py exited before the cleanup kill" >&2
fi
runner_rc=0
wait "$runner" || runner_rc=$?
expect "Ctrl-C with an empty group ends run.py as an interrupt" "$runner_rc" 130
if grep -q ProcessLookupError "$work_dir/stderr"; then
  echo "FAIL Ctrl-C with an empty group raises no ProcessLookupError"
  fail=1
else
  echo "ok   Ctrl-C with an empty group raises no ProcessLookupError"
fi

exit "$fail"
