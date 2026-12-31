---
name: helmet
description: >
  Full repo onboarding — bootstraps test infrastructure (Phase A), wires the CI/CD pipeline (Phase B),
  generates a project CLAUDE.md (Phase C), and builds a per-repo CodeGraph index (Phase D).
  Use when onboarding a new repo, setting up tests + CI from scratch, adding Codecov/pinact/SBOM/security scanning,
  auditing pipeline completeness, fixing or speeding up CI, deploying pipeline changes across multiple repos,
  generating/refreshing a repo's CLAUDE.md, or building a tree-sitter code intelligence index.
  Replaces ci-pipeline-setup and test-setup.
---

# Repo Pipeline Setup

Four-phase repo onboarding: **Phase A** bootstraps test infrastructure (language detection, framework detection, test runner + coverage, smoke tests, gold-standard templates). **Phase B** wires the CI/CD pipeline (Codecov, SHA pinning, SBOM, vulnerability scanning, security backstop, Dependabot, commit signing, OpenSSF Scorecard, CodeScene, GitGuardian). **Phase C** generates a project CLAUDE.md by analyzing the repo's tech stack, structure, commands, conventions, and CI configuration — so every new Claude Code session starts with full project context. **Phase D** builds a tree-sitter code knowledge graph via [CodeGraph](https://github.com/colbymchenry/codegraph) — so any agent wired to codegraph answers structural questions (where is X defined, what calls Y, what would break) from the index instead of fanning out grep/Read subagents. Wiring agents is a one-time setup, not part of every run.

## When to Use

**Phase A (Test Infrastructure):**
- Onboarding an existing repo that has application code but no test suite
- CI audit found missing test infrastructure (e.g., Codecov marked N/A)

Phase A needs both a language manifest and application source — see A0. A config-only scaffold (`package.json`, no source) has nothing to test yet; loose source with no manifest has nowhere to install test deps. Both are turned away with a message naming what's missing.

**Phase B (CI/CD Pipeline):**
- Onboarding a new repo into the CI pipeline
- Adding or fixing Codecov, pinact, or GitGuardian for existing repos
- Deploying pipeline changes across multiple repos at once
- Fixing cross-platform CI failures (lightningcss, npm ci, vitest coverage, Swift iOS-only)
- Auditing CI pipeline completeness across the portfolio
- Adding SBOM generation or build provenance attestations
- Setting up SSH commit signing or troubleshooting signature issues
- Configuring Dependabot security alerts or version updates
- Deploying OpenSSF Scorecard or SECURITY.md
- Setting up CodeScene behavioral code analysis on PRs
- Adding security scanning CI backstop (Semgrep, Checkov, Zizmor) for defense-in-depth

**Phase C (CLAUDE.md):**
- Onboarding a new repo — auto-runs after Phase B completes
- Repo has no `.claude/CLAUDE.md` or it contains only boilerplate
- User asks to generate or refresh a project's CLAUDE.md
- Significant infrastructure changes (new test framework, CI additions) made CLAUDE.md stale

**Phase D (CodeGraph Index):**
- Onboarding a new repo with code in a codegraph-supported language — auto-runs after Phase C completes when the `codegraph` CLI is on PATH
- Refreshing the index after a large refactor (codegraph also incrementally re-indexes on file save, so manual refresh is rarely needed)
- Adding code intelligence to a repo that already has tests + CI + CLAUDE.md but no `.codegraph/` index
- User asks to build a code graph or enable structural code search (Phase D only builds the index — to *wire* codegraph into agents, surface the D0 one-time prerequisite instead)

---

## Where Each Section Is

The sections in this table are in `references/`. Read a file when you reach its step, not before. Every other section is in this file.

| Section | File |
|---|---|
| Audit the current repo (the default when no task is given) | `b0-audit.md` |
| CI speed: measure, then cut | `b0-speed.md` |
| Common CI failures & fixes | `b-failures.md` |
| Phase A: tests (A0 to A4) | `a-tests.md` |
| Phase A: gold-standard template test (A3 B, write it before A4) | `a-gold-tests.md` |
| Phase A: property-based test template (A3 C, optional, before A4) | `a-property-tests.md` |
| Phase B: overview, pipeline components, Shipping mode | `b-overview.md` |
| B2 workflow hardening, B3 deploy components, B3.0 cache policy | `b2-hardening.md` |
| A. Tests + coverage (Codecov) | `b3-a-codecov.md` |
| B. Action pinning (pinact) | `b3-b-pinact.md` |
| C, E, F. Compliance: SBOM, license, vulnerabilities | `b3-c-compliance.md` |
| D. Release archive attestation | `b3-d-release-attest.md` |
| G. Release with Cosign | `b3-g-cosign.md` |
| I. Semantic release + commitlint | `b3-i-semantic-release.md` |
| J. OpenSSF Scorecard | `b3-j-scorecard.md` |
| K. Security policy | `b3-k-security-policy.md` |
| L. Dependabot | `b3-l-dependabot.md` |
| H, M. Commit signing with SSH | `b3-m-signing.md` |
| N. Security scanning backstop | `b3-n-security-scanning.md` |
| O. CodeScene | `b3-o-codescene.md` |
| P. Admin bypass audit | `b3-p-bypass-audit.md` |
| Q. Scheduled CVE re-scan | `b3-q-cve-rescan.md` |
| Phase B: key decisions | `b-decisions.md` |
| Phase C: CLAUDE.md | `c-claude-md.md` |
| Phase D: CodeGraph index | `d-codegraph.md` |

## Install a Workflow

Do not retype these six workflows. Copy helmet's own live file from `.github/workflows/` at the root of this plugin (`../../.github/workflows/` from this skill's folder): `security.yml`, `pinact.yml`, `scorecard.yml`, `scheduled-cve-scan.yml`, `dependabot-auto-merge.yml` and `bypass-audit.yml`. If that folder is not there, the plugin is not fully installed: stop and tell the user. In Shipping mode, never add `dependabot-auto-merge.yml`; `bypass-audit.yml` is optional there (see "Shipping Mode").

If a file with that name is already in the target repo, do not overwrite it: compare the two and keep the repo's own changes. If that path, `.github` or `.github/workflows` is a symlink, stop and ask the user.

Some lines are only right for helmet itself. Change them in the copy. If the text to change is not in the file, stop and tell the user: this table is out of date.

| File | Change |
|---|---|
| `security.yml` | `zizmor --config .zizmor.yml .github/workflows/` to `zizmor --min-severity high --min-confidence high .github/workflows/`. The config file lists exceptions for helmet's own files. The job also needs `.github/scripts/check-pinned-uses.sh` (see B2, in `b2-hardening.md`). |
| `scorecard.yml` | `publish_results: true` to `publish_results: false`. `true` sends the results to a public database; the owner of a public repo decides that (see J). |
| `security.yml`, `pinact.yml`, `bypass-audit.yml`, only when the default branch is not `main` | `branches: [main]` to the branch name in quotes, for example `branches: ['release/2.x']`. In `bypass-audit.yml`, also `.base.ref == "main"` and the messages that name `main`. If the name has characters other than letters, digits, `/`, `.`, `_` and `-`, stop and ask the user: `+`, `!` and quotes mean something else in these places. |

---

## B1. Process

### B1a. Detect Stack

```bash
cd /path/to/repo  # <- Replace with the actual repository path
ls package.json pyproject.toml go.mod Cargo.toml Package.swift build.gradle.kts pom.xml 2>/dev/null
```

### B1b. Configure Repo Settings

Configure repo settings via API BEFORE deploying workflows. Without this, `allowed_actions: "local_only"` causes silent `startup_failure` on all workflows using external actions.

**Important:** a 409 Conflict from the Actions calls in Step 1 means the organization controls that setting. Its policy covers every repo in the organization, so do not change it: stop, show the user the error, and let them decide.

**Step 1: before the workflows are deployed.** Run this as one script, so that an `exit` stops all of it. On a repo that already has them, it turns off auto-merge, the approval by Actions and the Dependabot opt-in until Step 3; tell the user.

```bash
OWNER="owner"
REPO="repo"
# The mode settled before Phase B: 1 = Shipping (user asked for it), 0 = standard.
# Detection below can only raise it to 1 — see "Shipping Mode".
SHIPPING_MODE="<0 or 1>"
case "$SHIPPING_MODE" in
  0|1) ;;
  *) echo "ERROR: set SHIPPING_MODE to the mode settled before Phase B (0 or 1)" >&2; exit 1 ;;
esac
# Resolve the default branch up front — the read calls below build
# paths from it (repos/.../branches/$DEFAULT_BRANCH/protection). Fail closed on a
# failed or empty lookup so the script can't apply repo settings and THEN 404 on an
# empty branch path, leaving the repo half-configured.
DEFAULT_BRANCH=$(gh api "repos/$OWNER/$REPO" --jq '.default_branch') \
  || { echo "ERROR: could not resolve default branch for $OWNER/$REPO" >&2; exit 1; }
# The name is interpolated raw into the REST paths below (branches/$DEFAULT_BRANCH/
# protection) — those are NOT URL-encoded. Refuse empty names, and names with
# characters that would need encoding ('/', '%', '#', spaces, …), rather than
# silently addressing the wrong path after repo settings were already applied.
# Branches with such names are rare as a default; encode manually if you hit this.
case "$DEFAULT_BRANCH" in
  ''|*[!A-Za-z0-9._-]*)
    echo "ERROR: default branch '$DEFAULT_BRANCH' is empty or needs URL-encoding for the API paths below — handle manually" >&2
    exit 1 ;;
esac

# ── Shipping opt-in detection (see "Shipping Mode") ──
# A verify-* skill on the default branch forces Shipping mode. Fail closed: only
# a 404 means "no .cursor/skills" — any other error stops before anything changes.
DETECT_STDERR=$(mktemp)
if VERIFY=$(gh api "repos/$OWNER/$REPO/contents/.cursor/skills?ref=$DEFAULT_BRANCH" \
      --jq '[.[] | select(.type=="dir" and (.name|startswith("verify-"))) | .name] | join(",")' 2>"$DETECT_STDERR"); then
  if [ -n "$VERIFY" ]; then
    SHIPPING_MODE=1
    echo "Shipping opt-in detected ($VERIFY) — SHIPPING_MODE=1"
  fi
elif ! grep -q 'HTTP 404' "$DETECT_STDERR" \
     || ! gh api "repos/$OWNER/$REPO/contents?ref=$DEFAULT_BRANCH" --silent 2>>"$DETECT_STDERR"; then
  # A 404 only means "absent" if the token can read contents at all — GitHub
  # also answers 404 for a private repo the token cannot read.
  echo "ERROR: cannot read .cursor/skills on $DEFAULT_BRANCH:" >&2
  cat "$DETECT_STDERR" >&2
  rm -f "$DETECT_STDERR"
  exit 1
fi
rm -f "$DETECT_STDERR"

# Commit whose check-runs stand for "this repo's checks" (the Shipping
# reporter checks). Each use reads HEAD at that moment unless CHECK_SHA is
# set. Jobs that run only on pull_request (commitlint, version-drift) never report
# on a default-branch HEAD — set CHECK_SHA to a PR head for those.

# ── Shipping preconditions — before any repo mutation below ──
# Report and stop. Never flip visibility or drop a required check here; those
# are the operator's calls.
if [ "$SHIPPING_MODE" = 1 ]; then
  [ "$(gh api "repos/$OWNER/$REPO" --jq '.private')" = true ] || {
    echo "error: Shipping mode needs a private repo (or visibility could not be read) — fix it yourself, then re-run" >&2
    exit 1
  }
  LOCK="$(git rev-parse --show-toplevel)/.github/required-checks.lock" || {
    echo "error: cannot resolve repo root to read required-checks.lock" >&2; exit 1; }
  if [[ -f "$LOCK" ]]; then
    NON_ACTIONS=$(jq '[.required[] | select(.source_app != "github-actions")] | length' "$LOCK") \
      || { echo "error: cannot parse required-checks.lock" >&2; exit 1; }
    [ "$NON_ACTIONS" = 0 ] || {
      echo "error: Shipping mode needs every required check reported by GitHub Actions — $NON_ACTIONS lock entries are not; move them to .advisory or drop them" >&2
      exit 1
    }
  fi
  # Shipping pins every required check to GitHub Actions. Check the names already
  # required — the lock's AND the live protection's (the lock may be absent or
  # stale) — against what GitHub Actions actually reported on CHECK_SHA. A live
  # check pinned to another app stops here: re-pinning it is not for this script to decide.
  PROT_STDERR=$(mktemp)
  if ! LIVE=$(gh api "repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection/required_status_checks" \
        --jq 'if any((.checks // [])[]; .app_id != null and .app_id != -1 and .app_id != 15368)
              then error("a live required check is pinned to a non-GitHub-Actions app — re-pinning it is your call; fix it, then re-run")
              else ((.contexts // []) + [(.checks // [])[].context]) | .[] end' 2>"$PROT_STDERR"); then
    grep -q 'HTTP 404' "$PROT_STDERR" \
      || { echo "error: cannot read live required checks:" >&2; cat "$PROT_STDERR" >&2; rm -f "$PROT_STDERR"; exit 1; }
    LIVE=""  # 404: no protection yet
  fi
  rm -f "$PROT_STDERR"
  LOCKED=""
  if [[ -f "$LOCK" ]]; then
    LOCKED=$(jq -r '.required[].name' "$LOCK") || { echo "error: cannot parse required-checks.lock" >&2; exit 1; }
  fi
  # Nothing required yet (fresh repo, no lock): no reporters to confirm, and HEAD
  # may not exist on GitHub. protect-branch.sh covers the final list in Step 2.
  if [ -n "$LOCKED$LIVE" ]; then
    # Capture first, sort second: in a pipe, sort's status would hide a gh failure.
    REPORTED=$(gh api --paginate "repos/$OWNER/$REPO/commits/${CHECK_SHA:-$(git rev-parse HEAD)}/check-runs" \
        --jq '.check_runs[] | select(.app.id == 15368) | .name') \
      || { echo "error: cannot read check-runs to confirm reporters" >&2; exit 1; }
    REPORTED=$(LC_ALL=C sort -u <<<"$REPORTED")
    MISSING=$(printf '%s\n%s\n' "$LOCKED" "$LIVE" | sed '/^$/d' | LC_ALL=C sort -u \
      | LC_ALL=C comm -23 - <(printf '%s\n' "$REPORTED"))
    [ -z "$MISSING" ] || {
      echo "error: Shipping mode pins checks to GitHub Actions, but it did not report these required checks on ${CHECK_SHA:-HEAD}:" >&2
      printf '%s\n' "$MISSING" >&2
      exit 1
    }
  fi
fi

# ── Repo settings (merge, branch cleanup) ──
# Auto-merge is off until Step 3 turns it on after branch protection: without required
# checks, it would merge a PR at once. In Shipping mode it stays off.
gh api "repos/$OWNER/$REPO" -X PATCH \
  -F allow_merge_commit=false \
  -F allow_squash_merge=true \
  -F allow_rebase_merge=false \
  -F allow_update_branch=true \
  -F delete_branch_on_merge=true \
  -F allow_auto_merge=false \
  --silent \
  || { echo "error: repo settings PATCH failed — stopping before anything else is configured" >&2; exit 1; }

# ── Actions permissions ──
# Set to "selected" — allows github-owned + specific third-party
gh api "repos/$OWNER/$REPO/actions/permissions" -X PUT \
  -f allowed_actions=selected -F enabled=true -F sha_pinning_required=true --silent \
  || { echo "error: Actions permissions PUT failed — on a 409 the organization decides: ask the user" >&2; exit 1; }

# The Dependabot opt-in is off until Step 3 too. "false" also overrides an organization
# variable; deleting this one would not.
gh variable set DEPENDABOT_AUTO_APPROVE --body false --repo "$OWNER/$REPO" \
  || { echo "ERROR: could not turn DEPENDABOT_AUTO_APPROVE off" >&2; exit 1; }

# Workflows get a read-only token and may not approve PRs. Step 3 allows the approval in
# standard mode only: in Shipping mode, anything that merges on its own skips the verification.
gh api "repos/$OWNER/$REPO/actions/permissions/workflow" -X PUT --silent \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false \
  || { echo "ERROR: could not set workflow permissions — on a 409 the organization decides: ask the user" >&2; exit 1; }

if [ "$SHIPPING_MODE" = 1 ]; then
  # Removing the workflow does not cancel auto-merge already queued on an open
  # PR; such a PR would still merge on green checks without Shipping verification.
  # Fail closed at the list limit: an unseen PR may still have auto-merge queued.
  OPEN_PRS=$(gh pr list --repo "$OWNER/$REPO" --state open --limit 1000 \
      --json number,autoMergeRequest) \
    || { echo "ERROR: cannot list open PRs to cancel queued auto-merge" >&2; exit 1; }
  [ "$(jq 'length' <<<"$OPEN_PRS")" -lt 1000 ] \
    || { echo "ERROR: 1000+ open PRs — cancel queued auto-merge by hand, then re-run" >&2; exit 1; }
  AUTO_PRS=$(jq -r '.[] | select(.autoMergeRequest != null) | .number' <<<"$OPEN_PRS")
  for n in $AUTO_PRS; do
    gh pr merge "$n" --repo "$OWNER/$REPO" --disable-auto \
      || { echo "ERROR: could not cancel auto-merge on #$n" >&2; exit 1; }
  done
  echo "Dependabot auto-merge: OFF (Shipping mode — do not deploy dependabot-auto-merge.yml)"
fi

# Allowlist: github-owned always + specific third-party patterns
# (Shipping mode: hmarr/auto-approve-action@* is dropped — nothing there may approve PRs)
set -o pipefail   # a jq failure must stop the script too
jq --arg ship "$SHIPPING_MODE" \
  'if $ship == "1" then .patterns_allowed -= ["hmarr/auto-approve-action@*"] else . end' <<'EOF' \
  | gh api "repos/$OWNER/$REPO/actions/permissions/selected-actions" -X PUT --input - \
  || { echo "error: selected-actions allowlist PUT failed" >&2; exit 1; }
{
  "github_owned_allowed": true,
  "verified_allowed": false,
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
echo "SHIPPING_MODE=$SHIPPING_MODE (Step 3 needs this value)"
```

Add patterns for any additional third-party actions the repo uses (e.g., `anchore/sbom-action@*`, `aquasecurity/trivy-action@*`, `codecov/codecov-action@*`).

**Step 2: after the workflows have run on a PR.** GitHub accepts a check as required only after it has run once. Use the PR's head commit: some checks (commitlint, version-drift) never run on the default branch.

```bash
SKILL="/path/to/skills/helmet"   # the base directory of this skill
OWNER="owner"; REPO="repo"
CHECK_SHA="<head commit of the PR>"
RUNS=$(gh api "repos/$OWNER/$REPO/commits/$CHECK_SHA/check-runs?per_page=100" --paginate --jq '.check_runs[].name') \
  || { echo "error: cannot read the check runs of $CHECK_SHA" >&2; exit 1; }
sort -u <<<"$RUNS"
```

Show the user the list and let them confirm which checks become required, and which of those run the tests:

- **Required by default:** the repo's test checks, `commitlint` and `version-drift` if the repo has them, and the four scanners: `Actions security` (zizmor), `Code security` (semgrep), `Dependency CVEs` (trivy), `IaC misconfig` (checkov). Test names differ per repo (`test (ubuntu-latest)`, `coverage`, `unit`, …). Without the scanners, a Dependabot PR with a known CVE can merge when only the tests pass. A scanner job that is skipped counts as passed, so it does not block other PRs.
- **Advisory by default:** external AI reviewers (CodeRabbit, Greptile, cubic), because a PR waits forever when the service is down, and CodeScene.

In the same PR, write these names to `.required` in `.github/required-checks.lock` and every other PR job to `.advisory` (see B1c). Copy `scripts/check-required-checks.sh` from the root of this plugin (`../../scripts/` from this skill's folder) to `scripts/`, and run `./scripts/check-required-checks.sh --local-only`: it must exit 0. Push, wait for the checks, and set `CHECK_SHA` to the new head commit. Then run this with `--dry-run` first, show the user what it would write, and run it again without:

```bash
"$SKILL/scripts/protect-branch.sh" --dry-run --sha "$CHECK_SHA" \
  --test "<test check name>" "$OWNER/$REPO" "commitlint" "Actions security" "Code security" "Dependency CVEs" "IaC misconfig"
```

- List exactly the names in the lock. Pass each test check with `--test`, add the others (such as `version-drift`) at the end, and leave out the ones this repo does not have.
- Nobody may edit the protection of the branch while it runs.
- On an unprotected branch it applies helmet's defaults. On a protected branch it writes only the required checks (in Shipping mode also `strict` and `enforce_admins`); it does not send reviews or push restrictions. It stops if the branch requires a check that is not in your list; ask the user before you add or remove one. It also stops if the branch is protected but "Require status checks to pass" is off; the user turns that on in the branch's settings first. A required check that is a commit status and not a check run also stops it, because it cannot see who reports that. The user then sets the whole list by hand, and Step 3 is left out: its three commands need the user's own confirmation that the branch is protected.
- Add `--shipping` in Shipping mode. If the default branch has a `verify-*` skill, the script stops without it. It pins every check to GitHub Actions and turns on `strict` and `enforce_admins`.

**Step 3: auto-merge, only in standard mode, after Step 2 succeeded.** Ask the user first. With it, a PR can merge as soon as its required checks pass, and GitHub Actions approves safe Dependabot PRs, which counts as a review. If the user says no, skip this step: the Dependabot workflow then only comments.

```bash
SHIPPING_MODE="<the value that Step 1 printed last>"
[[ "$SHIPPING_MODE" == 0 ]] || { echo "error: only in standard mode (SHIPPING_MODE=0)" >&2; exit 1; }
# Continue only if Step 2 has nothing left to write. Use the same arguments as there.
PLAN=$("$SKILL/scripts/protect-branch.sh" --dry-run --sha "$CHECK_SHA" \
  --test "<test check name>" "$OWNER/$REPO" "commitlint" "Actions security" "Code security" "Dependency CVEs" "IaC misconfig") || exit 1
if [[ "$PLAN" != *$'\n'"nothing to write: "* ]]; then echo "error: run Step 2 first" >&2; exit 1; fi
# The variable comes last, because only "true" makes the workflow approve.
gh api "repos/$OWNER/$REPO" -X PATCH -F allow_auto_merge=true --silent \
  && gh api "repos/$OWNER/$REPO/actions/permissions/workflow" -X PUT --silent \
       -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true \
  && gh variable set DEPENDABOT_AUTO_APPROVE --body true --repo "$OWNER/$REPO" \
  || echo "a command failed" >&2
# A command that reports an error can still have changed its setting: only the read-back counts.
DONE=1
show() { local v; v=$(gh api "$2" --jq "$3") || v=UNKNOWN; echo "$1: $v"; [[ "$v" == "$4" ]] || DONE=0; }
show "auto-merge" "repos/$OWNER/$REPO" .allow_auto_merge true
show "approval by Actions, workflow token" "repos/$OWNER/$REPO/actions/permissions/workflow" \
  '"\(.can_approve_pull_request_reviews), \(.default_workflow_permissions)"' "true, read"
show "DEPENDABOT_AUTO_APPROVE" "repos/$OWNER/$REPO/actions/variables/DEPENDABOT_AUTO_APPROVE" .value true
[[ "$DONE" == 1 ]] || { echo "error: not finished; the lines above show what is on now" >&2; exit 1; }
```

If it is not finished, tell the user what these lines show, and do not treat `UNKNOWN` as off. The Dependabot workflow approves and merges only when `DEPENDABOT_AUTO_APPROVE` is `true`. A 409 from the second command means the organization does not let Actions approve PRs: leave it like that and merge safe Dependabot PRs by hand. After any other error, run the block again, or turn all three off with the same commands and `false`.

**Step 4: verify, after that PR is merged.** Run the target repo's own copy of the drift check, because it reads the lock of the repo it is in:

```bash
gh api "repos/$OWNER/$REPO" --jq '{allow_merge_commit, allow_squash_merge, allow_rebase_merge, allow_update_branch, delete_branch_on_merge, allow_auto_merge}'
gh api "repos/$OWNER/$REPO/actions/permissions" --jq '{allowed_actions, sha_pinning_required}'
./scripts/check-required-checks.sh --strict-remote
```

It must exit 0. Surface (e) names every PR job that is in neither `.required` nor `.advisory`. One exception: if none of the required checks runs on the default branch, `[c]` reports drift because it cannot see who reports them. Tell the user that this part is not verified. In Shipping mode, also run the Verify block in "Shipping Mode".

**Branch protection notes:**
- `strict: true` requires the PR branch to be up-to-date with main before merging (works with `allow_update_branch`)
- **Job name resolution:** GitHub uses the `name:` field if present, otherwise the YAML job key. Example: a job key `zizmor` with `name: Actions security` appears as "Actions security" in status checks. Always verify with `gh api "repos/$OWNER/$REPO/commits/<sha>/check-runs" --jq '.check_runs[].name' | sort -u`
- **Required check prerequisite:** each check must have at least one recorded run on the repository for GitHub to accept it as a required check. Run workflows at least once before setting protection
- `enforce_admins: false` lets repo owner bypass (solo dev escape hatch). **Exit condition:** allowed only while the repo has a single human maintainer. When a second contributor receives write/admin access, flip this to `true` (or migrate to a ruleset with "Do not allow bypassing" enabled) — the bypass-audit workflow flags admin direct-pushes after the fact but cannot prevent them, so the escape hatch is not a team-safe policy. Document the trigger ("when N>1 maintainers, flip enforce_admins") in the project's CLAUDE.md if you anticipate the change
- `required_pull_request_reviews: null` skips review requirement — solo dev doesn't need self-approval. For repos that DO require reviews, `dependabot-auto-merge.yml` satisfies the gate by setting `can_approve_pull_request_reviews: true` on the repo's workflow permissions (configured above): the workflow's `hmarr/auto-approve-action` posts an approving review as `github-actions[bot]`. On enterprise-restricted repos where that setting is blocked at the enterprise level (PUT returns 409 Conflict), the workflow runs in **annotate-only mode** — `vars.DEPENDABOT_AUTO_APPROVE` is `false`, so the approve + auto-merge steps skip cleanly and only the manual-review comment fires for major / production-direct minor bumps. Safe bumps on annotate-only repos must be merged manually.
- `bypass_pull_request_allowances: { apps: ["dependabot"] }` on branch protection was previously documented as a fallback for enterprise-restricted repos, but does NOT work in practice: GitHub auto-merge evaluates branch protection from the perspective of the user that *enabled* auto-merge (`github-actions[bot]` from this workflow's `gh pr merge --auto`), not the PR author. The bypass list contains `dependabot`, not `github-actions[bot]`, so bypass never applies. Empirically confirmed on Dive-And-Dev/perch#38 (2026-05-08): all CI green, bypass set, PR sat BLOCKED indefinitely. Do not rely on this mechanism.
- Without branch protection, `allow_auto_merge` merges immediately with no checks — always pair them
- **Renaming a job's `name:` field silently breaks required check enforcement** — the old name stays in branch protection but no longer matches any check, causing PRs to hang. Always update branch protection when renaming job display names

### B1c. Required-Check Name Registry + Source-App Lock

GitHub branch protection finds required checks by name. A write can also name the app that must report the check (`app_id`; B1b sends it, and -1 means any app). Without it, GitHub picks the app that last reported the check, or any app. Two failure modes follow:

1. **Silent rename break.** A job's `name:` (or job key, when no name is set) is renamed in a workflow .yml. The old name remains in branch protection's `contexts:` list, never matches any check on subsequent PRs, and PRs hang on a "pending" required check that never resolves. There is no error message — just a PR that never goes green.
2. **Same-name spoofing / app drift.** A different integration starts posting a status under the same name (intentional migration that wasn't reviewed, or accidental clash). Branch protection accepts the new reporter without flagging the change.

A third failure mode that doesn't depend on the lock at all but compounds with the first two:

3. **Cross-workflow check-name collision.** Two workflows post a status check under the same effective name. Branch protection identifies required checks by name only — when names collide, GitHub's API picks one reporter and silently ignores the other. Accidental copy-paste, ill-considered renames, and matrix templates that resolve identically across workflows are all common sources. The collision is invisible until the wrong reporter's status determines merge eligibility.

All three are addressed by recording each required check in `.github/required-checks.lock` alongside the workflow file and expected reporting app, and running `scripts/check-required-checks.sh` to verify drift across five surfaces:

- **(a) Lock vs workflow source** — every required entry maps to a job (by `name:` field or bare job key) in the declared workflow file. Catches mismatched renames before deploy.
- **(b) Lock vs branch protection** — `lock.required[].name` (set) equals server's `required_status_checks.contexts` (set). Catches lock-vs-server desync.
- **(c) Lock vs reporter** — the most recent check-run for each required name has `app.slug == source_app`. Catches integration migration / spoofing.
- **(d) Workflow check-name uniqueness** — every effective check name across all workflows is globally unique. Catches collisions before they get promoted into the lock; runs even when the lock is empty (early onboarding).
- **(e) Merge-gate registry completeness** — every job in a `pull_request`-triggered workflow is recorded in the lock, under `.required` or `.advisory`. Unlike (a)-(d) this is not an inconsistency check: the lock, the workflows, and the server can all agree perfectly while the gate requires lint and scanners and NO TEST AT ALL because the lock simply omits the test job — fail-open, and invisible to every other surface.

**Lock file** (`.github/required-checks.lock`) — JSON, declarative, no `_doc` keys are interpreted by tools (they're for humans):

```json
{
  "_doc": ["see scripts/check-required-checks.sh and SKILL.md B1c"],
  "required": [
    { "name": "version-drift",     "source_app": "github-actions", "workflow": ".github/workflows/tests.yml",    "job": "version-drift" },
    { "name": "commitlint",        "source_app": "github-actions", "workflow": ".github/workflows/tests.yml",    "job": "commitlint" },
    { "name": "Actions security",  "source_app": "github-actions", "workflow": ".github/workflows/security.yml", "job": "zizmor" },
    { "name": "Code security",     "source_app": "github-actions", "workflow": ".github/workflows/security.yml", "job": "semgrep" },
    { "name": "Dependency CVEs",   "source_app": "github-actions", "workflow": ".github/workflows/security.yml", "job": "trivy" },
    { "name": "IaC misconfig",     "source_app": "github-actions", "workflow": ".github/workflows/security.yml", "job": "checkov" }
  ],
  "advisory": []
}
```

Recognized `source_app` values: the slug of the app that reports the check: `github-actions` (in-repo workflow), `codescene-delta-analysis`, `gitguardian`, and others. Copy it from the check run: `gh api "repos/OWNER/REPO/commits/SHA/check-runs?per_page=100" --paginate --jq '.check_runs[] | [.name, .app.slug] | @tsv'`. The script treats anything other than `github-actions` as an external app and skips the workflow-file check for it.

**Matrix-derived check names** — when a workflow job uses `strategy.matrix`, GitHub renders each combination as `<base> (<label>)` where `<base>` is the explicit `name:` (or bare job key) and `<label>` is the comma-joined matrix values. Each rendered name appears as a separate context in branch protection. Express each one in the lock with an optional `matrix_value` field holding the literal label content:

```json
{
  "required": [
    { "name": "test (ubuntu-latest)", "source_app": "github-actions", "workflow": ".github/workflows/tests.yml", "job": "test", "matrix_value": "ubuntu-latest" },
    { "name": "test (macos-latest)",  "source_app": "github-actions", "workflow": ".github/workflows/tests.yml", "job": "test", "matrix_value": "macos-latest" },
    { "name": "Lint (ubuntu-latest, 18)", "source_app": "github-actions", "workflow": ".github/workflows/tests.yml", "job": "lint", "matrix_value": "ubuntu-latest, 18" }
  ]
}
```

Surface (a) compares the lock's `name` against `<base> (<matrix_value>)`; surfaces (b)/(c) use the rendered `name` directly (no special handling needed since branch protection and check-runs both report the rendered form); surface (d) reads workflow YAML directly and ignores `matrix_value` entirely. Omit `matrix_value` for non-matrix jobs — empty / absent / null all behave the same as a flat entry. Surface (a) does *not* parse the workflow's `strategy.matrix` block to verify a matrix is actually present; it only checks that `name` equals `<base> (<matrix_value>)`. Setting `matrix_value` on a non-matrix job *with* a self-consistent `name` will pass surface (a) — but the user-facing failure shows up downstream as a hung PR (branch protection ends up requiring a context name that no check posts under). The drift detector won't pinpoint that misuse, so keep `matrix_value` off non-matrix jobs.

**Drift detector** (`scripts/check-required-checks.sh`) — exit 0 = clean, exit 1 = drift, exit 2 = config error.

```bash
./scripts/check-required-checks.sh                    # full check (a)+(b)+(c)+(d)+(e)
./scripts/check-required-checks.sh --local-only       # (a)+(d)+(e) only — no API calls
./scripts/check-required-checks.sh --strict-remote    # turn (b)/(c) "couldn't verify" into drift
./scripts/check-required-checks.sh --owner X --repo Y # override repo target
```

**When to run:**
- Before any branch-protection change (PATCH on `/required_status_checks`).
- Before deploying a workflow rename or job restructure.
- Periodically as a CI lint (suggest weekly via cron or as part of helmet `--check`).

**Maintenance discipline (the rename dance):** when intentionally renaming, removing, or adding a required check, update all three sides in this order:

1. Edit `.github/required-checks.lock` (lock).
2. Edit the workflow's `name:` field or job key (source).
3. Run `gh api -X PATCH repos/OWNER/REPO/branches/main/protection/required_status_checks` with the updated `checks`, each with its `app_id` (server). With plain `contexts`, GitHub picks the app itself, and that can replace the pins that B1b set. Use PATCH not PUT — see B4b for the idempotent pattern.
4. Run `scripts/check-required-checks.sh` and confirm zero drift on all five surfaces.

Skipping any step leaves the surfaces out of sync, which is exactly what the lock is supposed to prevent.

**(c)-check limitations:** PR-only checks (e.g., `version-drift`, `commitlint` which only run on `pull_request` events) won't appear on a main-branch commit's check-runs. The script walks back through up to 10 recent commits looking for one with check-runs, but for those PR-only checks, expect "no check-run named X — skipping app check" warnings. This is conservative correct: the script never falsely flags drift on a check it didn't see, only on a check whose reporting app actually disagrees with the lock.

**(d)-check scope and limitations:** Walks every top-level workflow file in `.github/workflows/*.{yml,yaml}` and flags any duplicate effective check name regardless of whether the duplicates sit in different workflow files or in the same workflow file — two jobs with the same explicit `name:` value in one workflow are caught the same way as a cross-workflow collision. Reusable workflow callees (`uses: ./.github/workflows/foo.yml`) and composite-action checks aren't walked. Matrix templates with `${{ matrix.* }}` interpolation are stored as their literal template string, so two workflows sharing the same template across files will be flagged (their rendered names will collide for matching matrix values). Within-workflow matrix expansion to distinct values is not flagged because GitHub's runtime renders each combination uniquely.

### B4. Multi-Repo Deployment

```bash
REPOS="repo1 repo2 repo3"

# Deploy pinact + codecov in one pass
for repo in $REPOS; do
  (
    cd "/Volumes/Work/Projects/$repo" || { echo "SKIP $repo: directory not found"; exit 1; }

    # Detect stack
    LANG="unknown"
    [ -f package.json ] && LANG="javascript"
    [ -f pyproject.toml ] && LANG="python"
    [ -f go.mod ] && LANG="go"
    [ -f Cargo.toml ] && LANG="rust"
    [ -f Package.swift ] && LANG="swift"

    echo "── $repo ($LANG) ──"

    # Fix version comments before committing
    pinact run --fix .github/workflows/*.yml 2>/dev/null

    git add .github/workflows/ codecov.yml
    git commit -m "ci: add full pipeline (tests+coverage, pinact)" || { echo "FAIL $repo: commit failed"; exit 1; }
    git push || { echo "FAIL $repo: push failed"; exit 1; }
  ) || echo "WARN: $repo failed, continuing..."
done
```

### B4b. Retrofit Required Checks (existing helmet-onboarded repos)

Branch-protection update without a code change; only a repo with a lock also needs a PR (see below). Use when an existing
repo deployed helmet's `security.yml` but the scanners aren't required-checks.
Idempotent: re-adds existing required checks unchanged.

The PATCH sends `checks`, not `contexts`: live pins stay as they are, and an added
scanner is pinned to GitHub Actions (app_id 15368).

If the repo has a `.github/required-checks.lock`, open a PR there that moves each added
scanner to `.required` (see B1c). Until then, its drift check reports a difference.

**Shipping-mode repos** (a `verify-*` skill on the default branch, detected as
B1b does): a repo with a required check
that is unpinned or pinned to another app is refused; fix it via B1b, which
verifies who reports each check. Run the "Shipping Mode" Verify
block afterwards.

**Requires `bash`** (uses arrays — scanner names contain spaces, so POSIX
word-splitting won't work). macOS ships bash 3.2+, sufficient.

```bash
#!/usr/bin/env bash
set -u

# Edit this list per use. Slugs are "OWNER/repo".
REPOS=("OWNER/repo1" "OWNER/repo2")

# Scanner names that helmet's security.yml emits (job-level skip pattern means
# these always report a result on every PR — pass or skip-counted-as-pass).
SCANNERS=("Actions security" "Code security" "Dependency CVEs" "IaC misconfig")

for full in "${REPOS[@]}"; do
  echo "── $full ──"
  DEFAULT_BRANCH=$(gh api "repos/$full" --jq '.default_branch' 2>/dev/null) || {
    echo "  ❌ cannot read repo metadata"; continue
  }
  if [ -z "$DEFAULT_BRANCH" ]; then
    echo "  ❌ no default branch resolved"; continue
  fi

  # Single fetch — extract both fields locally. Avoids a second round-trip
  # and the TOCTOU window where strict and contexts could reflect different
  # protection states if the policy is mutated between two API calls.
  PROT_RAW=$(gh api "repos/$full/branches/$DEFAULT_BRANCH/protection/required_status_checks" 2>/dev/null)
  if [ -z "$PROT_RAW" ]; then
    echo "  ❌ no branch protection on $DEFAULT_BRANCH (set up via B1b first)"; continue
  fi
  STRICT_CUR=$(echo "$PROT_RAW" | jq -c '.strict')
  # Union both fields: Shipping repos store app-pinned `checks`; GitHub
  # mirrors their names into `contexts`, but don't depend on that.
  CURRENT=$(echo "$PROT_RAW" | jq -c '((.contexts // []) + ((.checks // []) | map(.context))) | unique')

  # Shipping repos keep every required check pinned to GitHub Actions. The
  # contents API reads the default branch when no ref is given. A 404 on
  # .cursor/skills means "not Shipping" only when repo contents are readable.
  if SKILLS=$(gh api "repos/$full/contents/.cursor/skills" \
        --jq '[.[] | select(.type=="dir" and (.name|startswith("verify-")))] | length' 2>&1); then
    [ "$SKILLS" != 0 ] && SHIP=1 || SHIP=0
  elif grep -q 'HTTP 404' <<<"$SKILLS" && gh api "repos/$full/contents" --silent 2>/dev/null; then
    SHIP=0
  else
    echo "  ❌ cannot tell whether $full is a Shipping repo"; continue
  fi
  # Only re-pin what B1b already pinned: an unpinned (null/-1) or foreign-app
  # check may not be reported by Actions, and B1b is what verifies reporters.
  # No required checks at all passes (nothing to re-pin); a context with no
  # matching pinned check does not.
  if [ "$SHIP" = 1 ] && ! echo "$PROT_RAW" | jq -e \
       '(.strict | type == "boolean")
        and ((.checks // []) | all(.app_id == 15368))
        and (((.contexts // []) - ((.checks // []) | map(.context))) | length == 0)' >/dev/null; then
    echo "  ❌ Shipping repo has a required check not pinned to GitHub Actions — fix it via B1b"; continue
  fi

  # Discover scanners that have actually run on the repo recently — only add
  # ones with a recorded run, otherwise GitHub rejects them as required checks.
  RECENT_SHA=$(gh api "repos/$full/commits" --jq '.[0].sha' 2>/dev/null)
  AVAILABLE='[]'
  if [ -n "$RECENT_SHA" ]; then
    # --paginate is required: the default `/check-runs` page size is 30, so
    # a commit with many CI jobs (per-OS test matrix, multiple bots) could
    # silently drop a scanner from AVAILABLE. Aggregate all pages, dedup.
    # Added scanners are pinned to Actions, so only count Actions runs.
    AVAILABLE_RAW=$(gh api --paginate "repos/$full/commits/$RECENT_SHA/check-runs" \
      --jq '.check_runs[] | select(.app.id == 15368) | .name' 2>/dev/null \
      | jq -Rs 'split("\n") | map(select(. != "")) | unique')
    AVAILABLE=${AVAILABLE_RAW:-"[]"}
  fi

  # Merge: keep current + add scanners that exist in AVAILABLE
  MERGED=$(jq -nc --argjson current "$CURRENT" --argjson available "$AVAILABLE" \
    --argjson scanners "$(printf '%s\n' "${SCANNERS[@]}" | jq -Rcs 'split("\n") | map(select(. != ""))')" '
    ($current + ($scanners | map(select(. as $s | $available | index($s)))) ) | unique')

  echo "  strict (preserved): $STRICT_CUR"
  echo "  current contexts:   $CURRENT"
  echo "  merged contexts:    $MERGED"

  # Apply (PATCH preserves other branch-protection settings; we propagate the
  # current strict value so an intentional `strict: false` repo isn't silently
  # changed). Echo a per-repo ❌ on failure so fleet runs surface errors
  # instead of relying on stderr being noticed. Every live check is sent back with its
  # app (-1 = any app), also when two apps must report the same name; an added scanner
  # is pinned to GitHub Actions.
  if ! jq -nc --argjson contexts "$MERGED" --argjson strict "$STRICT_CUR" --argjson live "$CURRENT" --argjson prot "$PROT_RAW" '
        (($prot.checks // []) | map({context, app_id: (.app_id // -1)})) as $kept
        | {strict: $strict, checks: ($kept + ($contexts - ($kept | map(.context))
            | map({context: ., app_id: (if IN($live[]) then -1 else 15368 end)})))}' \
       | gh api "repos/$full/branches/$DEFAULT_BRANCH/protection/required_status_checks" \
           -X PATCH --input - --jq '{strict, contexts}'; then
    echo "  ❌ PATCH failed for $full"
  fi
done
```

**Why PATCH not PUT:** PATCH on `/required_status_checks` only updates that
sub-resource. PUT on `/protection` would require re-specifying every other
branch-protection field (enforce_admins, restrictions, etc.) — easy to miss
one and accidentally regress. The PATCH payload still must include all
sub-resource fields you want set; that's why we read and propagate `strict`
explicitly (default-overwriting it to `true` would flip a repo intentionally
configured `strict: false`).

**Verify across the fleet:**
```bash
for full in "${REPOS[@]}"; do
  printf "%-40s " "$full"
  default_b=$(gh api "repos/$full" --jq '.default_branch' 2>/dev/null)
  if [ -z "$default_b" ]; then
    echo "(cannot read repo metadata)"
    continue
  fi
  # Print both: scanners_ok boolean (the actual policy compliance signal)
  # AND the contexts list (for context). Without the boolean, a long
  # contexts string can hide a missing scanner.
  gh api "repos/$full/branches/$default_b/protection/required_status_checks" \
    --jq '"scanners_ok=" + ((["Actions security","Code security","Dependency CVEs","IaC misconfig"] - .contexts | length == 0) | tostring) + "  contexts=[" + (.contexts | join(", ")) + "]"' \
    2>/dev/null || echo "(no protection)"
done
```

### B5. Audit Pipeline Completeness

```bash
# Auto-discover git repos in the projects directory
PROJECTS_DIR="/Volumes/Work/Projects"
for dir in "$PROJECTS_DIR"/*/; do
  [ -e "$dir/.git" ] || continue
  repo=$(basename "$dir")
  codecov="❌"; pinact="❌"; tests="❌"
  [ -f "$dir/codecov.yml" ] && codecov="✅"
  [ -f "$dir/.github/workflows/pinact.yml" ] && pinact="✅"
  # DeepSource removed — secrets detection handled by gitleaks/GitGuardian
  [ -f "$dir/.github/workflows/tests.yml" ] && tests="✅"
  sbom="❌"; license="❌"; vuln="❌"; lic_file="❌"
  grep -q 'sbom-action' "$dir/.github/workflows/tests.yml" 2>/dev/null && sbom="✅"
  grep -q 'scanners.*license' "$dir/.github/workflows/tests.yml" 2>/dev/null && license="✅"
  grep -q 'scanners.*vuln\|trivy-action' "$dir/.github/workflows/tests.yml" 2>/dev/null && vuln="✅"
  [ -f "$dir/LICENSE" ] && lic_file="✅"
  harden="❌"; semrel="❌"; commitlint_cfg="❌"
  grep -q 'harden-runner' "$dir/.github/workflows/tests.yml" 2>/dev/null && harden="✅"
  [ -f "$dir/.releaserc.json" ] && semrel="✅"
  [ -f "$dir/commitlint.config.mjs" ] && commitlint_cfg="✅"
  scorecard="❌"; security_md="❌"; dependabot="❌"; dep_automerge="❌"; scanners_req="❌"
  [ -f "$dir/.github/workflows/scorecard.yml" ] && scorecard="✅"
  [ -f "$dir/SECURITY.md" ] && security_md="✅"
  [ -f "$dir/.github/dependabot.yml" ] && dependabot="✅"
  [ -f "$dir/.github/workflows/dependabot-auto-merge.yml" ] && dep_automerge="✅"
  # Shipping repos (a verify-* skill on the default branch, detected as B1b does)
  # invert this: the workflow must be ABSENT. "?" when that cannot be determined.
  ship_remote=$(git -C "$dir" remote get-url origin 2>/dev/null | sed -E 's#^(https://github\.com/|ssh://git@github\.com/|git@github\.com:)##; s#\.git/?$##')
  if ship_skills=$(gh api "repos/$ship_remote/contents/.cursor/skills" \
        --jq '[.[] | select(.type=="dir" and (.name|startswith("verify-")))] | length' 2>&1); then
    if [ "$ship_skills" != 0 ]; then
      dep_automerge="✅"; [ -f "$dir/.github/workflows/dependabot-auto-merge.yml" ] && dep_automerge="❌"
    fi
  elif ! { grep -q 'HTTP 404' <<<"$ship_skills" && gh api "repos/$ship_remote/contents" --silent 2>/dev/null; }; then
    dep_automerge="?"  # 404 counts as "not Shipping" only when repo contents are readable
  fi
  # Check whether all 4 scanners are in required-status-checks (best effort —
  # remote API call; skip silently if no remote or no protection).
  if remote_full=$(git -C "$dir" remote get-url origin 2>/dev/null | sed 's|https://github.com/||;s|\.git$||') \
     && [ -n "$remote_full" ]; then
    default_b=$(gh api "repos/$remote_full" --jq '.default_branch' 2>/dev/null)
    if [ -n "$default_b" ]; then
      ctx=$(gh api "repos/$remote_full/branches/$default_b/protection/required_status_checks" \
        --jq '.contexts // []' 2>/dev/null)
      # Set-difference: empty result means every required scanner is present.
      # Same idiom as B1b's audit checklist row — kept symmetric so that the
      # round-2 buggy variant (`(index() and ...) != null`, which returned
      # true for ALL inputs) doesn't get recreated by copy-paste.
      if [ -n "$ctx" ] && echo "$ctx" | jq -e '
        ["Actions security","Code security","Dependency CVEs","IaC misconfig"] - . | length == 0
      ' >/dev/null 2>&1; then
        scanners_req="✅"
      fi
    fi
  fi
  echo "$repo: tests=$tests codecov=$codecov pinact=$pinact sbom=$sbom license=$license vuln=$vuln LICENSE=$lic_file harden=$harden semrel=$semrel commitlint=$commitlint_cfg scorecard=$scorecard SECURITY=$security_md dependabot=$dependabot dep_automerge=$dep_automerge scanners_req=$scanners_req"
done
```
