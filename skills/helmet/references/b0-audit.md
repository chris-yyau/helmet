## Default Behavior: Audit Current Repo

When this skill is invoked without a specific task (e.g., user runs `/helmet` or says "audit CI"), run a full checklist against the current repo. Check every component below using the exact commands shown. Present results as a table with pass/fail/N-A status.

### Repo Settings (via API)
```bash
unset GH_REPO  # it would choose another repo than this checkout
OWNER=$(gh repo view --json owner -q '.owner.login')
REPO=$(gh repo view --json name -q '.name')
echo "auditing $OWNER/$REPO"  # in a fork, `gh repo set-default` chooses: stop if this is the wrong repo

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
| Scanners required | `gh api repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection/required_status_checks --jq '["Actions security","Code security","Dependency CVEs","IaC misconfig"] - .contexts == []'` | `true`: all four are required (run B4b retrofit if not). The command has no pipe, because GitHub splits a table cell at a pipe, also inside backticks |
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
| Trivy in security.yml | `grep -q 'trivy' .github/workflows/security.yml` | Found. Trivy in the compliance job is not enough: that job runs on pushes only |
| Scanner gates in security.yml | `<plugin root>/scripts/check-fleet-scanner-invariants.sh "$OWNER/$REPO"` (plugin root = two folders above this skill's folder; needs PyYAML) | Exit 0: Semgrep, Checkov, Zizmor and Trivy start on PRs and fail on findings. It does not check two things, so read them yourself: `pull_request` has no `types:`, `branches:` or `branches-ignore:` that leaves out normal PRs, and the file list in the `changes` job covers the repo's languages. It reads the file on the default branch. If this checkout's copy is different (`gh api "repos/$OWNER/$REPO/contents/.github/workflows/security.yml" -H "Accept: application/vnd.github.raw"` prints the one it read), the difference must not remove or weaken a scanner |
| Reports summary job | `grep -q 'GITHUB_STEP_SUMMARY' .github/workflows/security.yml` | Found |
| Artifact retention set | `grep -q 'retention-days' .github/workflows/scorecard.yml` | Found where upload-artifact is used |

### CI Speed

Read `b0-speed.md`, run its baseline and check every row of its table. This fills the "CI speed" row below.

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
| CI speed | ✅/❌ | slowest job, its queue time and slowest steps |
| Commit signing | ✅/❌ | SSH or GPG |
| CodeScene | ✅/❌/N-A | quality gates config |
```

After showing results, suggest fixes for any ❌ items referencing the specific section in this skill.

---

