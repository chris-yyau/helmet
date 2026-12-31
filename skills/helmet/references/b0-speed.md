### CI Speed Checks (measure first, then cut)

Speed work never drops a required check or weakens a gate. Find where the time goes before changing anything — on small repos most of a job is runner setup, not the checks themselves.

**1. Baseline.** For every job of the last 50 runs, list the average run and queue time, and the three slowest steps of its slowest run:

```bash
SKILL="/path/to/skills/helmet"              # set this first: the base directory of this skill (the folder with SKILL.md)
"$SKILL/scripts/ci-timing.sh"               # run from the target repo
SINCE="2026-01-31T12:00:00Z" "$SKILL/scripts/ci-timing.sh"   # the "after" pass: use the merge time
```

High queue → runner contention (macOS limit, too many parallel jobs). Slow install or setup steps → caching or prebuilt tools. Slow checks → shard or dedupe. Save the output; it is the "before" column. It averages successful jobs only, so look separately at a job that is missing from it (it may always fail or be cancelled).

| Check | How to verify | Fix |
|-------|--------------|-----|
| Stale PR runs cancelled, main runs never | Concurrency row under Workflow Hardening in `b0-audit.md` | `cancel-in-progress: ${{ github.event_name == 'pull_request' }}` |
| Docs-only changes skip CI without blocking merge | B2 path-filter template; Section N `changes` job | push: `paths-ignore`; PR: job-level skip (a skipped job counts as passing, a workflow that never started leaves required checks pending) |
| setup-* caches on, nothing useless cached | Cache rows in `b0-audit.md` + B3.0 in `b2-hardening.md` | `cache:` input / `Swatinem/rust-cache`; don't cache what the job never reads (the 10 GB per-repo budget is LRU-evicted) |
| Tools are prebuilt, not compiled in CI | `grep -rn --include='*.yml' --include='*.yaml' -e 'go install' -e 'cargo install' .github/workflows` returns nothing | `taiki-e/install-action`, a pinned release binary, or the tool's setup action |
| `needs:` only where data or ordering is required | For each `needs: X`, the job reads `needs.X.outputs`/`needs.X.result`, downloads X's artifact, or is a deliberate gate (release after tests, scanner after `changes`) | Delete the edge so the jobs run in parallel |
| Longest suite split across runners | The slowest test job takes under ~2× the next slowest job of any kind (`run` column). The table shows three steps per job, so open a run for the rest | `strategy.matrix` shard (`--shard i/n` for jest/vitest/playwright, `pytest-split`, `go test` by package). See **Sharding a required check** |
| macOS only where macOS is needed | `grep -rn --include='*.yml' --include='*.yaml' 'macos' .github/workflows` → each hit builds/tests Apple targets | Format, lint, typecheck and dependency audit move to `ubuntu-latest`. Free accounts get 5 concurrent macOS jobs shared by every workflow (10× minute cost) |
| A PR commit does not run the same workflow twice | In a workflow that also runs on `pull_request` for new commits (the default), `push:` lists only branches that no PR comes from (normally just the default branch). `on: [push, pull_request]` runs twice for a commit on a PR from the same repo | Limit `push` to those branches. First check that `pull_request` (its branches, paths and types) covers every push run you remove, that a test of the merge with the base is enough (`push` tests the branch itself), and that no deploy, release, tag or branch without a PR needs those runs. A PR with merge conflicts gets no `pull_request` run until they are solved |
| No duplicated work | The same lint/test/scan does not run in two jobs or workflows; a job only restores caches and toolchains it uses (a frontend-only job doesn't pull the Rust cache) | Keep one owner per check |
| Warm rebuild is near zero | Build twice locally; the second build should be close to instant | Dockerfile: `COPY` the lockfile and install dependencies *before* `COPY . .`; make/build targets must point at files that exist (a missing target rebuilds every time) |

**Sharding a required check.** Keep the check's name and its job ID on a small aggregator job, so branch protection and the lock's `job` field don't change. Record the job in the lock's `advisory` list (one entry covers every shard: `{"name": "test-shard", "source_app": "github-actions", "workflow": ".github/workflows/tests.yml", "job": "test-shard"}`), or surface (e) reports it as unregistered. In B1b, `TEST_CHECKS` has the aggregator's check name (its `name:`, or `test` without one), not the shards.

The template is only for a job that installs, runs one test suite and does nothing else, and that has no matrix, `if:`, `needs:`, `concurrency:`, outputs or coverage threshold in the test runner (each shard sees only its part, so it would fail). It does not fit a reusable workflow (job names get the caller's name in front) or tests that share one outside resource, such as a database. Move other checks, such as lint, to their own required job first. Design the split of any other job yourself, and check that every combination still runs, an intended skip still passes, other jobs still get its outputs, every required name still reports, and the lock matches. If the job uploads coverage, keep the flags and let every shard upload its report (Codecov merges the uploads of one commit). An uploaded artifact needs a name per shard.

```yaml
  test-shard:
    permissions: { contents: read }   # plus whatever the existing job has
    runs-on: ubuntu-latest            # the existing job's runner, defaults, services and env
    timeout-minutes: 15               # the existing job's, until you have measured the shards
    strategy:
      fail-fast: false
      matrix: { shard: [1, 2, 3, 4] }
    steps:
      # ... the existing test job's harden-runner, checkout, toolchain and install steps ...
      # the existing test command and its working directory, plus the shard flag:
      - run: npm test -- "--shard=$SHARD/$TOTAL"
        shell: bash
        env: { SHARD: "${{ matrix.shard }}", TOTAL: "${{ strategy.job-total }}" }
  test:                    # must report the required name: keep the old job's `name:` here, not on the shards
    needs: test-shard
    if: always()           # a skipped required check counts as passing
    permissions: { actions: read }
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      # ... harden-runner ...
      - name: Shards passed
        # The result can be "success" although a shard never got a runner, so look for each shard too.
        run: |
          test "$SHARDS" = success
          shards=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=100" \
            --jq '.jobs[] | select(.name | test("^test-shard \\([1-4]\\)$")) | "\(.name) \(.conclusion)"' | sort -V)
          test "$shards" = "$(printf 'test-shard (%s) success\n' 1 2 3 4)"   # both lines: the numbers in the matrix
        shell: bash
        working-directory: .   # this job has no checkout, so a workflow default folder does not exist
        env: { SHARDS: "${{ needs.test-shard.result }}", GH_TOKEN: "${{ github.token }}" }
```

With a path filter job (`filter`, output `code`; also in `advisory`), the shards may skip, so the aggregator must accept exactly that case and nothing else:

- `test-shard`: `needs: filter` and `if: needs.filter.outputs.code == 'true'`
- `test`: `needs: [filter, test-shard]`, pass `FILTER` (`needs.filter.result`) and `CODE` (`needs.filter.outputs.code`) too, and replace the first `test` line with `case "$FILTER/$CODE/$SHARDS" in success/false/skipped) exit 0 ;; success/true/success) ;; *) exit 1 ;; esac`

- **Use the whole runner first.** Playwright and some others default to one worker on a 2-core runner. Before you add shards, try two workers on the real runner, because a shard repeats the setup and a worker does not. Count timeouts and retries too: in one repo two workers cut about 15% but caused at least one timeout in every run. If they appear, go back to one worker.
- **Pick the count from measured time.** A runner cannot split some pieces (a test file; with Playwright's `fullyParallel`, one test or serial group). Every shard needs at least one, because some runners fail on an empty shard, and the slowest one is the floor. Add a shard only while the measured time still falls by more than the extra setup is worth.
- **Shards are assigned before runtime skips.** A spec that skips itself on most browsers looks like work but is not, so one shard can end up with all of it. Look at the times per shard.
- **Path-filter in a job before the matrix**, not inside each shard, or a docs-only PR boots every shard to do nothing.
- **Re-measure when the suite grows.** Shards sized for today's suite are slow again after it doubles.
- **Private repos pay per shard.** Each one repeats setup and rounds up to a minute. Read the next section before adding shards there.

**Private repos: count minutes, not only seconds.** This is about standard GitHub-hosted runners: they are free for public repos (larger runners are billed everywhere, self-hosted ones use no allowance). Private repos share one monthly allowance per account, every job rounds up to a full minute, and when the allowance and the spending limit are used up, **every job that the limit covers fails within seconds**, often in all private repos at once, with "recent account payments have failed or your spending limit needs to be increased". That is a billing stop, not a CI bug: report it to the user, don't edit workflows around it.

```bash
# Minutes per repo this month (org owner token). Personal account: /users/<login>/settings/billing/usage
gh api "/organizations/$ORG/settings/billing/usage?year=$(date -u +%Y)&month=$(date -u +%-m)" --jq '
  [.usageItems[] | select(.product | test("actions"; "i")) | select(.unitType | test("minute"; "i"))]
  | group_by(.repositoryName) | map({repo: .[0].repositoryName, minutes: (map(.quantity) | add)})
  | sort_by(-.minutes)[] | "\(.minutes | floor)\t\(.repo)"'
```

Cut in this order; the first two cost nothing:

1. **Runs that repeat.** See the "same workflow twice" row above.
2. **Jobs that boot to do nothing.** Filter in one job, before the matrix.
3. **Setup repeated per shard.** `shards × setup` is the price of the speed. Compare it with what 1 and 2 save.

**2. After.** Merge the changes, let at least ~5 runs of each workflow complete, then re-run the script with `SINCE` set to the merge time so pre-change runs don't dilute the averages. Present a before/after table per workflow/job (queue, run, slowest steps) and go on with whatever is still slowest. For a sharded check, take the time from the start of the run to the end of the aggregator in a few runs: averages per shard hide the slowest one.
