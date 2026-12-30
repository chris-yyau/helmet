#!/usr/bin/env bash
# ci-timing.sh — per-job averages (seconds) over the last 50 completed runs of the
# current repo, slowest job first, with the three slowest steps of each job's slowest run.
#
# USAGE: [SINCE=<ISO timestamp>] ci-timing.sh
#        ci-timing.sh --self-test
#   SINCE limits to runs created at or after it (use for the "after" pass).
# queue = created → runner picked it up; run = after that, until the job ends.
# queue is "-" if every time is from a job that a partial re-run took over.
set -euo pipefail
unset GH_REPO  # it would choose another repo than this checkout
# shellcheck disable=SC2016  # jq program: its variables are not for the shell
export JOBS='def secs(a; b): (b | fromdate) - (a | fromdate);
  .jobs[] | ([$run.workflowName, .name, $run.workflowDatabaseId, $run.databaseId] | @tsv)  # with the ids: two files can share a name
  + if .conclusion != "success" or (.started_at and .completed_at | not) then "" else  # ended early or has no times
      # A job that a partial re-run took over has a new created_at, so its queue time is not known.
      "\t\(if .started_at < .created_at then "" else secs(.created_at; .started_at) end)\t\(secs(.started_at; .completed_at))\t" +
      ([.steps[] | select(.started_at and .completed_at) | {name, s: secs(.started_at; .completed_at)}]
        | sort_by(-.s)[:3] | map("\(.s)s \(.name | @json)") | join(" | "))
    end'

average() {
  awk -F'\t' '
    {k = $1 FS $2 FS $3}
    seen[k, $4]++ {shared[k] = " [several jobs in one run have this name; give each its own to tell them apart]"}
    NF < 7 {next}  # not timed
    {label[k] = $1 " / " $2 " (" $3 ")"; n[k]++; run[k] += $6}
    $5 != "" {queue[k] += $5; queued[k]++}
    n[k] == 1 || $6 > most[k] {most[k] = $6; steps[k] = $7}
    END {for (k in n) printf "%.0f\t%s\t%d\t%s\t%s\n", run[k] / n[k], queued[k] ? sprintf("%.0f", queue[k] / queued[k]) : "-", n[k], label[k] shared[k], steps[k]}' | sort -rn
}

if [[ "${1:-}" == --self-test ]]; then
  got=$(set -e; for end in 25 05; do  # two runs, of 80 and 60 seconds
    jq -r --argjson run "{\"databaseId\": \"$end\", \"workflowName\": \"W\", \"workflowDatabaseId\": 7}" "$JOBS" << EOF
{"jobs": [
  {"name": "failed", "conclusion": "failure", "created_at": "2026-01-01T00:00:00Z", "started_at": null, "completed_at": null, "steps": []},
  {"name": "no times", "conclusion": "success", "created_at": "2026-01-01T00:00:00Z", "started_at": null, "completed_at": null, "steps": []},
  {"name": "test 0", "conclusion": "success", "created_at": "2026-01-01T09:00:00Z", "started_at": "2026-01-01T00:00:05Z", "completed_at": "2026-01-01T00:01:00Z", "steps": []},
  {"name": "test 1", "conclusion": "success", "created_at": "2026-01-01T00:00:${end}Z", "started_at": "2026-01-01T00:00:15Z", "completed_at": "2026-01-01T00:01:00Z", "steps": []},
  {"name": "a\tb", "conclusion": "failure", "created_at": "2026-01-01T00:00:00Z", "started_at": null, "completed_at": null, "steps": []},
  {"name": "a\tb", "conclusion": "success", "created_at": "2026-01-01T00:00:00Z", "started_at": "2026-01-01T00:00:00Z", "completed_at": "2026-01-01T00:00:30Z", "steps": [
     {"name": "Say \"hi\"", "started_at": "2026-01-01T00:00:00Z", "completed_at": "2026-01-01T00:00:30Z"}]},
  {"name": "test", "conclusion": "success",
   "created_at": "2026-01-01T00:00:00Z", "started_at": "2026-01-01T00:00:05Z", "completed_at": "2026-01-01T00:01:${end}Z", "steps": [
     {"name": "Set up job", "started_at": "2026-01-01T00:00:05Z", "completed_at": "2026-01-01T00:00:06Z"},
     {"name": "Lint",       "started_at": "2026-01-01T00:00:06Z", "completed_at": "2026-01-01T00:00:15Z"},
     {"name": "Run npm ci", "started_at": "2026-01-01T00:00:15Z", "completed_at": "2026-01-01T00:00:35Z"},
     {"name": "Not run",    "started_at": null, "completed_at": null},
     {"name": "Tests",      "started_at": "2026-01-01T00:00:35Z", "completed_at": "2026-01-01T00:01:${end}Z"}]}]}
EOF
  done | average)
  want=$'70\t5\t2\tW / test (7)\t50s "Tests" | 20s "Run npm ci" | 9s "Lint"
55\t-\t2\tW / test 0 (7)\t
45\t10\t2\tW / test 1 (7)\t
30\t0\t2\tW / a\\tb (7) [several jobs in one run have this name; give each its own to tell them apart]\t30s "Say \\"hi\\""'
  [[ "$got" == "$want" ]] || { echo "self-test: FAIL: $got"; exit 1; }
  echo "self-test: PASS"; exit
fi

OUT=$(mktemp -d); export OUT
trap 'rm -rf "$OUT"' EXIT

repo=$(gh api "repos/{owner}/{repo}" --jq .full_name)  # printed, because in a fork `gh repo set-default` chooses
runs=$(gh run list -L 50 --status completed ${SINCE:+--created ">=$SINCE"} \
  --json databaseId,workflowDatabaseId,workflowName --jq '.[] | @json')
[[ -n "$runs" ]] || { echo "no completed runs found" >&2; exit 1; }
# One file per run, so parallel writers cannot interleave. A failed lookup fails the script.
# shellcheck disable=SC2016  # expanded by the inner bash
printf '%s\n' "$runs" | tr '\n' '\0' | xargs -0 -P 10 -n 1 bash -c 'set -o pipefail
  id=$(jq -r .databaseId <<< "$1") || exit 1
  gh api --paginate "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" |
    jq -r --argjson run "$1" "$JOBS" > "$OUT/$id"' _

table=$(set -e; cat "$OUT"/* | average)
[[ -n "$table" ]] || { echo "no successful jobs with start and end times in the last 50 runs, so there is no baseline" >&2; exit 1; }
printf 'repo: %s\nrun\tqueue\tjobs\tworkflow / job (workflow id)\tthree slowest steps of its slowest run\n%s\n' "$repo" "$table"
