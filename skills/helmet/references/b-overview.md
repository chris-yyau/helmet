# Phase B: CI/CD Pipeline


Set up the full CI pipeline for new or existing repos: tests + coverage, action pinning, SBOM generation, build provenance attestations, security scanning backstop (Semgrep, Checkov, Zizmor), Dependabot, SSH commit signing, OpenSSF Scorecard, CodeScene behavioral analysis, and GitGuardian secrets detection.

## When to Use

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

## Pipeline Components

| Component | What It Does | Config Files |
|-----------|-------------|--------------|
| **Codecov** | Diff-coverage on PRs (80% target for new code) | `codecov.yml` + `.github/workflows/tests.yml` |
| **Pinact** | Auto-pin GitHub Actions to full SHA + precise version comments | `.github/workflows/pinact.yml` |
| **GitGuardian** | Secrets detection on push/PR (catches Gitleaks misses, different engine) | GitHub App (ggshield) |
| **Syft SBOM** | Generate Software Bill of Materials (dependency list) | `compliance` job in `tests.yml` |
| **SBOM Attestation** | Cryptographic SBOM provenance (GitHub Sigstore) | `compliance` job in `tests.yml` |
| **Release Attestation** | Attest source archives on GitHub Release (Sigstore) | `attest` job in `release.yml` |
| **Trivy Vuln** | Dependency vulnerability scanning (CRITICAL+HIGH) | `compliance` job in `tests.yml` |
| **Trivy License** | Dependency license compliance (CRITICAL only) | `compliance` job in `tests.yml` |
| **LICENSE** | Proprietary repo license (all rights reserved) | `LICENSE` file at repo root |
| **Cosign** | Keyless binary signing (forge release only) | `.github/workflows/release-build.yml` |
| **Harden-Runner** | Monitor network egress + detect code overwrite in Actions (Ubuntu only) | First step in every ubuntu job |
| **Commitlint** | Enforce Conventional Commits format (open-source repos only) | `commitlint.config.mjs` + `commitlint` job in `tests.yml` |
| **semantic-release** | Auto version bump + changelog + GitHub Release (open-source repos only) | `.releaserc.json` + `.github/workflows/release.yml` |
| **OpenSSF Scorecard** | Security health score (18 checks, weekly cron) | `.github/workflows/scorecard.yml` |
| **Scheduled CVE Re-scan** | Weekly trivy sweep for CVEs disclosed since the last PR scan — opens a `dependency-cve` issue and fails the run | `.github/workflows/scheduled-cve-scan.yml` |
| **SECURITY.md** | Vulnerability disclosure policy | `SECURITY.md` at repo root |
| **Dependabot** | Security alerts + automated version update PRs (GitHub-native) | `.github/dependabot.yml` |
| **Dependabot auto-merge** | On opted-in repos (`vars.DEPENDABOT_AUTO_APPROVE=true`): approves AND enqueues auto-merge for patch (any) + safe minor (dev/indirect/github_actions). On opted-out / enterprise-restricted repos: annotate-only — posts manual-review comment for major + production-direct minor; safe bumps merged by hand | `.github/workflows/dependabot-auto-merge.yml` |
| **Commit Signing (SSH)** | Verified commits with SSH key signatures | `~/.gitconfig` (global) + GitHub signing key |
| **checkov (local)** | IaC misconfiguration scan — **BLOCK** on commit | `~/.claude/hooks/pre-commit-iac-scan.sh` |
| **zizmor (local)** | GitHub Actions workflow security — WARN on commit | `~/.claude/hooks/pre-commit-iac-scan.sh` |
| **trivy (local)** | Dependency vuln scan — WARN on commit (CI trivy is the real gate) | `~/.claude/hooks/pre-commit-iac-scan.sh` |
| **Semgrep CI** | Code security scanning backstop — SQLi, XSS, cmd injection (push+PR) | `semgrep` job in `security.yml` |
| **Checkov CI** | IaC misconfiguration CI backstop — Dockerfile, Terraform, k8s, workflows (push+PR) | `checkov` job in `security.yml` |
| **Zizmor CI** | GitHub Actions workflow security CI backstop (push+PR) | `zizmor` job in `security.yml` |
| **CodeScene** | Behavioral code analysis — code health, hotspots, complexity on PRs (student account) | GitHub App + `.codescene/custom-quality-gates.json` |
| **Admin Bypass Audit** | Detect direct-push bypass of required checks — creates `admin-bypass` issue (repos with `enforce_admins: false`) | `.github/workflows/bypass-audit.yml` |

## Shipping Mode (Cursor Cloud Shipping repos)

A repo that lands PRs through Cursor Cloud Shipping needs a stricter Phase B than the solo-dev default. busdriver's pr-grind posts the Shipping kick only when the repo is **private** and the default branch's protection has `enforce_admins` on, `strict` on, and every required check pinned to GitHub Actions (`app_id` 15368). Any automation that merges PRs on its own also bypasses Shipping's verification.

**Settle the mode first** (the `/helmet` command does this before Phase B). The opt-in signal is the one pr-grind reads: a `verify-*` directory under `.cursor/skills/` on the default branch. B1b runs that detection right after resolving the default branch, and it forces `SHIPPING_MODE=1` whatever the user said — re-running helmet in standard mode on such a repo would otherwise silently reinstall the auto-merge workflow. To leave Shipping mode, remove the verify skill from the default branch first; that is also what turns pr-grind's Shipping routing off. `enforce_admins` then stays on until the user turns it off.

**What Shipping mode changes:**

| Area | Standard mode | Shipping mode |
|------|---------------|---------------|
| Dependabot auto-merge (B1b workflow permissions, component L) | Deploy `dependabot-auto-merge.yml`; if the user agrees, turn on auto-merge and the approval, and set `DEPENDABOT_AUTO_APPROVE` to `true` (B1b, Step 3) | Do **not** deploy it (remove it if present). Set `allow_auto_merge: false` and `can_approve_pull_request_reviews: false`, set `DEPENDABOT_AUTO_APPROVE` to `false`, cancel auto-merge queued on open PRs. `dependabot.yml` stays — its PRs land like any other |
| Branch protection (B1b) | New protection: `enforce_admins: false`, `strict: true`. Existing protection keeps both. `checks` pinned to the app that the lock names | `enforce_admins: true`, `strict: true`, `checks` pinned to `app_id` 15368 |
| Preconditions | — | Repo is private, and every `.required` entry in `.github/required-checks.lock` has `source_app: github-actions`. Helmet **reports** a violation and stops; it never flips visibility or drops a check on its own |
| Admin Bypass Audit | Deploy | Optional — with `enforce_admins: true` an admin cannot bypass (see P) |
| Verify skill | — | Listed as a manual step (below) |

**Verify (after B1b, or after a B4b retrofit):**

```bash
gh api "repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection" --jq '{
  enforce_admins: .enforce_admins.enabled, strict: .required_status_checks.strict,
  all_actions: ((.required_status_checks.checks // []) | length > 0 and all(.app_id == 15368))}'
gh api "repos/$OWNER/$REPO" --jq '{private, auto_merge_off: (.allow_auto_merge == false)}'
gh api "repos/$OWNER/$REPO/actions/permissions/workflow" --jq '{no_workflow_approval: (.can_approve_pull_request_reviews == false)}'
# All six must be true.
```

**Manual step — the verify skill.** Shipping needs a repo-specific `.cursor/skills/verify-<name>/SKILL.md` telling the cloud agent how to verify a PR (build, test, what to check by hand). Helmet does not generate it — it is product knowledge. Use `Dive-And-Dev/jikdak`'s `.cursor/skills/verify-jikdak/` as the template and land it in its own PR; until it is on the default branch, the repo is not opted in.

