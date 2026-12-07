#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
#
# scripts/ci/clang-tidy/run_test.sh — planted cases for run.py: a clean and a
# failing clang-tidy keep their verdicts, and a hung one fails on the timeout
# with its native child killed too (the pinned wheel is a wrapper that starts
# the native binary as a child process).

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
readonly repo_root
run_py="${1:-$repo_root/scripts/ci/clang-tidy/run.py}"
readonly run_py

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-tidy-run-test.XXXXXX")"
readonly work_dir
pid_file="$work_dir/native.pid"
readonly pid_file
trap 'rm -rf "$work_dir"' EXIT

# A fake clang-tidy shaped like the wheel: a Python wrapper whose native
# child does the work; FAKE_TIDY_MODE is an exit code or "hang".
mkdir -p "$work_dir/bin" "$work_dir/tree/build"
cat >"$work_dir/bin/clang-tidy" <<'EOF'
#!/usr/bin/env python3
import os
import subprocess
import sys

mode = os.environ["FAKE_TIDY_MODE"]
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

# run_with MODE: run.py over the fake tree with a 1 s timeout; prints its exit code.
# Output goes to files: a surviving child holding the $(...) pipe would hide the leak.
run_with() {
  local rc=0
  (
    cd "$work_dir/tree" && PATH="$work_dir/bin:$PATH" FAKE_TIDY_MODE="$1" \
      FAKE_TIDY_PIDFILE="$pid_file" python3 -B - "$run_py" build <<'EOF'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("tidy_run", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
module.TIDY_TIMEOUT_S = 1
sys.exit(module.main(sys.argv[2:]))
EOF
  ) >"$work_dir/stdout" 2>"$work_dir/stderr" || rc=$?
  echo "$rc"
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

# A killed child is reaped by its new parent; give that up to 5 s.
native_state=missing
if [ -s "$pid_file" ]; then
  native_state=alive
  for _ in $(seq 50); do
    if ! kill -0 "$(cat "$pid_file")" 2>/dev/null; then
      native_state=gone
      break
    fi
    sleep 0.1
  done
fi
expect "native child is killed on timeout" "$native_state" gone
# A leaked child (the failing case) must not outlive the test.
if [ "$native_state" = alive ]; then
  kill -9 "$(cat "$pid_file")" 2>/dev/null || echo "native child exited before the cleanup kill" >&2
fi

exit "$fail"
