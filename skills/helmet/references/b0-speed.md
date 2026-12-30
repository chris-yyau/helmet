### CI Speed Checks (measure first, then cut)

Speed work never drops a required check or weakens a gate. Find where the time goes before changing anything — on small repos most of a job is runner setup, not the checks themselves.

**1. Baseline.** Split every job of the last 50 runs into queue / prep / run:

```bash
# Per-job averages (seconds) over the last 50 completed runs of the current repo.
# SINCE=<ISO timestamp> limits to runs created at or after it (use for the "after" pass).
# queue = created → runner picked it up; prep = runner setup/teardown, harden-runner,
# checkout, toolchain + dependency install steps; run = everything else (the actual checks).
PREP='^(Set up job|Complete job|Pre |Post |Harden|Run actions/checkout|Run actions/setup-|Run dtolnay/|Run Swatinem/|Run taiki-e/)|[Ii]nstall'
printf '%-48s\t%4s\t%6s\t%6s\t%6s\t%6s\n' workflow/job n queue prep run total
gh run list -L 50 --status completed ${SINCE:+--created ">=$SINCE"} \
  --json databaseId,workflowName --jq '.[] | "\(.databaseId)\t\(.workflowName)"' |
while IFS=$'\t' read -r id wf; do
  gh api --paginate "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" | jq -r --arg re "$PREP" --arg wf "$wf" '
    .jobs[] | select(.conclusion == "success")  # cancelled/failed jobs end early and skew averages
    | ((.started_at|fromdate) - (.created_at|fromdate)) as $q
    | ((.completed_at|fromdate) - (.started_at|fromdate)) as $t
    | ([.steps[] | select((.name|test($re)) and .completed_at)
        | (.completed_at|fromdate) - (.started_at|fromdate)] | add // 0) as $p
    | ["\($wf) / \(.name)", $q, $p, ($t - $p), $t] | @tsv'
done | awk -F'\t' '{n[$1]++; q[$1]+=$2; p[$1]+=$3; r[$1]+=$4; t[$1]+=$5}
  END {for (k in n) printf "%-48s\t%4d\t%6.0f\t%6.0f\t%6.0f\t%6.0f\n",k,n[k],q[k]/n[k],p[k]/n[k],r[k]/n[k],t[k]/n[k]}' |
  sort -t$'\t' -k6,6nr  # slowest job first
```

High `queue` → runner contention (macOS limit, too many parallel jobs). High `prep` → caching or tool installs. High `run` → the checks themselves (shard, dedupe). Save the output; it is the "before" column.

| Check | How to verify | Fix |
|-------|--------------|-----|
| Stale PR runs cancelled, main runs never | Concurrency row in Workflow Hardening above | `cancel-in-progress: ${{ github.event_name == 'pull_request' }}` |
| Docs-only changes skip CI without blocking merge | B2 path-filter template; Section N `changes` job | push: `paths-ignore`; PR: job-level skip (a skipped job counts as passing, a workflow that never started leaves required checks pending) |
| setup-* caches on, nothing useless cached | Cache rows above + B3.0 | `cache:` input / `Swatinem/rust-cache`; don't cache what the job never reads (the 10 GB per-repo budget is LRU-evicted) |
| Tools are prebuilt, not compiled in CI | `grep -nE '(go\|cargo) install' .github/workflows/*.yml` returns nothing | `taiki-e/install-action`, a pinned release binary, or the tool's setup action |
| `needs:` only where data or ordering is required | For each `needs: X`, the job reads `needs.X.outputs`/`needs.X.result`, downloads X's artifact, or is a deliberate gate (release after tests, scanner after `changes`) | Delete the edge so the jobs run in parallel |
| Longest suite split across runners | The slowest `run` job in the baseline is under ~2× the next one | `strategy.matrix` shard (`--shard i/n` for jest/vitest/playwright, `pytest-split`, `go test` by package) |
| macOS only where macOS is needed | `grep -n 'macos' .github/workflows/*.yml` → each hit builds/tests Apple targets | Format, lint, typecheck and dependency audit move to `ubuntu-latest`. Free accounts get 5 concurrent macOS jobs shared by every workflow (10× minute cost) |
| No duplicated work | The same lint/test/scan does not run in two jobs or workflows; a job only restores caches and toolchains it uses (a frontend-only job doesn't pull the Rust cache) | Keep one owner per check |
| Warm rebuild is near zero | Build twice locally; the second build should be close to instant | Dockerfile: `COPY` the lockfile and install dependencies *before* `COPY . .`; make/build targets must point at files that exist (a missing target rebuilds every time) |

**2. After.** Merge the changes, let at least ~5 runs of each workflow complete, then re-run the script with `SINCE=<merge timestamp>` so pre-change runs don't dilute the averages. Present a before/after table per workflow/job (queue / prep / run / total) and iterate on whichever column is still largest.

