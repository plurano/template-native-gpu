#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
#
# scripts/ci/bestpractices-claims_test.sh — planted cases for the release-claim
# check: each stale claim must be refused, the repository's own file accepted.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly repo_root
check="$repo_root/scripts/ci/bestpractices-claims.py"
readonly check

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-bp-claims-test.XXXXXX")"
readonly work_dir
trap 'rm -rf "$work_dir"' EXIT

# Writes a one-claim .bestpractices.json named $1 whose justification is $2.
plant() {
  local name="$1" text="$2"
  printf '{\n  "release_notes_vulns_status": "Met",\n  "release_notes_vulns_justification": "%s"\n}\n' \
    "$text" >"$work_dir/$name.json"
}

# Runs the check with tags $3 on file $4; fails unless rc is $1 and output holds $2.
expect_rc() {
  local want="$1" needle="$2" tags="$3" file="$4" output status=0
  set +e
  output="$(python3 "$check" --tags "$tags" "$file" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne $want ]]; then
    printf 'expected rc %d for %s with tags %s, got %d:\n%s\n' "$want" "$file" "$tags" "$status" "$output" >&2
    exit 1
  fi
  if [[ "$output" != *"$needle"* ]]; then
    printf 'expected output for %s to contain %q, got:\n%s\n' "$file" "$needle" "$output" >&2
    exit 1
  fi
}

# The stale text that shipped once: no release, while v0.2.0 existed.
plant no-release 'Nothing was fixed: no release has been published yet.'
expect_rc 1 "but 1 release tag(s) exist" v0.2.0 "$work_dir/no-release.json"
plant not-released 'The project has not yet been released.'
expect_rc 1 "release tag(s) exist" v0.2.0 "$work_dir/not-released.json"
plant only 'v0.2.0 is the only release.'
expect_rc 1 "is the only release; tags: v0.2.0, v0.2.1" v0.2.0,v0.2.1 "$work_dir/only.json"
plant first 'v0.2.1 is the first release.'
expect_rc 1 "lowest tag: v0.2.0" v0.2.0,v0.2.1 "$work_dir/first.json"
plant unknown 'Notes: https://example.org/releases/tag/v0.3.0'
expect_rc 1 "names v0.3.0, which is no tag" v0.2.0 "$work_dir/unknown.json"

plant first-and-only 'v0.2.0 is the first and only release.'
expect_rc 1 "is the only release; tags: v0.2.0, v0.2.1" v0.2.0,v0.2.1 "$work_dir/first-and-only.json"
plant only-is 'The only release is v0.2.0.'
expect_rc 1 "is the only release; tags: v0.2.0, v0.2.1" v0.2.0,v0.2.1 "$work_dir/only-is.json"
plant comma-first 'Nothing fixed since v0.2.1, the first.'
expect_rc 1 "lowest tag: v0.2.0" v0.2.0,v0.2.1 "$work_dir/comma-first.json"

# Unreadable input is rc 2, never a pass: no repository, and a shallow clone without tags.
plant outside 'v0.2.0 is the first.'
set +e
output="$(cd "$work_dir" && GIT_CEILING_DIRECTORIES="$work_dir" python3 "$check" "$work_dir/outside.json" 2>&1)"
status=$?
set -e
if [[ $status -ne 2 || "$output" != *"bestpractices-claims: git "*" exited "* ]]; then
  printf 'expected rc 2 outside a repository, got %d:\n%s\n' "$status" "$output" >&2
  exit 1
fi
# Scratch repository: a caller's signing config must not apply to its throwaway commits and tag.
git -C "$work_dir" init -q origin
git -C "$work_dir/origin" -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -q --allow-empty -m one
git -C "$work_dir/origin" -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -q --allow-empty -m two
git -C "$work_dir/origin" -c tag.gpgSign=false tag v0.2.0 HEAD~1
git -C "$work_dir/origin" -c tag.gpgSign=false tag v0.2.1
# Depth 1 fetches only v0.2.1, so "v0.2.1 is the first and only release" would pass on it.
git clone -q --depth 1 "file://$work_dir/origin" "$work_dir/shallow"
plant shallow-claims 'v0.2.1 is the first and only release.'
cp "$work_dir/shallow-claims.json" "$work_dir/shallow/.bestpractices.json"
set +e
output="$(python3 "$check" "$work_dir/shallow/.bestpractices.json" 2>&1)"
status=$?
set -e
if [[ $status -ne 2 || "$output" != *"is a shallow clone"* ]]; then
  printf 'expected rc 2 on a shallow clone, got %d:\n%s\n' "$status" "$output" >&2
  exit 1
fi

# Accepted: true claims, and wording the patterns must not read as a no-release claim.
plant artifacts 'v0.2.0 is the first and only release; no release artifacts are published yet.'
expect_rc 0 "agree with 1 release tag(s)" v0.2.0 "$work_dir/artifacts.json"
plant none 'No release has been published yet.'
expect_rc 0 "agree with 0 release tag(s)" "" "$work_dir/none.json"
expect_rc 0 "agree with 2 release tag(s)" v0.2.0,v0.2.1 "$repo_root/.bestpractices.json"

printf 'bestpractices claim policy tests passed\n'
