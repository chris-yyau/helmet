## Default Behavior: Audit Current Repo

When this skill is invoked without a specific task (e.g., user runs `/ci-pipeline-setup` or says "audit CI"), run a full checklist against the current repo. Check every component below using the exact commands shown. Present results as a table with pass/fail/N-A status.

### Repo Settings (via API)
```bash
OWNER=$(gh repo view --json owner -q '.owner.login')
REPO=$(gh repo view --json name -q '.name')

# Repo settings
gh api "repos/$OWNER/$REPO" --jq '{
  allow_merge_commit, allow_squash_merge, allow_rebase_merge,
  allow_update_branch, delete_branch_on_merge, allow_auto_merge,
  visibility, default_branch
}'

# Actions permissions (also check selected_actions_url for allowlist if allowed_actions is "selected")
gh api "repos/$OWNER/$REPO/actions/permissions" --jq '{allowed_actions, sha_pinning_required}'

# Branch protection (use detected default branch, not hardcoded "main")
DEFAULT_BRANCH=$(gh repo view --json defaultBranchRef -q '.defaultBranchRef.name')
gh api "repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection/required_status_checks" --jq '{strict, contexts}' 2>&1
```

### File Checks
| Check | Command | Pass condition |
|-------|---------|---------------|
| Tests workflow | `[ -f .github/workflows/tests.yml ]` | File exists |
| Security backstop | `[ -f .github/workflows/security.yml ]` | File exists |
| Pinact workflow | `[ -f .github/workflows/pinact.yml ]` | File exists |
| Scorecard workflow | `[ -f .github/workflows/scorecard.yml ]` | File exists |
| Scheduled CVE re-scan | `[ -f .github/workflows/scheduled-cve-scan.yml ]` | File exists |
| Release workflow | `[ -f .github/workflows/release.yml ]` | File exists (N/A for non-release repos) |
| SHA pin script | `[ -f .github/scripts/check-pinned-uses.sh ]` | File exists |
| Dependabot | `[ -f .github/dependabot.yml ]` | File exists |
| Dependabot auto-merge | `[ -f .github/workflows/dependabot-auto-merge.yml ]` | File exists (N/A if no Dependabot config). **Shipping mode: inverted** — the file must be ABSENT |
| Shipping invariants | Shipping mode only: the Verify block in "Shipping Mode" | All six values `true` (N/A for standard-mode repos) |
| Required-checks lock | `[ -f .github/required-checks.lock ]` | File exists (canonical name + source-app registry — see B1c) |
| Required-checks drift detector | `[ -f scripts/check-required-checks.sh ] && [ -x scripts/check-required-checks.sh ]` | Script exists and is executable |
| Scanners required | `gh api repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection/required_status_checks --jq '.contexts as $c | (["Actions security","Code security","Dependency CVEs","IaC misconfig"] - $c | length == 0)'` | Returns `true` iff all four of `Actions security`, `Code security`, `Dependency CVEs`, `IaC misconfig` are required (run B4b retrofit if not). Set-difference: empty result means every required scanner is present in `.contexts`. (GFM treats pipes inside backticks as code, not column delimiters — no escape needed) |
| Codecov config | See Codecov detection logic below | Three-way check |
| LICENSE | `[ -f LICENSE ]` | File exists |
| SECURITY.md | `[ -f SECURITY.md ]` | File exists |
| Release config | `[ -f .releaserc.json ]` | File exists (N/A for non-release repos) |
| Commitlint config | `[ -f commitlint.config.mjs ]` | File exists (N/A for non-release repos) |
| CodeScene config | `[ -f .codescene/custom-quality-gates.json ]` | File exists (N/A if CodeScene App not installed) |
| Property tests | Any of `tests/test_properties*.py`, `__tests__/properties*.test.ts`, `properties_test.go`, `tests/properties.rs`, `PropertyTests.swift` | File exists (advisory; N/A if repo has no parser/validator/crypto/state-machine modules) |

**Codecov detection logic:**
1. Has test script (`"test"` in package.json / Makefile `test:` target / `go test` / `cargo test`) AND coverage config (`codecov.yml`, `.coveragerc`, vitest coverage config) -> **wire Codecov**
2. Has source files (`.ts`/`.tsx`/`.js`/`.jsx`/`.py`/`.go`/`.rs`/`.swift`) but no test infrastructure -> **`Codecov | ❌ — set up test infrastructure first`**
3. No source files (markdown, JSON, shell only) -> **`Codecov | N/A`**

### Workflow Hardening (check each workflow file)
For each `.github/workflows/*.yml`, verify:
| Check | How to verify |
|-------|--------------|
| `timeout-minutes` on every job | For each workflow, verify every job has `timeout-minutes` set |
| `permissions` declared | `grep -L 'permissions' .github/workflows/*.yml` — should return nothing |
| `defaults.run.shell` | Check `defaults.run.shell: bash` is declared (not just any `shell:` key in step-level overrides). **EXCEPTION:** `scorecard.yml` must NOT declare top-level `defaults:` or `env:` — `ossf/scorecard-action` publish verification rejects workflows containing them with `workflow contains global env vars or defaults` (see https://github.com/ossf/scorecard-action#workflow-restrictions) |
| Concurrency group | Every push/PR-triggered workflow must declare a `concurrency:` block (cron-only workflows like scorecard.yml are exempt). Cancellable workflows must use the canonical group: `${{ github.workflow }}-${{ github.event.pull_request.number \|\| github.ref }}` so two different workflows can't accidentally share a group. A workflow triggered by both `push` to main and `pull_request` must use `cancel-in-progress: ${{ github.event_name == 'pull_request' }}` with a `github.sha` push fallback (`...pull_request.number \|\| github.sha }}`) — a bare `true` cancels the previous main run when commits land back-to-back, and a `github.ref` fallback still lets GitHub drop the pending run of a middle commit. PR-only workflows and pinact-style idempotent push workflows may keep `github.ref` + `true`. Non-cancellable workflows (release.yml, bypass-audit.yml) must use `cancel-in-progress: false` AND a commit/sha/ref-keyed group that won't collapse independent runs. Quick lint: `grep -L '^concurrency:' .github/workflows/*.yml` should return only cron-only files |
| Harden-Runner | For each ubuntu job (not macOS), verify `harden-runner` step exists. Check per-job, not per-file |
| SHA-pinned actions | `bash .github/scripts/check-pinned-uses.sh` — exit 0 = pass |
| No `paths` + `paths-ignore` on same trigger | Verify no workflow uses both `paths` and `paths-ignore` on the same trigger event (GitHub ignores `paths-ignore` when `paths` is present) |
| `persist-credentials: false` | Check all checkout steps except release/pinact (which need push access) |
| Cache policy on setup-* | For each `setup-node` step verify a `cache:` input is set (`npm`/`pnpm`/`yarn`); for each `setup-python` verify `cache: pip` (or `poetry`/`pipenv`); for each `setup-go` verify `cache: true`. See B3.0 for the full canonical table and the runnable quick-lint below |
| Cache anti-pattern | Flag any `actions/cache` block whose `path:` includes `node_modules`, `.venv`, `vendor/`, or a bare `target/` — caching install dirs is almost always wrong (cache PM stores instead). Runnable quick-lint below |
| Artifact retention bounded | For each `upload-artifact` step, verify a `retention-days:` value within ~5 lines and ≤ 30. Stricter caps per class: scorecard ≤ 14, coverage ≤ 7, security ≤ 14, release-only on releases. Runnable quick-lint below |

**Quick-lint commands** (copy-paste runnable — pipes inside markdown table cells need backslash-escaping for rendering, which breaks copy-paste; these are the unescaped forms):

```bash
# Cache policy on setup-* (verify `cache:` input is declared on setup-node/python/go steps)
grep -E 'setup-(node|python|go)' .github/workflows/*.yml -A 5 | grep -B 1 'cache:'

# Cache anti-pattern (should return nothing — caching install dirs is almost always wrong)
grep -A 5 'actions/cache@' .github/workflows/*.yml | grep -E 'node_modules|\.venv|vendor/|^[[:space:]]+- target/$'

# Artifact retention bounded (inspect each retention-days value against the per-class caps)
grep -nB 0 -A 5 'upload-artifact' .github/workflows/*.yml | grep -E 'retention-days:'
```

### Content Checks (grep inside files)
| Check | Command | Pass condition |
|-------|---------|---------------|
| Compliance job (SBOM+license+vuln) | `grep -q 'sbom-action' .github/workflows/tests.yml` | Found (N/A for no-dep repos) |
| Trivy in compliance | `grep -q 'trivy-action\|scanners.*vuln' .github/workflows/tests.yml` | Found (N/A for no-dep repos) |
| Commitlint job | `grep -q 'commitlint' .github/workflows/tests.yml` | Found (N/A for non-release repos) |
| Semgrep in security.yml | `grep -q 'semgrep' .github/workflows/security.yml` | Found |
| Checkov in security.yml | `grep -q 'checkov' .github/workflows/security.yml` | Found |
| Zizmor in security.yml | `grep -q 'zizmor' .github/workflows/security.yml` | Found |
| Trivy vuln scan | `grep -q 'trivy-action' .github/workflows/tests.yml` OR `grep -q 'trivy' .github/workflows/security.yml` | Found in either (Trivy runs in compliance job in tests.yml; security.yml auto-skips if compliance exists) |
| Reports summary job | `grep -q 'GITHUB_STEP_SUMMARY' .github/workflows/security.yml` | Found |
| Artifact retention set | `grep -q 'retention-days' .github/workflows/scorecard.yml` | Found where upload-artifact is used |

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

### Present Results
Show a summary table:
```
| Component | Status | Notes |
|-----------|--------|-------|
| Repo: squash-only merge | ✅/❌ | |
| Repo: auto-merge | ✅/❌ | |
| Repo: branch protection | ✅/❌ | contexts: [...] |
| Repo: Actions selected | ✅/❌ | |
| Repo: SHA pinning required | ✅/❌ | |
| Tests workflow | ✅/❌ | |
| Security backstop | ✅/❌ | semgrep+checkov+zizmor+trivy+reports |
| Pinact | ✅/❌ | |
| Scorecard | ✅/❌ | |
| Release | ✅/❌/N-A | |
| Dependabot | ✅/❌ | ecosystems: [...] |
| Codecov | ✅/❌/N-A | |
| Compliance (SBOM+vuln+license) | ✅/❌/N-A | |
| Commitlint | ✅/❌/N-A | |
| LICENSE | ✅/❌ | |
| SECURITY.md | ✅/❌ | |
| SHA pin script | ✅/❌ | |
| Harden-Runner (all ubuntu jobs) | ✅/❌ | |
| Workflow hardening | ✅/❌ | timeouts, permissions, shell, concurrency |
| CI speed | ✅/❌ | slowest job, its queue/prep/run split |
| Commit signing | ✅/❌ | SSH or GPG |
| CodeScene | ✅/❌/N-A | quality gates config |
```

After showing results, suggest fixes for any ❌ items referencing the specific section in this skill.

---

