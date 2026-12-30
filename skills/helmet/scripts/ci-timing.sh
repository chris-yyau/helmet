#!/usr/bin/env bash
# ci-timing.sh — per-job averages (seconds) over the last 50 completed runs of the
# current repo, slowest job first.
#
# USAGE: [SINCE=<ISO timestamp>] ci-timing.sh
#        ci-timing.sh --self-test
#   SINCE limits to runs created at or after it (use for the "after" pass).
# queue = created → runner picked it up; prep = runner setup/teardown, harden-runner,
# checkout, toolchain + dependency install steps; run = everything else (the checks);
# total = queue + prep + run. Prep is told from run by a step's name, so read it as an estimate:
# "Run npm ci && npm test" counts as prep. Give install and test a step each.
set -euo pipefail
unset GH_REPO  # it would redirect gh away from this checkout
export PREP='^(Set up |Complete job|Pre |Post |Harden|Run step-security/harden-runner|Run actions/checkout|Run actions/setup-|Run dtolnay/|Run Swatinem/|Run taiki-e/|Run (npm (ci|i)|pnpm i|uv sync|go mod download|cargo fetch)( |$)|Run yarn$)|(?<!un|Un)[Ii]nstall(?!er|[^ ]*[.]([Tt]est|[Ss]pec)s?(?![A-Za-z-]))'  # not uninstall, installer or install.test.ts
# shellcheck disable=SC2016  # jq program: $run, $q, $t and $p are jq variables
export JOBS='.jobs[] | select(.conclusion == "success")  # cancelled/failed jobs end early and skew averages
  | ((.started_at|fromdate) - (.created_at|fromdate)) as $q
  | ((.completed_at|fromdate) - (.started_at|fromdate)) as $t
  | ([.steps[] | select((.name|test($re)) and .completed_at)
      | (.completed_at|fromdate) - (.started_at|fromdate)] | add // 0) as $p
  | [$run.workflowName, .name, $run.workflowDatabaseId, $q, $p, ($t - $p), ($q + $t)] | @tsv'

if [[ "${1:-}" == --self-test ]]; then
  got=$(jq -r --arg re "$PREP" --argjson run '{"workflowName": "W", "workflowDatabaseId": 7}' "$JOBS" << 'EOF'
{"jobs": [
  {"name": "failed", "conclusion": "failure", "created_at": "2026-01-01T00:00:00Z", "started_at": null, "completed_at": null, "steps": []},
  {"name": "test", "conclusion": "success",
   "created_at": "2026-01-01T00:00:00Z", "started_at": "2026-01-01T00:00:05Z", "completed_at": "2026-01-01T00:01:05Z", "steps": [
     {"name": "Set up job",   "started_at": "2026-01-01T00:00:05Z", "completed_at": "2026-01-01T00:00:15Z"},
     {"name": "Run npm ci",   "started_at": "2026-01-01T00:00:15Z", "completed_at": "2026-01-01T00:00:35Z"},
     {"name": "Skipped step", "started_at": null, "completed_at": null},
     {"name": "Run npm test", "started_at": "2026-01-01T00:00:35Z", "completed_at": "2026-01-01T00:01:05Z"}]}]}
EOF
  )
  # queue 5, prep 10 + 20, run 30, total 65; the failed job is left out
  [[ "$got" == $'W\ttest\t7\t5\t30\t30\t65' ]] || { echo "self-test: FAIL: $got"; exit 1; }
  check() { [[ "$(jq -n --arg re "$PREP" --arg n "$2" '$n | test($re)')" == "$1" ]] || { echo "self-test: FAIL: '$2' is not $1"; exit 1; }; }
  for s in "Install deps" "Run npm clean-install" "Run make install-deps" "Run uv pip install x" "Run ./scripts/install-deps.sh" "Dependency installation"; do check true "$s"; done
  for s in "Run ./uninstall.sh" "Test installer" "Run npm test -- tests/install.test.ts" "Run dotnet test ./Install.Tests/" "Run npm run ci-lint"; do check false "$s"; done
  echo "self-test: PASS"; exit
fi

OUT=$(mktemp -d); export OUT
trap 'rm -rf "$OUT"' EXIT

runs=$(gh run list -L 50 --status completed ${SINCE:+--created ">=$SINCE"} \
  --json databaseId,workflowDatabaseId,workflowName --jq '.[] | @json')
[[ -n "$runs" ]] || { echo "no completed runs found" >&2; exit 1; }
# One file per run, so parallel writers cannot interleave. A failed lookup fails the script.
# shellcheck disable=SC2016  # expanded by the inner bash
printf '%s\n' "$runs" | tr '\n' '\0' | xargs -0 -P 10 -n 1 bash -c 'set -o pipefail
  id=$(jq -r .databaseId <<< "$1") || exit 1
  gh api --paginate "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" |
    jq -r --arg re "$PREP" --argjson run "$1" "$JOBS" > "$OUT/$id"' _

rows=0; for f in "$OUT"/*; do if [[ -s "$f" ]]; then rows=1; fi; done
[[ "$rows" == 1 ]] || { echo "no successful jobs in the last 50 runs, so there is no baseline" >&2; exit 1; }
printf '%-48s\t%4s\t%6s\t%6s\t%6s\t%6s\t%s\n' workflow/job n queue prep run total workflow-id
cat "$OUT"/* | awk -F'\t' '{k=$1 FS $2 FS $3; n[k]++; q[k]+=$4; p[k]+=$5; r[k]+=$6; t[k]+=$7}  # by id: two files can share a name
  END {for (k in n) {split(k,s,FS); printf "%-48s\t%4d\t%6.0f\t%6.0f\t%6.0f\t%6.0f\t%s\n",s[1] " / " s[2],n[k],q[k]/n[k],p[k]/n[k],r[k]/n[k],t[k]/n[k],s[3]}}' |
  sort -t$'\t' -k6,6nr
