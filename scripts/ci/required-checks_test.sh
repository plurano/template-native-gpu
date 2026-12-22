#!/usr/bin/env bash
# scripts/ci/required-checks_test.sh — negative cases for required-checks.sh.
#
# Each case feeds planted check runs to the judge: defects it must refuse and
# clean sets it must accept.
#
# Usage:
#   scripts/ci/required-checks_test.sh

set -euo pipefail

judge="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/required-checks.sh"
readonly judge
readonly required=$'lint\nbuild'

run() {
  local runs="$1" allowed="$2"
  printf '%s\n' "$runs" | REQUIRED="$required" ALLOWED_SKIPS="$allowed" SELF=agg \
    HEAD_REF="${3:-}" HEAD_REPO="${4:-}" BASE_REPO="${5:-}" RELEASE_HEAD_SKIPS="${6:-}" \
    HEAD_AUTHOR_TYPE="${7:-}" "$judge"
}

expect_pass() {
  local label="$1"
  shift
  if ! run "$@" >/dev/null 2>&1; then
    printf 'FAIL %s: expected pass\n' "$label" >&2
    exit 1
  fi
}

expect_failure() {
  local label="$1" needle="$2" output status=0
  shift 2
  set +e
  output="$(run "$@" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 || "$output" != *"$needle"* ]]; then
    printf 'FAIL %s: expected failure with %q, got status %d:\n%s\n' "$label" "$needle" "$status" "$output" >&2
    exit 1
  fi
}

ok() { printf '{"name":"%s","status":"completed","conclusion":"success"}' "$1"; }
done_as() { printf '{"name":"%s","status":"completed","conclusion":"%s"}' "$1" "$2"; }

clean="$(ok lint)$(ok build)$(ok extra)"

expect_pass clean "$clean" ''
expect_pass 'self still running' "$clean"'{"name":"agg","status":"in_progress","conclusion":null}' ''
expect_pass 'named skip' "$(ok lint)$(ok build)$(done_as gpu skipped)" gpu

expect_failure 'skipped required job' 'lint: completed/skipped' "$(done_as lint skipped)$(ok build)" ''
expect_failure 'skipped unnamed job' 'extra: completed/skipped' "$(ok lint)$(ok build)$(done_as extra skipped)" gpu
expect_failure 'failed job' 'build: completed/failure' "$(ok lint)$(done_as build failure)" ''
expect_failure 'failed job on the skip list' 'gpu: completed/failure' "$clean$(done_as gpu failure)" gpu
expect_failure 'cancelled job' 'extra: completed/cancelled' "$(ok lint)$(ok build)$(done_as extra cancelled)" ''
expect_failure 'neutral job' 'extra: completed/neutral' "$(ok lint)$(ok build)$(done_as extra neutral)" ''
expect_failure 'job still running' 'extra: in_progress/none' "$(ok lint)$(ok build)"'{"name":"extra","status":"in_progress","conclusion":null}' ''
expect_failure 'required job missing' 'build: missing' "$(ok lint)$(ok extra)" ''
expect_failure 'no check runs' 'lint: missing' '' ''

# A re-run in a new check suite leaves the old run listed: only the newest run per name and app counts.
run_id() {
  jq -cn --arg n "$1" --arg a "$2" --arg c "$3" --argjson i "$4" '{name: $n, status: "completed", conclusion: $c, app: $a, id: $i}'
}
base="$(ok lint)$(ok build)"
gha=github-actions
reuse='Licence / REUSE lint'

expect_pass 'superseded failure' "$base$(run_id x "$gha" failure 1)$(run_id x "$gha" success 2)" ''
expect_pass 'superseded failure listed after' "$base$(run_id x "$gha" success 2)$(run_id x "$gha" failure 1)" ''
expect_failure 'newer failure' 'x: completed/failure' "$base$(run_id x "$gha" success 1)$(run_id x "$gha" failure 2)" ''
expect_failure 'same name other app' 'x: completed/failure' "$base$(run_id x a failure 1)$(run_id x b success 2)" ''
expect_failure 'run without id keeps all' 'x: completed/failure' \
  "$base$(done_as x failure)"'{"name":"x","status":"completed","conclusion":"success","id":2}' ''
expect_failure 'newest still running' 'x: in_progress/none' \
  "$base$(run_id x "$gha" success 1)"'{"name":"x","status":"in_progress","conclusion":null,"app":"github-actions","id":2}' ''
expect_pass 'draft stop then ready' \
  "$(run_id lint "$gha" success 10)$(run_id build "$gha" success 11)$(run_id "$reuse" "$gha" failure 1)$(run_id "$reuse" "$gha" success 2)" ''
expect_failure 'newest-run rule keeps required check' 'build: missing' "$(run_id lint "$gha" success 1)$(run_id lint "$gha" success 2)" ''

release_ref=release-please--branches--main--components--project
release_skipped="$(ok lint)$(ok build)$(done_as CodeRabbit skipped)"
release_failed="$(ok lint)$(ok build)$(done_as CodeRabbit failure)"

expect_pass 'release head CodeRabbit skip' "$release_skipped" '' "$release_ref" o/r o/r CodeRabbit Bot
expect_pass 'release head combines skip lists' "$release_skipped$(done_as gpu skipped)" gpu "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'feature head CodeRabbit skip' 'CodeRabbit: completed/skipped' "$release_skipped" '' feat/x o/r o/r CodeRabbit Bot
expect_failure 'push event CodeRabbit skip' 'CodeRabbit: completed/skipped' "$release_skipped" '' '' '' o/r CodeRabbit Bot
expect_failure 'fork release head CodeRabbit skip' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" fork/r o/r CodeRabbit Bot
expect_failure 'prefixed release ref CodeRabbit skip' 'CodeRabbit: completed/skipped' "$release_skipped" '' xrelease-please--main o/r o/r CodeRabbit Bot
expect_failure 'single dash release ref CodeRabbit skip' 'CodeRabbit: completed/skipped' "$release_skipped" '' release-please-main o/r o/r CodeRabbit Bot
expect_failure 'release head CodeRabbit failure' 'CodeRabbit: completed/failure' "$release_failed" '' "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'feature head CodeRabbit failure' 'CodeRabbit: completed/failure' "$release_failed" '' feat/x o/r o/r CodeRabbit Bot
expect_failure 'release head extra skip' 'extra: completed/skipped' "$release_skipped$(done_as extra skipped)" '' "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'release head empty skip list' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r o/r '' Bot
expect_failure 'release head empty repos' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" '' '' CodeRabbit Bot
expect_failure 'release head missing base repo' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r '' CodeRabbit Bot
expect_failure 'release head CodeRabbit cancelled' 'CodeRabbit: completed/cancelled' "$(ok lint)$(ok build)$(done_as CodeRabbit cancelled)" '' "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'release head CodeRabbit neutral' 'CodeRabbit: completed/neutral' "$(ok lint)$(ok build)$(done_as CodeRabbit neutral)" '' "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'release head CodeRabbit running' 'CodeRabbit: in_progress/none' "$(ok lint)$(ok build)"'{"name":"CodeRabbit","status":"in_progress","conclusion":null}' '' "$release_ref" o/r o/r CodeRabbit Bot
expect_failure 'release head User author' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r o/r CodeRabbit User
expect_failure 'release head empty author' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r o/r CodeRabbit ''
expect_failure 'release head lowercase bot author' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r o/r CodeRabbit bot
expect_failure 'release head Bots author' 'CodeRabbit: completed/skipped' "$release_skipped" '' "$release_ref" o/r o/r CodeRabbit Bots

readonly budget_name='Sourcery review' budget_app=sourcery-ai
workflow="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/.github/workflows/required-aggregator.yml"
readonly workflow
# The cases judge the workflow's own regex: exactly one BUDGET_SKIP_TEXT line with a nonempty single-quoted
# value, or the suite fails. Lines are counted first, since $(...) drops a trailing empty duplicate's record.
budget_lines="$(sed -n '/^ *BUDGET_SKIP_TEXT:/p' "$workflow")"
budget_regex="$(printf '%s\n' "$budget_lines" | sed -n "s/^ *BUDGET_SKIP_TEXT: '\\([^']*\\)'\$/\\1/p")"
if [[ "$budget_lines" == *$'\n'* || -z "$budget_regex" ]]; then
  printf 'FAIL workflow BUDGET_SKIP_TEXT: expected one line with a single-quoted value in %s, got:\n%s\n' \
    "$workflow" "$budget_lines" >&2
  exit 1
fi
readonly budget_regex
readonly budget_summary="Sorry @someone, you've used your own review budget of 250,000 diff characters for the last 7 days."
readonly limit_summary='Sourcery has reached its review limit for now, so it did not review this pull request.'
readonly lines_summary="Sorry @someone, Sourcery didn't review this pull request. You've used all 10,000 of your free open source reviewed lines for this month."

# run_budget TEXT RUNS [NAME [APP]]: judge RUNS with the budget skip set to TEXT, NAME and APP (default the workflow's).
run_budget() {
  printf '%s\n' "$2" | REQUIRED="$required" ALLOWED_SKIPS='' SELF=agg BUDGET_SKIP_NAME="${3-$budget_name}" \
    BUDGET_SKIP_APP="${4-$budget_app}" BUDGET_SKIP_TEXT="$1" "$judge"
}

expect_budget() {
  local label="$1" want="$2" needle="$3" output status=0
  shift 3
  set +e
  output="$(run_budget "$@" 2>&1)"
  status=$?
  set -e
  if [[ $want == pass && $status -ne 0 ]] || [[ $want == fail && ($status -eq 0 || "$output" != *"$needle"*) ]]; then
    printf 'FAIL %s: expected %s with %q, got status %d:\n%s\n' "$label" "$want" "$needle" "$status" "$output" >&2
    exit 1
  fi
}

app_run() {
  jq -cn --arg n "$1" --arg a "$2" --arg c "$3" --arg s "$4" '{name: $n, status: "completed", conclusion: $c, app: $a, summary: $s}'
}

budget_skip="$(app_run "$budget_name" "$budget_app" skipped "$budget_summary")"

expect_budget 'budget skip' pass '' "$budget_regex" "$base$budget_skip"
expect_budget 'other Sourcery skip' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" skipped 'Sourcery is not enabled for this repository.')"
expect_budget 'budget skip without summary' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base"'{"name":"Sourcery review","status":"completed","conclusion":"skipped","app":"sourcery-ai","summary":null}'
expect_budget 'monthly budget skip' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" skipped "${budget_summary/7 days/30 days}")"
expect_budget 'Sourcery failure with budget text' fail 'Sourcery review: completed/failure' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" failure "$budget_summary")"
expect_budget 'Sourcery neutral with budget text' fail 'Sourcery review: completed/neutral' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" neutral "$budget_summary")"
expect_budget 'budget text on another check' fail 'extra: completed/skipped' "$budget_regex" \
  "$base$(app_run extra "$budget_app" skipped "$budget_summary")"
expect_budget 'budget text from another app' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" github-actions skipped "$budget_summary")"
expect_budget 'budget skip switched off by empty text' fail 'Sourcery review: completed/skipped' '' "$base$budget_skip"
expect_budget 'review limit skip' pass '' "$budget_regex" "$base$(app_run "$budget_name" "$budget_app" skipped "$limit_summary")"
expect_budget 'review limit text from another app' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" github-actions skipped "$limit_summary")"
expect_budget 'review limit text on another check' fail 'extra: completed/skipped' "$budget_regex" \
  "$base$(app_run extra "$budget_app" skipped "$limit_summary")"
expect_budget 'review limit for today' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" skipped "${limit_summary/for now/for today}")"
expect_budget 'monthly review limit' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" skipped "${limit_summary/its review/its monthly review}")"
expect_budget 'Sourcery failure with review limit text' fail 'Sourcery review: completed/failure' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" failure "$limit_summary")"
expect_budget 'Sourcery neutral with review limit text' fail 'Sourcery review: completed/neutral' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" neutral "$limit_summary")"
expect_budget 'monthly free lines skip' pass '' "$budget_regex" "$base$(app_run "$budget_name" "$budget_app" skipped "$lines_summary")"
expect_budget 'monthly free lines text from another app' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" github-actions skipped "$lines_summary")"
expect_budget 'monthly free lines text on another check' fail 'extra: completed/skipped' "$budget_regex" \
  "$base$(app_run extra "$budget_app" skipped "$lines_summary")"
expect_budget 'free lines for this week' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" skipped "${lines_summary/this month/this week}")"
expect_budget 'Sourcery failure with monthly free lines text' fail 'Sourcery review: completed/failure' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" failure "$lines_summary")"
expect_budget 'Sourcery neutral with monthly free lines text' fail 'Sourcery review: completed/neutral' "$budget_regex" \
  "$base$(app_run "$budget_name" "$budget_app" neutral "$lines_summary")"
# An empty name or app must switch the path off even for a run that carries that empty value.
expect_budget 'budget skip switched off by empty name' fail ': completed/skipped' "$budget_regex" \
  "$base$(app_run '' "$budget_app" skipped "$budget_summary")" ''
expect_budget 'budget skip switched off by empty app' fail 'Sourcery review: completed/skipped' "$budget_regex" \
  "$base$(app_run "$budget_name" '' skipped "$budget_summary")" "$budget_name" ''

set +e
printf '%s\n' "$clean" | REQUIRED='' SELF=agg "$judge" >/dev/null 2>&1
empty_status=$?
printf 'not json\n' | REQUIRED="$required" SELF=agg "$judge" >/dev/null 2>&1
json_status=$?
set -e
if [[ $empty_status -ne 2 ]]; then
  printf 'FAIL empty REQUIRED: expected status 2, got %d\n' "$empty_status" >&2
  exit 1
fi
if [[ $json_status -eq 0 ]]; then
  printf 'FAIL malformed input: expected failure\n' >&2
  exit 1
fi

# Keep keys until duplicate detection because command substitution strips trailing empty values.
workflow_value() {
  local lines quote="${2-}"
  lines="$(sed -n "/^ *$1:/p" "$workflow")" || return 1
  if [[ "$lines" == *$'\n'* ]]; then
    printf 'FAIL workflow duplicate %s in %s\n' "$1" "$workflow" >&2
    return 1
  fi
  printf '%s\n' "$lines" | sed -n "s/^ *$1: $quote\\(.*\\)$quote\$/\\1/p"
}
standin_name="$(workflow_value STANDIN_NEUTRAL_NAME)"
standin_app="$(workflow_value STANDIN_NEUTRAL_APP)"
standin_title="$(workflow_value STANDIN_NEUTRAL_TITLE)"
skip_title="$(workflow_value STANDIN_SKIP_TITLE "'")"
if [[ "$standin_name" != CodeRabbit || "$standin_app" != coderabbitai || "$standin_title" != 'Review rate limited' ]]; then
  printf 'FAIL workflow STANDIN_NEUTRAL_*: got %q %q %q\n' "$standin_name" "$standin_app" "$standin_title" >&2
  exit 1
fi
if [[ "$skip_title" != 'Review skipped: bot user not eligible for review' ]]; then
  printf 'FAIL workflow STANDIN_SKIP_TITLE: got %q\n' "$skip_title" >&2
  exit 1
fi
readonly standin_name standin_app standin_title skip_title
readonly head_ref=9f0360609512984f3ecc8e284fed16bae4fc18c3
readonly standin_ok="review-standin-98-${head_ref:0:9}-a4bcfe14 evidence sha256:0123"

# Locals keep this rule's settings out of the later cases.
test_rereview_limit() {
  local standin_budget_regex summary limit_skip skipped needle conclusion ordinary
  standin_budget_regex="$(workflow_value STANDIN_BUDGET_TEXT "'")"
  if [[ -z "$standin_budget_regex" || "$standin_budget_regex" == *"'"* ]]; then
    printf 'FAIL workflow STANDIN_BUDGET_TEXT: expected a nonempty single-quoted regex in %s\n' "$workflow" >&2
    exit 1
  fi
  local -x BUDGET_SKIP_NAME="$budget_name" BUDGET_SKIP_APP="$budget_app" BUDGET_SKIP_TEXT="$budget_regex"
  local -x STANDIN_BUDGET_TEXT="$standin_budget_regex" REF="$head_ref" STANDIN_STATUS="$standin_ok"
  local -x STANDIN_NEUTRAL_NAME='' STANDIN_NEUTRAL_APP=''
  summary='This pull request has used its 5 automatic re-reviews. Comment'
  limit_skip="$(app_run "$budget_name" "$budget_app" skipped "$summary")"
  skipped="$base$limit_skip"
  needle='Sourcery review: completed/skipped'

  expect_pass 'approved re-review limit' "$skipped" '' feat/x fork/r o/r '' User
  STANDIN_NEUTRAL_NAME="$standin_name" STANDIN_NEUTRAL_APP="$standin_app" \
    expect_pass 'approved re-review limit with CodeRabbit set' "$skipped" ''
  expect_failure 'other re-review count' "$needle" "$base$(app_run "$budget_name" "$budget_app" skipped "${summary/5/50}")" ''
  BUDGET_SKIP_TEXT='' expect_pass 're-review independent of ordinary budget text' "$skipped" ''
  STANDIN_STATUS='' expect_failure 're-review without approval' "$needle" "$skipped" ''
  STANDIN_STATUS="review-standin-98-012345678-a4bcfe14" expect_failure 're-review approval of another head' "$needle" "$skipped" ''
  REF="${head_ref:0:9}" expect_failure 'short re-review SHA' "$needle" "$skipped" ''
  expect_failure 'other re-review app' "$needle" "$base$(app_run "$budget_name" github-actions skipped "$summary")" ''
  expect_failure 'other re-review name' 'extra: completed/skipped' "$base$(app_run extra "$budget_app" skipped "$summary")" ''
  expect_failure 'unfinished re-review skip' 'Sourcery review: in_progress/skipped' "$base${limit_skip/completed/in_progress}" ''
  for conclusion in failure cancelled neutral; do
    expect_failure "re-review text on $conclusion" "$budget_name: completed/$conclusion" \
      "$base$(app_run "$budget_name" "$budget_app" "$conclusion" "$summary")" ''
  done
  expect_failure 'prefixed re-review text' "$needle" "$base$(app_run "$budget_name" "$budget_app" skipped "See $summary")" ''
  expect_failure 'missing re-review period' "$needle" "$base$(app_run "$budget_name" "$budget_app" skipped "${summary/./}")" ''
  expect_failure 'second-line re-review text' "$needle" "$base$(app_run "$budget_name" "$budget_app" skipped $'See\n'"$summary")" ''
  expect_failure 'null re-review summary' "$needle" \
    "$base"'{"name":"Sourcery review","status":"completed","conclusion":"skipped","app":"sourcery-ai","summary":null}' ''
  STANDIN_BUDGET_TEXT='' expect_failure 'disabled re-review text' "$needle" "$skipped" ''
  BUDGET_SKIP_NAME='' expect_failure 'matching empty re-review name' ': completed/skipped' "$base$(app_run '' "$budget_app" skipped "$summary")" ''
  BUDGET_SKIP_APP='' expect_failure 'matching empty re-review app' "$needle" "$base$(app_run "$budget_name" '' skipped "$summary")" ''
  for ordinary in "$budget_summary" "$limit_summary" "$lines_summary"; do
    STANDIN_STATUS='' expect_pass "no approval needed for $ordinary" "$base$(app_run "$budget_name" "$budget_app" skipped "$ordinary")" ''
  done
}
test_rereview_limit

# run_standin STATUS RUNS [TITLE] [REF]: judge RUNS with the stand-in neutral rule on.
run_standin() {
  printf '%s\n' "$2" | REQUIRED="$required" ALLOWED_SKIPS='' SELF=agg STANDIN_NEUTRAL_NAME="$standin_name" \
    STANDIN_NEUTRAL_APP="$standin_app" STANDIN_NEUTRAL_TITLE="${3-$standin_title}" REF="${4-$head_ref}" \
    STANDIN_STATUS="$1" "$judge"
}

# expect_standin LABEL pass|fail NEEDLE STATUS RUNS [TITLE] [REF]: judge with the stand-in rule; a fail must print NEEDLE.
expect_standin() {
  local label="$1" want="$2" needle="$3" output status=0
  shift 3
  set +e
  output="$(run_standin "$@" 2>&1)"
  status=$?
  set -e
  if [[ $want == pass && $status -ne 0 ]] || [[ $want == fail && ($status -eq 0 || "$output" != *"$needle"*) ]]; then
    printf 'FAIL %s: expected %s with %q, got status %d:\n%s\n' "$label" "$want" "$needle" "$status" "$output" >&2
    exit 1
  fi
}

# titled_run NAME APP CONCLUSION TITLE: one completed check run as a JSON line with an output title.
titled_run() {
  jq -cn --arg n "$1" --arg a "$2" --arg c "$3" --arg t "$4" '{name: $n, status: "completed", conclusion: $c, app: $a, title: $t}'
}

limited="$(titled_run CodeRabbit coderabbitai neutral 'Review rate limited')"
readonly limited neutral_needle='CodeRabbit: completed/neutral'
expect_standin 'rate-limited neutral with stand-in' pass '' "$standin_ok" "$base$limited"
expect_standin 'rate-limited neutral, status names only the row' pass '' "review-standin-98-${head_ref:0:9}-a4bcfe14" "$base$limited"
expect_standin 'rate-limited neutral without stand-in' fail "$neutral_needle" '' "$base$limited"
expect_standin 'stand-in of another head' fail "$neutral_needle" "review-standin-98-0123456789-a4bcfe14" "$base$limited"
expect_standin 'stand-in row without agent' fail "$neutral_needle" "review-standin-98-${head_ref:0:9}" "$base$limited"
expect_standin 'stand-in text not at the start' fail "$neutral_needle" "see review-standin-98-${head_ref:0:9}-a4bcfe14" "$base$limited"
expect_standin 'stand-in with a short ref' fail "$neutral_needle" "$standin_ok" "$base$limited" "$standin_title" "${head_ref:0:9}"
expect_standin 'other neutral title' fail "$neutral_needle" "$standin_ok" \
  "$base$(titled_run CodeRabbit coderabbitai neutral 'Review failed')"
expect_standin 'neutral without title' fail "$neutral_needle" "$standin_ok" \
  "$base"'{"name":"CodeRabbit","status":"completed","conclusion":"neutral","app":"coderabbitai"}'
expect_standin 'rate-limited neutral from another app' fail "$neutral_needle" "$standin_ok" \
  "$base$(titled_run CodeRabbit github-actions neutral 'Review rate limited')"
expect_standin 'rate-limited neutral on another check' fail 'extra: completed/neutral' "$standin_ok" \
  "$base$(titled_run extra coderabbitai neutral 'Review rate limited')"
expect_standin 'CodeRabbit failure titled rate limited' fail 'CodeRabbit: completed/failure' "$standin_ok" \
  "$base$(titled_run CodeRabbit coderabbitai failure 'Review rate limited')"
expect_standin 'CodeRabbit skipped titled rate limited' fail 'CodeRabbit: completed/skipped' "$standin_ok" \
  "$base$(titled_run CodeRabbit coderabbitai skipped 'Review rate limited')"
expect_standin 'rule off by empty title' fail "$neutral_needle" "$standin_ok" "$base$limited" ''
expect_standin 'empty title matching an empty rule' fail "$neutral_needle" "$standin_ok" \
  "$base$(titled_run CodeRabbit coderabbitai neutral '')" ''
expect_standin 'stand-in agent id with a tail' fail "$neutral_needle" "review-standin-98-${head_ref:0:9}-a4bcfe14x" "$base$limited"
expect_standin 'stand-in with a longer ref' fail "$neutral_needle" "$standin_ok" "$base$limited" "$standin_title" "${head_ref}0"
expect_standin 'other failure next to a rate-limited neutral' fail 'build: completed/failure' "$standin_ok" \
  "$(ok lint)$(titled_run build github-actions failure x)$limited"

(
  export STANDIN_NEUTRAL_NAME="$standin_name" STANDIN_NEUTRAL_APP="$standin_app" STANDIN_NEUTRAL_TITLE="$standin_title"
  export STANDIN_SKIP_TITLE="$skip_title" REF="$head_ref" STANDIN_STATUS="$standin_ok"
  renovate=(renovate/x o/r o/r CodeRabbit Bot)
  bot_skip="$(titled_run CodeRabbit coderabbitai skipped "$skip_title")"
  skipped="$base$bot_skip"
  needle='CodeRabbit: completed/skipped'

  expect_pass 'approved Renovate skip' "$skipped" '' "${renovate[@]}"
  STANDIN_STATUS='' expect_failure 'Renovate without approval' "$needle" "$skipped" '' "${renovate[@]}"
  STANDIN_STATUS="review-standin-98-012345678-a4bcfe14" expect_failure 'Renovate approval of another head' "$needle" "$skipped" '' "${renovate[@]}"
  REF="${head_ref:0:9}" expect_failure 'short Renovate SHA' "$needle" "$skipped" '' "${renovate[@]}"
  REF="${head_ref:0:39}z" expect_failure 'non-hex Renovate SHA' "$needle" "$skipped" '' "${renovate[@]}"
  expect_failure 'other bot branch' "$needle" "$skipped" '' feat/x o/r o/r CodeRabbit Bot
  expect_failure 'prefixed Renovate branch' "$needle" "$skipped" '' xrenovate/x o/r o/r CodeRabbit Bot
  expect_failure 'Renovate without slash' "$needle" "$skipped" '' renovate o/r o/r CodeRabbit Bot
  expect_failure 'Renovate fork' "$needle" "$skipped" '' renovate/x fork/r o/r CodeRabbit Bot
  expect_failure 'Renovate empty repos' "$needle" "$skipped" '' renovate/x '' '' CodeRabbit Bot
  expect_failure 'Renovate User' "$needle" "$skipped" '' renovate/x o/r o/r CodeRabbit User
  expect_failure 'Renovate lowercase bot' "$needle" "$skipped" '' renovate/x o/r o/r CodeRabbit bot
  expect_failure 'push with approval' "$needle" "$skipped" '' '' '' o/r CodeRabbit ''
  expect_failure 'unfinished Renovate skip' 'CodeRabbit: in_progress/skipped' "$base${bot_skip/completed/in_progress}" '' "${renovate[@]}"
  expect_failure 'other skip title' "$needle" "$base$(titled_run CodeRabbit coderabbitai skipped "$skip_title.")" '' "${renovate[@]}"
  expect_failure 'null skip title' "$needle" "$base"'{"name":"CodeRabbit","app":"coderabbitai","status":"completed","conclusion":"skipped","title":null}' '' "${renovate[@]}"
  expect_failure 'other skip app' "$needle" "$base$(titled_run CodeRabbit github-actions skipped "$skip_title")" '' "${renovate[@]}"
  expect_failure 'other skip name' 'extra: completed/skipped' "$base$(titled_run extra coderabbitai skipped "$skip_title")" '' "${renovate[@]}"
  for conclusion in failure cancelled neutral; do
    expect_failure "bot title on $conclusion" "CodeRabbit: completed/$conclusion" \
      "$base$(titled_run CodeRabbit coderabbitai "$conclusion" "$skip_title")" '' "${renovate[@]}"
  done
  STANDIN_SKIP_TITLE='' expect_failure 'disabled skip title' "$needle" "$skipped" '' "${renovate[@]}"
  STANDIN_SKIP_TITLE='' expect_failure 'matching empty skip title' "$needle" "$base$(titled_run CodeRabbit coderabbitai skipped '')" '' "${renovate[@]}"
  STANDIN_NEUTRAL_NAME='' expect_failure 'matching empty check name' ': completed/skipped' "$base$(titled_run '' coderabbitai skipped "$skip_title")" '' "${renovate[@]}"
  STANDIN_NEUTRAL_APP='' expect_failure 'matching empty app' "$needle" "$base$(titled_run CodeRabbit '' skipped "$skip_title")" '' "${renovate[@]}"
  STANDIN_NEUTRAL_TITLE='' expect_pass 'skip independent of neutral title' "$skipped" '' "${renovate[@]}"
  STANDIN_STATUS='' expect_pass 'release skip without approval' "$skipped" '' "$release_ref" o/r o/r CodeRabbit Bot
  expect_pass 'approved rate-limited Renovate neutral' "$base$limited" '' "${renovate[@]}"
  STANDIN_STATUS='' expect_failure 'unapproved rate-limited Renovate neutral' "$neutral_needle" "$base$limited" '' "${renovate[@]}"
)

printf 'required-checks policy tests passed\n'
