#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly repo_root
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-apt-test.XXXXXX")"
readonly work_dir
trap 'rm -rf "$work_dir"' EXIT

export PATH="$work_dir:$PATH"
export APT_INSTALL_SECONDS=1 APT_INSTALL_ATTEMPTS=4 APT_MIRROR_FILE="$work_dir/mirrors"
export STUB_DIR="$work_dir"
cat >"$work_dir/apt-get" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%d %s\n' "$#" "$*" >>"$STUB_DIR/calls"
case "$1" in
  update)
    if [[ $MODE == update-fail ]]; then exit 31; fi
    if [[ $MODE == shared ]]; then sleep 0.6; fi
    ;;
  install)
    if [[ $2 == --download-only ]]; then
      case "$MODE" in
        recover)
          if [[ ! -f "$STUB_DIR/started" ]]; then
            touch "$STUB_DIR/started" "$STUB_DIR/finished.deb"
            exec sleep 3
          fi
          [[ -f "$STUB_DIR/finished.deb" ]] || exit 32
          cmp "$STUB_DIR/rotated" "$APT_MIRROR_FILE" || exit 34
          ;;
        fail) exit 33 ;;
        stall) exec sleep 3 ;;
        shared) sleep 0.7 ;;
      esac
    elif [[ $MODE == install-fail ]]; then
      sleep 1.2
      exit 42
    fi
    ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$work_dir/apt-get"
[[ $(command -v apt-get) == "$work_dir/apt-get" ]]

# Name the failed case and show what the script printed and which apt-get calls it made.
fail() {
  printf 'FAIL %s: %s\n' "$mode" "$1" >&2
  cat "$work_dir/calls" "$work_dir/out" "$work_dir/err" >&2
  exit 1
}

# Run one planted case: <mode> <expected exit status> <expected apt-get calls> <package>...
run_case() {
  local expected="$2" calls="$3" status=0
  mode="$1"
  shift 3
  : >"$work_dir/calls"
  MODE="$mode" bash "$repo_root/scripts/ci/apt-install.sh" "$@" \
    >"$work_dir/out" 2>"$work_dir/err" || status=$?
  [[ $status == "$expected" ]] || fail "expected status $expected, got $status"
  [[ $(<"$work_dir/calls") == "$calls" ]] || fail "unexpected apt-get calls"
}

# Match one attempt line per <exit status>/<mirror host> argument, in order.
expect_logs() {
  local i pattern
  local -a logs
  mapfile -t logs <"$work_dir/out"
  [[ ${#logs[@]} == "$#" ]] || fail "expected $# attempt logs"
  for ((i = 0; i < ${#logs[@]}; i++)); do
    pattern="^attempt=$((i + 1)) status=${1%/*} seconds=[0-9]+ mirror=https://${1#*/}/$"
    [[ ${logs[i]} =~ $pattern ]] || fail "unexpected log: ${logs[i]}"
    shift
  done
}

readonly install='5 install -y --no-install-recommends clang toolkit'
readonly attempt=$'1 update\n6 install --download-only -y --no-install-recommends clang toolkit'
readonly twice="$attempt"$'\n'"$attempt"
readonly four="$twice"$'\n'"$twice"
readonly success="$attempt"$'\n'"$install"
readonly mirrors="$APT_MIRROR_FILE"
printf 'https://a/\tpriority:1\nhttps://b/\tpriority:2\nhttps://c/\tpriority:3\n' >"$work_dir/original"
printf 'https://b/\tpriority:1\nhttps://c/\tpriority:2\nhttps://a/\tpriority:3\n' >"$work_dir/rotated"

cp "$work_dir/original" "$mirrors"
run_case recover 0 "$twice"$'\n'"$install" clang toolkit
cmp "$work_dir/rotated" "$mirrors" || fail 'wrong mirror rotation'
expect_logs 124/a 0/b

for scenario in fail/33 stall/124; do
  cp "$work_dir/original" "$mirrors"
  run_case "${scenario%/*}" 1 "$four" clang toolkit
  status="${scenario#*/}"
  expect_logs "$status/a" "$status/b" "$status/c" "$status/a"
  grep -q 'failed after 4 attempts' "$work_dir/err" || fail 'missing exhaustion error'
  cmp "$work_dir/rotated" "$mirrors" || fail 'expected four rotations'
done

cp "$work_dir/original" "$mirrors"
APT_INSTALL_SECONDS=150 run_case good 0 "$success" clang toolkit
cmp "$work_dir/original" "$mirrors" || fail 'first success changed mirrors'
run_case install-fail 42 "$success" clang toolkit
printf 'https://c/\tpriority:10\nhttps://b/\tpriority:2\nhttps://a/\tpriority:1\n' >"$mirrors"
APT_INSTALL_ATTEMPTS=1 run_case shared 1 "$attempt" clang toolkit
expect_logs 124/a
cmp "$work_dir/rotated" "$mirrors" || fail 'expected numeric priority order'

rm "$mirrors"
APT_INSTALL_ATTEMPTS=2 run_case update-fail 1 $'1 update\n1 update' clang toolkit
[[ ! -e $mirrors ]] || fail 'created a missing mirror file'
grep -q 'no mirror file' "$work_dir/err" || fail 'missing file not reported'
printf 'https://only/\tpriority:7\n' >"$work_dir/one"
cp "$work_dir/one" "$mirrors"
APT_INSTALL_ATTEMPTS=2 run_case fail 1 "$twice" clang toolkit
cmp "$work_dir/one" "$mirrors" || fail 'changed only mirror'
grep -q 'one mirror' "$work_dir/err" || fail 'single mirror not reported'
printf 'https://a/\tpriority:1\nhttps://b/\tpriority:2 arch:amd64\n' >"$work_dir/unknown"
cp "$work_dir/unknown" "$mirrors"
APT_INSTALL_ATTEMPTS=1 run_case fail 1 "$attempt" clang toolkit
cmp "$work_dir/unknown" "$mirrors" || fail 'rewrote unknown mirror metadata'
grep -q 'unexpected mirror format' "$work_dir/err" || fail 'unsupported format not reported'

for bad in '' 0 -1 1.5 abc 18446744073709551617; do
  APT_INSTALL_SECONDS="$bad" run_case bad-seconds 2 '' clang
  APT_INSTALL_ATTEMPTS="$bad" run_case bad-attempts 2 '' clang
done
APT_INSTALL_SECONDS=151 run_case bad-seconds 2 '' clang
APT_INSTALL_ATTEMPTS=5 run_case bad-attempts 2 '' clang
run_case no-package 2 ''
printf 'apt install tests passed\n'
