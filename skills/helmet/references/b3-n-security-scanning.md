#### N. Security Scanning Backstop (all repos)

CI backstop for security checks that seatbelt (or local hooks) runs at commit time. Defense-in-depth: catches issues from commits that bypass local hooks (e.g., `SKIP_SEATBELT=1`, no seatbelt installed, direct push from another machine).

**Workflow** (`.github/workflows/security.yml`): install it with "Install a Workflow" in `SKILL.md`. The block below is that text for a repo on `main`, for reading. It uses B2. Workflow Hardening patterns (concurrency, permissions, defaults, timeouts). Path filtering is split: push trigger uses `paths:` directly; PR trigger has no workflow-level path filter — instead a `changes` detection job does job-level gating (see below).

**Required-check-compatible pattern:** If `Actions security` (zizmor) or any other scanner job from security.yml is set as a GitHub required status check, the workflow CANNOT use workflow-level `paths:` filter on the PR trigger — when path filters don't match, the workflow never starts and the required check is reported as absent, blocking merge. Instead, the workflow always starts on PRs, and a `changes` job detects security-relevant files. Scanner jobs use `if: always() && (needs.changes.outputs.security == 'true' || needs.changes.result != 'success')` — running when security-relevant files changed OR when the `changes` job itself failed/cancelled (fail-closed: a broken detector cannot silently bypass required security checks). **GitHub treats skipped jobs as passing for required checks**, so the gate cleanly skips on irrelevant PRs. Push trigger retains path filters (no waste on docs-only main-branch pushes).

```yaml
name: Security

on:
  pull_request:                     # No path filter — workflow always starts on PRs
                                    # (scanner jobs skip via if: when not needed)
  push:
    branches: [main]
    paths:                          # Push trigger keeps path filter (no required-check issue)
      - '.github/**'
      - '**/*.sh'
      - '**/*.js'
      - '**/*.jsx'
      - '**/*.mjs'
      - '**/*.cjs'
      - '**/*.ts'
      - '**/*.tsx'
      - '**/*.mts'
      - '**/*.cts'
      - '**/*.go'
      - '**/*.rs'
      - '**/*.swift'
      - '**/*.java'
      - '**/*.kt'
      - '**/*.kts'
      - '**/*.py'
      - '**/*.yml'
      - '**/*.yaml'
      - '**/package.json'
      - '**/package-lock.json'
      - '**/pnpm-lock.yaml'
      - '**/yarn.lock'
      - '**/go.mod'
      - '**/go.sum'
      - '**/pom.xml'
      - '**/build.gradle*'
      - '**/requirements*.txt'
      - '**/Dockerfile'
      - '**/*.tf'
      - '**/pyproject.toml'
      - '**/uv.lock'
      - '**/Cargo.lock'
      - '**/Cargo.toml'
      - '**/Package.resolved'
      - '**/Package.swift'

concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}  # every main commit gets a full scan

permissions: {}

defaults:
  run:
    shell: bash

jobs:
  # Detect whether this PR/push touches security-relevant files.
  # Scanner jobs below skip via `if:` when false. GitHub treats skipped jobs as
  # passing for required status checks — so scanners can safely be required.
  changes:
    runs-on: ubuntu-latest
    timeout-minutes: 2
    permissions:
      contents: read
    outputs:
      security: ${{ steps.filter.outputs.security }}
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          fetch-depth: 0              # Need full history to diff against base
          persist-credentials: false
      - name: Detect security-relevant changes
        id: filter
        env:
          EVENT_NAME: ${{ github.event_name }}
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
        run: |
          set -eo pipefail
          if [ "$EVENT_NAME" = "push" ]; then
            echo "security=true" >> "$GITHUB_OUTPUT"
            exit 0
          fi
          # Fail-closed: if base SHA unavailable (fork PRs, shallow checkouts),
          # run scanners rather than silently skipping.
          if ! git cat-file -e "$BASE_SHA" 2>/dev/null; then
            echo "::warning::Base SHA $BASE_SHA not available — running scanners (fail-closed)"
            echo "security=true" >> "$GITHUB_OUTPUT"
            exit 0
          fi
          # Capture diff OUTSIDE the if-condition. Bash suspends `set -e` for commands
          # used as `if` test conditions (per `man bash`), so `if git diff ... | grep` would
          # let `git diff` failures fall through to the else branch (fail-OPEN, silent
          # scanner skip). Capturing into a variable with `||` lets us force fail-closed.
          # Pattern is a superset of on: push: paths: globs above — PR scanning is intentionally
          # broader (pyproject.toml, uv.lock, Cargo.lock, Package.resolved added) for safety.
          export LC_ALL=C  # match names as bytes: they need not be valid UTF-8
          # -z: without it git quotes a name with non-ASCII characters ("src/\303\251.ts"),
          # the closing quote defeats the `$` below, and the scanners are skipped. A newline
          # inside a name becomes "_", so each name stays on one line.
          changed_files="$(git diff --name-only -z "$BASE_SHA"...HEAD | tr '\n\0' '_\n')" || {
            echo "::warning::git diff failed — running scanners (fail-closed)"
            echo "security=true" >> "$GITHUB_OUTPUT"
            exit 0
          }
          # Defense-in-depth: any change under .github/ (workflows, scripts, this
          # detector itself) is always security-relevant, independent of the
          # pattern below — so a future edit that accidentally narrows the pattern
          # can't stop a workflow-touching PR from being scanned. (^|/) anchors to
          # a real path segment so e.g. src/my.github/x.js does not match.
          # Capture grep's exit status explicitly rather than testing it directly
          # in an `if` — bash suspends `set -e` for `if` conditions, so a grep
          # exit-2 (I/O/regex error) would otherwise be treated as "false" and
          # fall through to the broader pattern, defeating this block's
          # independence from it. Fail-closed on error to security=true.
          github_grep_status=0
          grep -qE '(^|/)\.github/' <<< "$changed_files" || github_grep_status=$?
          case "$github_grep_status" in
            0) echo "security=true" >> "$GITHUB_OUTPUT"; exit 0 ;;
            1) ;; # no .github/ changes — continue to broader pattern check
            *) echo "::warning::grep (.github check) failed (exit $github_grep_status) — running scanners (fail-closed)"
               echo "security=true" >> "$GITHUB_OUTPUT"; exit 0 ;;
          esac
          # Capture grep's exit status explicitly. Bash suspends `set -e` for commands
          # used as `if` test conditions (per `man bash`) — same class of bug as the
          # git diff case above. A grep exit-2 (regex error, I/O fault) would otherwise
          # be treated as "false" → security=false → silent scanner skip (fail-OPEN).
          # Flagged by Greptile as residual after the prior git-diff fix.
          grep_status=0
          grep -qE '\.(sh|[cm]?[jt]sx?|py|go|rs|swift|java|kts?|yml|yaml|tf)$|\.github/|package\.json|package-lock\.json|pnpm-lock\.yaml|yarn\.lock|(^|/)go\.mod$|go\.sum|(^|/)pom\.xml$|(^|/)build\.gradle[^/]*$|requirements.*\.txt|Dockerfile|pyproject\.toml|uv\.lock|Cargo\.lock|Cargo\.toml|Package\.resolved|Package\.swift' <<< "$changed_files" || grep_status=$?
          case "$grep_status" in
            0) echo "security=true" >> "$GITHUB_OUTPUT" ;;
            1) echo "security=false" >> "$GITHUB_OUTPUT" ;;
            *) echo "::warning::grep failed (exit $grep_status) — running scanners (fail-closed)"
               echo "security=true" >> "$GITHUB_OUTPUT" ;;
          esac

  trivy:
    name: Dependency CVEs
    needs: [changes]
    if: always() && (needs.changes.outputs.security == 'true' || needs.changes.result != 'success')
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Scan dependencies
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: fs
          scanners: vuln
          severity: HIGH,CRITICAL
          ignore-unfixed: true
          exit-code: 1
          skip-dirs: tests

  semgrep:
    name: Code security
    needs: [changes]
    if: always() && (needs.changes.outputs.security == 'true' || needs.changes.result != 'success')
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Install semgrep
        run: pip install --quiet 'semgrep==1.170.0'  # Pin version — unpinned is a supply chain risk; lockstep: see issue #67
      - name: Scan for vulnerabilities
        run: semgrep scan --config p/security-audit --error --exclude tests .

  checkov:
    name: IaC misconfig
    needs: [changes]
    if: always() && (needs.changes.outputs.security == 'true' || needs.changes.result != 'success')
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Install checkov
        run: pip install --quiet 'checkov==3.3.8'  # Pin version — unpinned is a supply chain risk; lockstep: see issue #67
      - name: Scan for misconfigurations
        run: checkov -d . --skip-path tests --quiet --compact

  zizmor:
    name: Actions security
    needs: [changes]
    if: always() && (needs.changes.outputs.security == 'true' || needs.changes.result != 'success')
    runs-on: ubuntu-latest
    timeout-minutes: 5
    permissions:
      contents: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Verify SHA pinning
        run: bash .github/scripts/check-pinned-uses.sh
      - name: Install zizmor
        run: pip install --quiet 'zizmor==1.27.0'  # Pin version — unpinned is a supply chain risk; lockstep: see issue #67
      - name: Scan GitHub Actions workflows
        # INTENTIONAL divergence (sole entry in the shared divergence allowlist, RUN_ZIZMOR_INVOCATION):
        # helmet's own security.yml dogfoods the strict all-severity gate (zizmor --config .zizmor.yml);
        # the installed template ships the consumer default (--min-severity high --min-confidence high)
        # to avoid onboarding friction. Only the run: line below differs between live and template.
        run: zizmor --min-severity high --min-confidence high .github/workflows/

  reports:
    if: always()
    needs: [changes, trivy, semgrep, checkov, zizmor]
    runs-on: ubuntu-latest
    timeout-minutes: 2
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - name: Write summary
        env:
          TRIVY: ${{ needs.trivy.result }}
          SEMGREP: ${{ needs.semgrep.result }}
          CHECKOV: ${{ needs.checkov.result }}
          ZIZMOR: ${{ needs.zizmor.result }}
        run: |
          {
            echo "## Security Backstop"
            echo "| Scanner | Result |"
            echo "|---------|--------|"
            echo "| trivy | $TRIVY |"
            echo "| semgrep | $SEMGREP |"
            echo "| checkov | $CHECKOV |"
            echo "| zizmor | $ZIZMOR |"
          } >> "$GITHUB_STEP_SUMMARY"
          if [[ "$TRIVY" == "failure" || "$SEMGREP" == "failure" || "$CHECKOV" == "failure" || "$ZIZMOR" == "failure" ]]; then
            echo "::error::One or more security scanners failed"
            exit 1
          fi

# end of template (workflow-template.sh looks for this line)
```

**Required file:** `.github/scripts/check-pinned-uses.sh` — see B2. Workflow Hardening for the script.

**Key points:**
- Separate from `compliance` job — compliance handles supply-chain (SBOM, licenses, dep vulns); security handles code/config scanning
- **`changes` detection job + `if:` gating pattern** — workflow always starts on PRs (no path filter), scanner jobs skip when no security-relevant files changed. GitHub treats skipped jobs as passing for required checks, so `Actions security` (zizmor) can safely be set as a required status check via branch protection. See B1b for the `gh api` command to set required checks
- Runs on push AND PRs (unlike compliance which is push-only) — catches issues before merge
- `tests/` excluded from semgrep and checkov to avoid false positives on test fixtures
- `pip install` for Python tools (semgrep, checkov, zizmor) — no additional GitHub Actions to pin/maintain
- security.yml always runs trivy on PRs and pushes; a repo with a push-only compliance trivy job accepts one duplicate push-time scan (~1 runner-minute) — no conditional skip logic to drift or bypass
- **Workflow changes are a high-risk path** — the zizmor job runs SHA pin verification BEFORE zizmor scan; both block on failure. This catches AI-generated workflows that use tags instead of SHA pins
- SHA pin verification uses grep, not pinact CLI — zero extra dependencies, catches `@v4` / `@main` / short SHAs. Local actions (`uses: ./`) and `docker://` refs are exempt
- **Inline version comment is mandatory:** `@<sha> # vX.Y.Z` on the same line. Dependabot reads this comment to track which version the SHA corresponds to and updates both SHA + comment when bumping
- Secrets scanning is NOT here — GitGuardian handles CI-level secrets detection
- Seatbelt users get the same checks locally via PreToolUse hooks; this is the CI fallback
- All four jobs run in parallel (~3 min total wall time)

**GitHub repo/org setting — Actions permissions + SHA pinning (mandatory):**

Configure Actions permissions BEFORE deploying workflows. Without this, `allowed_actions: "local_only"` (GitHub's default for some configurations) causes `startup_failure` on all workflows using external actions — no logs, no jobs, just silent failure.

**Step 1: Set allowed actions** (via API or Settings UI):

```bash
# Set to "selected" — allows github-owned + specific third-party
gh api repos/OWNER/REPO/actions/permissions -X PUT \
  -f allowed_actions=selected -F enabled=true

# Allowlist: github-owned always + specific third-party patterns
gh api repos/OWNER/REPO/actions/permissions/selected-actions -X PUT \
  --input - <<'EOF'
{
  "github_owned_allowed": true,
  "verified_creator_allowed": false,
  "patterns_allowed": [
    "step-security/harden-runner@*",
    "ossf/scorecard-action@*",
    "suzuki-shunsuke/pinact-action@*",
    "aquasecurity/trivy-action@*",
    "dependabot/fetch-metadata@*",
    "hmarr/auto-approve-action@*"
  ]
}
EOF
```

Or via UI: **Settings → Actions → General → Actions permissions → "Allow select actions and reusable workflows"**, then add patterns.

`github_owned_allowed: true` covers actions in the `actions/*` org (`actions/checkout`, `actions/setup-node`, `actions/upload-artifact`, etc.) — but **NOT** `dependabot/*` (separate org despite both being GitHub-owned). Every third-party action — and `dependabot/*` — needs an explicit pattern. Missing a pattern produces silent `startup_failure` with no jobs and no logs (the workflow can't even download the action).

**Step 2: Require SHA pinning:**

In the same Settings page, check **"Require actions to be pinned to a full-length commit SHA"**. This blocks workflow runs if unpinned actions are detected, even before CI jobs start.

**Verify:**
```bash
gh api repos/OWNER/REPO/actions/permissions --jq '.'
# → {"allowed_actions":"selected","enabled":true,"sha_pinning_required":true}
gh api repos/OWNER/REPO/actions/permissions/selected-actions --jq '.'
# → {"github_owned_allowed":true,"patterns_allowed":["step-security/harden-runner@*",...]}
```

This complements the CI grep check (catches at PR time) and pinact (auto-fixes on merge). Together:

| Layer | When | What | Behavior |
|-------|------|------|----------|
| **GitHub setting** | Workflow run | Rejects unpinned actions | Hard block (workflow won't start) |
| **security.yml grep** | Push + PR | Detects `@v4` / `@main` / short SHA | CI failure |
| **Zizmor** | Push + PR | Script injection, dangerous triggers, etc. | CI failure |
| **Pinact** | After merge to main | Auto-pins tags to SHA | Auto-fix |
| **Dependabot** | Weekly | PRs to bump pinned SHAs to latest release | Version freshness |
| **Seatbelt zizmor** | Local commit | Staged workflow issues | WARN |

Pin → detect → fix → **upgrade** → local catch. Without Dependabot, SHA-pinned actions never get updated and workflows slowly go stale.

Dependabot config for `github-actions` ecosystem (already in Section L. Dependabot):
```yaml
- package-ecosystem: "github-actions"
  directory: "/"
  schedule:
    interval: "weekly"
  open-pull-requests-limit: 3
  groups:
    all-actions:
      patterns:
        - "*"
```

Especially valuable for AI-written workflows — LLMs default to version tags (`@v4`) not SHA pins.

**Critical: Dependabot alerts do NOT cover SHA-pinned actions.** GitHub docs state that for GitHub Actions, Dependabot alerts only fire for semantic version refs — not SHA versioning. The Pin → Detect → Fix → Upgrade chain (SHA check + Zizmor + Pinact + Dependabot version updates) is not redundant — it is the **necessary maintenance mechanism** for a SHA pin strategy. Without it, pinned actions silently go stale with no alerts.

**Artifact retention:** Every `upload-artifact` step must set `retention-days` explicitly — GitHub's default is 90 days, which burns through the Free org's 500 MB / Team org's 2 GB monthly budget fast and keeps potentially sensitive scanner output around longer than necessary.

| Artifact class | Retention | Rationale |
|---|---|---|
| Coverage / test reports (PR-time) | **3–7 days** | Codecov + the PR conversation already capture results; raw artifacts only useful for debugging a recent failure |
| Security scanner summaries (PR-time) | **7–14 days** | Slightly longer for triage when the same scanner re-fires across rebases, but no value beyond the PR's lifetime |
| Scorecard SARIF / JSON | **14 days** | Only needed between weekly runs — was 30 (down 2026-05-08), shorter is fine since runs are weekly. Don't go below 14 because the scheduled run can slip |
| Release artifacts (binaries, archives) | **release workflow only — not PR runs** | Built-and-attested release artifacts attach to the GitHub Release directly; do not also upload them as workflow artifacts on PRs (doubles storage, extends retention window unnecessarily) |
| SBOM (push to main) | **30 days** | SBOM is a rolling per-commit snapshot; keep enough history to investigate "which commit introduced this dep?" without paying 90 days |

**Audit rules** (added to B0. Audit Checks):
- `grep -rE 'upload-artifact' .github/workflows/` — for each match, verify a `retention-days:` value within ~5 lines (BSD/GNU grep `-A 5`). Flag missing values and any value > 30 (force a justification).
- Specifically: `scorecard.yml` `retention-days` ≤ 14, coverage upload steps ≤ 7, security uploads ≤ 14. Helmet's own `scorecard.yml` was bumped from 30 → 14 in this PR; cascading to fleet repos happens at the next per-repo helmet run.

**Relationship with local scanning:**
| Scanner | Local (seatbelt/hooks) | CI (security.yml) | CI (compliance job) |
|---------|----------------------|--------------------|--------------------|
| semgrep | Staged files, `p/security-audit` | Full repo, `p/security-audit` | — |
| checkov | Staged IaC files, BLOCK | Full repo, BLOCK | — |
| zizmor | Staged workflows, WARN | All workflows, BLOCK | — |
| trivy | Staged lock files, WARN | — | Full repo, BLOCK (HIGH+CRITICAL) |
| gitleaks | Staged changes, BLOCK | — | — (GitGuardian covers CI) |

