#!/usr/bin/env bash
# scripts/ci/required-checks.sh — judge the check runs of one commit.
#
# Reads check runs as JSON lines ({"name","status","conclusion","app","summary","title","id"}) on stdin.
# Only the newest run per name and app counts (largest id): a re-run in a new check suite leaves the
# old run listed. A group with any run lacking a numeric id is judged whole.
# Every run must complete. Only the exceptions below can pass without success.
# ALLOWED_SKIPS names jobs a change detector found unaffected.
# REQUIRED prevents missing workflows from passing. SELF names the aggregator's own check.
# RELEASE_HEAD_SKIPS: release-please--*, HEAD_REPO=BASE_REPO (nonempty), Bot author; off on push.
# Both summary rules require nonempty BUDGET_SKIP_NAME/_APP and a nonempty matching regex.
# BUDGET_SKIP_TEXT allows a skip without approval. STANDIN_BUDGET_TEXT requires STANDIN_STATUS approving this 40-hex REF.
# Approval format: review-standin-<pr>-<first 9 of REF>-<8 agent chars>.
# Both title rules require the same approval and nonempty STANDIN_NEUTRAL_NAME/_APP.
# STANDIN_NEUTRAL_TITLE allows only an exact neutral title match. Empty disables this rule.
# STANDIN_SKIP_TITLE allows only an exact skip title match on same-repo renovate/ Bot PRs. Empty disables this rule.
# Trust: whoever can write commit statuses can mint that status, the same people who can push to the repository.
#
# Usage:
#   gh api .../check-runs --paginate --jq '.check_runs[]|{name,status,conclusion,app:.app.slug,summary:.output.summary,title:.output.title,id}' |
#     REQUIRED=$'a\nb' ALLOWED_SKIPS='' SELF=required-checks scripts/ci/required-checks.sh

set -euo pipefail

if (($# != 0)); then
  printf 'usage: REQUIRED=... [ALLOWED_SKIPS=...] SELF=... %s < check-runs.jsonl\n' "${0##*/}" >&2
  exit 2
fi
if [[ -z "${REQUIRED:-}" || -z "${SELF:-}" ]]; then
  printf 'required-checks: REQUIRED and SELF must be set\n' >&2
  exit 2
fi

release_head_skips=''
standin_skip_title=''
if [[ -n "${HEAD_REPO:-}" && "${HEAD_REPO:-}" == "${BASE_REPO:-}" && "${HEAD_AUTHOR_TYPE:-}" == Bot ]]; then
  case "${HEAD_REF:-}" in
    release-please--*) release_head_skips="${RELEASE_HEAD_SKIPS:-}" ;;
    renovate/*) standin_skip_title="${STANDIN_SKIP_TITLE:-}" ;;
  esac
fi

approved=''
if [[ "${REF:-}" =~ ^[0-9a-f]{40}$ && "${STANDIN_STATUS:-}" =~ ^review-standin-[1-9][0-9]*-${REF:0:9}-[A-Za-z0-9_-]{8}([[:space:]]|$) ]]; then
  approved=1
fi

findings="$(jq -rs --arg required "$REQUIRED" --arg allowed "${ALLOWED_SKIPS:-}" \
  --arg release_skips "$release_head_skips" --arg self "$SELF" --arg approved "$approved" \
  --arg budget_name "${BUDGET_SKIP_NAME:-}" --arg budget_app "${BUDGET_SKIP_APP:-}" \
  --arg budget_text "${BUDGET_SKIP_TEXT:-}" --arg standin_budget_text "${STANDIN_BUDGET_TEXT:-}" \
  --arg standin_name "${STANDIN_NEUTRAL_NAME:-}" --arg standin_app "${STANDIN_NEUTRAL_APP:-}" \
  --arg standin_title "${STANDIN_NEUTRAL_TITLE:-}" --arg standin_skip_title "$standin_skip_title" '
  def names($s): $s | split("\n") | map(select(length > 0));
  def matches_check($name; $app): $name != "" and $app != "" and .name == $name and .app == $app;
  def budget_skip: matches_check($budget_name; $budget_app)
    and ((.summary // "") |
      ($budget_text != "" and test($budget_text))
      or ($approved == "1" and $standin_budget_text != "" and test($standin_budget_text)));
  def standin_approved: $approved == "1" and matches_check($standin_name; $standin_app)
    and ((.conclusion == "neutral" and $standin_title != "" and .title == $standin_title)
      or (.conclusion == "skipped" and $standin_skip_title != "" and .title == $standin_skip_title));
  def newest: group_by([.name, .app])
    | map(if all(.[]; (.id | type) == "number") then [max_by(.id)] else . end) | add // [];
  names($required) as $req | (names($allowed) + names($release_skips)) as $skip
  | newest | map(select(.name != $self)) as $runs
  | [ $runs[]
      | select(.status != "completed"
          or (.conclusion != "success"
              and ((.conclusion == "skipped" and ((.name | IN($skip[])) or budget_skip)) | not)
              and (standin_approved | not)))
      | "required-checks: \(.name): \(.status)/\(.conclusion // "none")" ]
  + [ $req[] | . as $n
      | select([$runs[] | select(.name == $n)] | length == 0)
      | "required-checks: \($n): missing" ]
  | .[]
')"
if [[ -n "$findings" ]]; then
  printf '%s\n' "$findings" >&2
  exit 1
fi
printf 'required-checks: all check runs passed\n'
