#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly repo_root
check="$repo_root/scripts/ci/comment-claims.py"
readonly check
python="$(python3 -c 'import sys; print(sys.executable)')"
readonly python

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-comment-claims.XXXXXX")"
readonly work_dir
trap 'rm -rf "$work_dir"' EXIT
cd "$work_dir"

# A hook can point Git at the caller's index even after changing directory.
unset "${!GIT_@}"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q
mkdir -p scripts/ci .github/workflows .config changelog.d
file=scripts/ci/sample.sh
allow=.config/comment-claims.txt
touch "$file" "$allow"
git add "$file"

expect_rc() {
  local want="$1" expected="$2" output status=0
  shift 2
  output="$("$python" "$check" "$@" 2>&1)" || status=$?
  if [[ $status -ne $want || "$output" != "$expected" ]]; then
    printf 'expected rc %d and %q, got rc %d and %q\n' "$want" "$expected" "$status" "$output" >&2
    exit 1
  fi
}

printf '%s\n' 'tool --no-such-flag-extra' "# Try \`--no-such-flag\`." >"$file"
expect_rc 1 "$file:2: flag '--no-such-flag' not found"
printf '%s\n' 'tool --no-such-flag=value' >>"$file"
expect_rc 0 '' "$file"

printf '%s\n' '# See ./missing.sh' >"$file"
expect_rc 1 "$file:1: path './missing.sh' not found" "$file"
printf '%s\n' '# See ../missing.sh' >"$file"
expect_rc 1 "$file:1: path '../missing.sh' not found" "$file"
printf '%s\n' '# See (scripts/ci/missing.sh).' >"$file"
expect_rc 1 "$file:1: path 'scripts/ci/missing.sh' not found" "$file"
touch scripts/ci/missing.sh
expect_rc 0 '' "$file"
mkdir scripts/ci/data
touch scripts/ci/data/input.json
printf '%s\n' '# See "./data/input.json", https://example.org/a/b.md.' >>"$file"
expect_rc 0 '' "$file"

printf '%s\n' '# Include CL/cl.h' '# Read changelog.d/<section>/*.md' \
  "# See scripts/*.sh scripts/?.sh scripts/<name>.sh scripts/{a,b}.sh scripts/\$name.sh" \
  '# See <scripts/example.sh> {scripts/example.sh} scripts/example.sh?' >"$file"
expect_rc 0 '' "$file"

printf '%s\n' "echo \$NO_SUCH_VAR_SUFFIX" "# Read \$NO_SUCH_VAR" >"$file"
expect_rc 1 "$file:2: env 'NO_SUCH_VAR' not found" "$file"
printf '%s\n' "echo \$NO_SUCH_VAR" >>"$file"
expect_rc 0 '' "$file"

printf '%s %s\n' 'true' "# --outside \${FROM_JOB} TOOL_VAR=1" >"$file"
printf '%s\n' '# FROM_JOB' >.github/workflows/job.yaml
expect_rc 1 "$file:1: flag '--outside' not found
$file:1: env 'FROM_JOB' not found
$file:1: env 'TOOL_VAR' not found" "$file"
printf '%s\n' 'flag: --outside # tool: example option' 'env: TOOL_VAR # tool: example setting' >"$allow"
expect_rc 1 "$file:1: env 'FROM_JOB' not found" "$file"
printf '%s\n' 'env:' '  FROM_JOB: value' >.github/workflows/job.yaml
expect_rc 0 '' "$file"

printf '%s\n' '#!tool --ignored' '# SPDX-''License-Identifier: --ignored' 'echo value#--ignored' >"$file"
printf '%s\n' '# --untracked' >scripts/ci/extra.py
expect_rc 1 ".config/comment-claims.txt: allow-list entry '--outside' is named by no comment
.config/comment-claims.txt: allow-list entry 'TOOL_VAR' is named by no comment"
printf '%s\n' '# Run --outside with TOOL_VAR=1' >>"$file"
touch scripts/ci/gone.sh
git add scripts/ci/gone.sh
rm scripts/ci/gone.sh
expect_rc 0 ''
expect_rc 1 "scripts/ci/extra.py:1: flag '--untracked' not found" scripts/ci/extra.py
printf '%s\n' '# --first MISSING=1' >.github/check.yml
git add .github/check.yml
expect_rc 1 ".github/check.yml:1: flag '--first' not found
.github/check.yml:1: env 'MISSING' not found"

printf '%s\n' 'value = 0# --tight-probe' >scripts/ci/extra.py
expect_rc 1 "scripts/ci/extra.py:1: flag '--tight-probe' not found" scripts/ci/extra.py
printf '%s\n' 'print("value # --quoted-probe")' "print('a # B_PROBE=1')" >scripts/ci/extra.py
expect_rc 0 '' scripts/ci/extra.py
printf '%s\n' "echo \"a # --quoted-probe\" 'b # \$Q_PROBE'" 'echo a\ #\ --escaped-probe' >scripts/ci/quoted.sh
expect_rc 0 '' scripts/ci/quoted.sh
printf '%s\n' 'name: "a # --quoted-probe"' "other: 'it''s # --quoted-probe'" 'plain: it'\''s # --real-probe' >.github/quoted.yml
printf '%s\n' 'later: foo "bar # --plain-probe' "subst: \"\$(echo # --yaml-literal)\"" >>.github/quoted.yml
expect_rc 1 ".github/quoted.yml:3: flag '--real-probe' not found
.github/quoted.yml:4: flag '--plain-probe' not found" .github/quoted.yml
printf '%s\n' "doubled: 'it''s # --doubled-text'" '"script": |' '  a # --quoted-key-text' "'run': |" '  true # --quoted-run' \
  >.github/keys.yml
expect_rc 1 ".github/keys.yml:5: flag '--quoted-run' not found" .github/keys.yml
printf '%s\n' 'name: foo, "bar # --comma-probe' 'flow: [a, "b # --flow-text"]' 'map: {k: v, w: "x # --map-text"}' \
  'multi: [a,' '  "b # --multi-flow-text"]' 'after: x, y # --after-flow' 'nest: [a,[b,"c # --nest-text"],{d: "e # --brace-text"}]' \
  'open: a[ b' 'quoted: echo "{"' 'later: foo, "bar # --stray-probe' >.github/comma.yml
expect_rc 1 ".github/comma.yml:1: flag '--comma-probe' not found
.github/comma.yml:6: flag '--after-flow' not found
.github/comma.yml:10: flag '--stray-probe' not found" .github/comma.yml
printf '%s\n' 'text: >' '  # --folded-text' 'steps:' '  - run: |' '      true;# --run-probe' \
  '      echo "# --run-string"' "    name: it's # --after-block" >.github/block.yml
expect_rc 1 ".github/block.yml:5: flag '--run-probe' not found
.github/block.yml:7: flag '--after-block' not found" .github/block.yml
printf '%s\n' "echo \$'a\\'' # --ansi-probe" "echo \$'b # --ansi-text'" >scripts/ci/ansi.sh
expect_rc 1 "scripts/ci/ansi.sh:1: flag '--ansi-probe' not found" scripts/ci/ansi.sh
printf '%s\n' 'true;# --semicolon-probe' 'true&&# --and-probe' 'echo a\;#--escaped-probe' >scripts/ci/operator.sh
expect_rc 1 "scripts/ci/operator.sh:1: flag '--semicolon-probe' not found
scripts/ci/operator.sh:2: flag '--and-probe' not found" scripts/ci/operator.sh

printf '%s\n' "cat <<'EOF' >out.txt; echo \$((1 << 2))" '# --heredoc-text' 'EOF' '# --after-heredoc' \
  'cat <<-END' $'\t# --tab-heredoc-text' $'\tEND' >scripts/ci/heredoc.sh
expect_rc 1 "scripts/ci/heredoc.sh:4: flag '--after-heredoc' not found" scripts/ci/heredoc.sh
printf '%s\n' 'cat <<E"OF"' '# --split-text' 'EOF' '# --after-split' >scripts/ci/split.sh
expect_rc 1 "scripts/ci/split.sh:4: flag '--after-split' not found" scripts/ci/split.sh
printf '%s\n' 'cat <<"E\qF"' '# --kept-text' 'E\qF' 'cat <<"A\"B"' '# --escaped-text' 'A"B' '# --after-kept' >scripts/ci/kept.sh
expect_rc 1 "scripts/ci/kept.sh:7: flag '--after-kept' not found" scripts/ci/kept.sh
printf '%s\n' "cat <<''" '# --empty-text' '' '# --after-empty' >scripts/ci/empty.sh
expect_rc 1 "scripts/ci/empty.sh:4: flag '--after-empty' not found" scripts/ci/empty.sh
printf '%s\n' "cat <<''" '# --eof-text' >scripts/ci/eof.sh
expect_rc 2 "comment-claims: scripts/ci/eof.sh: here-document '' never ends" scripts/ci/eof.sh
rm scripts/ci/eof.sh

printf '%s\n' "x=\$((1 << n))" '# --after-shift' 'echo "<<EOF"' '# --after-quoted' >scripts/ci/shift.sh
expect_rc 1 "scripts/ci/shift.sh:2: flag '--after-shift' not found
scripts/ci/shift.sh:4: flag '--after-quoted' not found" scripts/ci/shift.sh
printf '%s\n' 'cat <<EOF' '# --open-heredoc' >scripts/ci/open.sh
expect_rc 2 "comment-claims: scripts/ci/open.sh: here-document 'EOF' never ends" scripts/ci/open.sh
rm scripts/ci/open.sh

printf '%s\n' 'echo "line one' '# --multi-string text' 'end"' '# --after-multi' >scripts/ci/multi.sh
expect_rc 1 "scripts/ci/multi.sh:4: flag '--after-multi' not found" scripts/ci/multi.sh
printf '%s\n' 'k: "multi' '  # --yml-multi"' 'seq:' '  - |' '    # --seq-block' 'jobs:' '  - run: |' \
  '      cat <<EOF' '      # --yheredoc' '      EOF' '      true # --after-yheredoc' >.github/multi.yml
expect_rc 1 ".github/multi.yml:11: flag '--after-yheredoc' not found" .github/multi.yml
printf '%s\n' 'steps:' '  - run: |' '      cat <<EOF' '      # --open' 'next: x' >.github/open.yml
expect_rc 2 "comment-claims: .github/open.yml: here-document 'EOF' never ends" .github/open.yml
rm .github/open.yml

printf '%s\n' 'cat <<EOF-END' '# --dash-word' 'EOF-END' "echo '(('; cat <<EOF" '# --data-only' 'EOF' \
  'echo "line one' '<<EOF' 'end"' "echo \$'a" "x\\'; # --in-ansi" "' # --after-ansi" >scripts/ci/lexer.sh
printf '%s\n' "echo \"\$(echo hi # --sub-probe" ')" # --after-sub' "echo \"\$((1 + 2)) # --arith-text\"" >>scripts/ci/lexer.sh
expect_rc 1 "scripts/ci/lexer.sh:12: flag '--after-ansi' not found
scripts/ci/lexer.sh:13: flag '--sub-probe' not found
scripts/ci/lexer.sh:14: flag '--after-sub' not found" scripts/ci/lexer.sh

printf '%s\n' "# Read \$CC, \${CI}, CI=1 and --x" >scripts/ci/short.sh
expect_rc 1 "scripts/ci/short.sh:1: env 'CC' not found
scripts/ci/short.sh:1: env 'CI' not found
scripts/ci/short.sh:1: env 'CI' not found
scripts/ci/short.sh:1: flag '--x' not found" scripts/ci/short.sh
printf '%s\n' 'flag: --x # tool: short option' 'env: CC # compiler: compiler setting' 'env: CI # runner: CI marker' >>"$allow"
expect_rc 0 '' scripts/ci/short.sh

expect_rc 2 'comment-claims: usage: comment-claims.py [FILE ...]' --unknown
printf '%s\n' 'flag: --outside #   : missing tool' >>"$allow"
expect_rc 2 "comment-claims: $(pwd -P)/$allow:6: expected flag or env entry with tool and reason" "$file"

printf 'comment claim policy tests passed\n'
