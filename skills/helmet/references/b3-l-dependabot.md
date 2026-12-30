#### L. Dependabot (all repos — GitHub-native)

Dependabot provides three layers, all now deployed:

1. **Security alerts** — flags vulnerable dependencies in the Security tab (GitHub-native, always on)
2. **Version updates** — weekly PRs for outdated deps via `.github/dependabot.yml` (deployed across all helmet-onboarded repos)
3. **Auto-merge for safe bumps (per-repo opt-in via `vars.DEPENDABOT_AUTO_APPROVE`)** — `.github/workflows/dependabot-auto-merge.yml` runs on every Dependabot PR. On opted-in repos (`vars.DEPENDABOT_AUTO_APPROVE = "true"` AND `can_approve_pull_request_reviews: true` on workflow permissions) it approves and enqueues auto-merge for safe bumps: patch (any) + minor (dev / indirect / github_actions). On opted-out repos (var unset, or enterprise policy blocks GitHub Actions from approving PRs) it runs in **annotate-only mode**: a comment fires for every safe bump explaining manual merge is required, and the existing manual-review comment fires for major / production-direct minor. Major + production-direct minor bumps are NEVER auto-merged on any tier — they always require human eyes. **Shipping mode: skip this layer entirely** — do not deploy `dependabot-auto-merge.yml`, and remove it if present (see "Shipping Mode")

**Deployed config** (`.github/dependabot.yml`):

```yaml
version: 2
updates:
  - package-ecosystem: "npm"        # or "cargo", "swift" per repo
    directory: "/"
    schedule:
      interval: "weekly"
    open-pull-requests-limit: 3
    groups:
      all-dependencies:
        patterns:
          - "*"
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

**Key config choices (updated 2026-03-25):**
- `open-pull-requests-limit: 3` — caps noise; prevents PR fatigue for solo dev
- `groups.all-dependencies` with `patterns: ["*"]` — batches ALL updates (minor+patch+major) into one PR per ecosystem. Maximum 2-3 PRs per repo per week instead of potentially dozens
- Previous `minor-and-patch` grouping left major updates ungrouped, creating individual PRs that each triggered the full CI suite
- Per-repo ecosystem detection: npm (all), github-actions (all), swift (drift), cargo (forge)

**Ecosystem support:** `npm`, `pip`, `gomod`, `cargo`, `swift`, `github-actions`, `composer`, `maven`, `gradle`, `nuget`, `bundler`, and more.

**Relationship with other security tools:**
- **Trivy** scans in CI on every push — catches vulns at build time
- **Dependabot** monitors continuously on GitHub — catches vulns between pushes
- **OpenSSF Scorecard** checks whether Dependabot/similar is enabled — scores the practice

**Auth model (explicit, since this is the part that bites):**

Dependabot-triggered workflows are *not* like normal pull_request workflows. Three rules apply:

1. **Event = `pull_request`, never `pull_request_target`.** Dependabot raises PRs from a `dependabot/*` branch within the same repo (not from a fork), so `pull_request` is the right event. `pull_request_target` would run with the *target's* secrets and a writable token against PR-controlled HEAD code — for any other event type that's a known supply-chain class. We never use it. The workflow checks out nothing PR-controlled regardless.
2. **`GITHUB_TOKEN` is read-only by default on Dependabot runs**, regardless of the workflow's `permissions:` defaults at the org/repo level. The explicit job-level `permissions: contents: write + pull-requests: write` is what restores the write scope used by `hmarr/auto-approve-action` and `gh pr merge --auto` and `gh pr comment`. Without that explicit block, every write-side step would fail with a 403. **No PAT is used and no `secrets.*` other than `GITHUB_TOKEN` are referenced** — Actions secrets are unavailable to Dependabot-triggered runs even if they exist.
3. **Approval capability is org/enterprise-gated.** `hmarr/auto-approve-action` posts a review as `github-actions[bot]`, which only counts toward `required_pull_request_reviews` when `can_approve_pull_request_reviews: true` is set on the org or repo. Helmet B1b's setup script attempts to flip this at the repo level. When an enterprise admin pins it off at the enterprise level, the PUT returns 409 Conflict — the script then falls back: `vars.DEPENDABOT_AUTO_APPROVE` is left unset (or actively cleared on idempotent re-run), the approve + auto-merge steps skip cleanly via the `vars.DEPENDABOT_AUTO_APPROVE == 'true'` `if:` guard, and the workflow runs in annotate-only mode. **Bypass via `bypass_pull_request_allowances.apps:["dependabot"]` does NOT work** as a fallback because GitHub auto-merge evaluates branch protection from the actor that *enabled* auto-merge (`github-actions[bot]` from `gh pr merge --auto`), not the PR author — verified empirically on Dive-And-Dev/perch#38 (2026-05-08). Do not reintroduce.

A repo on this design is therefore one of two states: opted in (full automation; `vars.DEPENDABOT_AUTO_APPROVE="true"` AND `can_approve_pull_request_reviews:true` server-side), or opted out (annotate-only; var unset, regardless of why). The `vars.*` value is the single source of truth in the workflow `if:` conditions; the underlying capability is a property of the org/enterprise setting that B1b probes at setup.

**Auto-merge workflow** (`.github/workflows/dependabot-auto-merge.yml`): install it with "Install a Workflow" in `SKILL.md`.

**Key points:**
- **`if: github.event.pull_request.user.login == 'dependabot[bot]'`** — workflow runs on every PR but the only job is gated; non-Dependabot PRs see the job as skipped (counts as passing for branch protection). `pull_request.user.login` is read from the immutable PR object; `github.actor` is spoofable (zizmor `bot-conditions` audit), so prefer the former
- **`fetch-metadata` reports the highest update-type** across grouped updates — if any single dep in a grouped PR is a major bump, the whole PR routes to the major branch
- **Per-repo opt-in via `vars.DEPENDABOT_AUTO_APPROVE`**: when set to `"true"` AND the repo has `can_approve_pull_request_reviews: true` on workflow permissions, the workflow approves and enqueues auto-merge for safe bumps. When unset (default) or `false` — the workflow runs in **annotate-only** mode: approve + merge steps skip cleanly, only the comment step fires. This is the right default for enterprise-restricted orgs that disable GitHub Actions PR approval; the approve step never tries (no failed-step red X) and the operator merges safe bumps by hand
- **Auto-approve via `hmarr/auto-approve-action`** (opted-in repos only) — posts an approving review as `github-actions[bot]`, satisfying `required_approving_review_count`. Runs as `GITHUB_TOKEN`; no PAT, no long-lived secret. SHA-pinned for supply-chain safety
- **Tiered gating** computed once in a `policy` step (`steps.policy.outputs.safe`), referenced by approve/merge/comment: patch (any) + minor (dev / indirect / github_actions) → safe; major (any) + production-direct minor → unsafe. Single source of truth for the policy expression instead of duplicating across three steps
- **`--auto --squash`** matches helmet's squash-only merge strategy (`allow_squash_merge: true`, others off). `gh pr merge --auto` enqueues; the merge fires only after all required status checks pass AND review requirements are met
- **No PAT, no `pull_request_target`** — explicit `permissions:` on a `pull_request` workflow is enough for Dependabot's restricted-token case; preserves helmet's "never `pull_request_target`" rule
- **Two comment markers** for distinct dedup scopes: `annotate-only` (safe bump on opted-out repo, "merge manually") and `manual-review-required` (unsafe bump on any tier). A given PR has stable Dependabot metadata so it falls into exactly one marker class — distinct markers prevent collision if a future workflow change re-classifies a PR mid-lifecycle
- **Idempotent under re-runs**: Dependabot rebases trigger workflow re-runs on the same PR. (1) `gh pr merge --auto --squash` pattern-matches its stderr — only the "already enabled" idempotency string is tolerated; all other failures (auth, rate limit, branch protection misconfig) abort the step. (2) The comment step uses the canonical fail-closed dedup pattern (capture-then-test, explicit grep status via `case`) — same shape as `security.yml`'s `changes` detector. Transient `gh pr view` failures surface as `::warning::` rather than silently re-commenting

**SHA verification:**
- `step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920` → v2.20.0
- `dependabot/fetch-metadata@25dd0e34f4fe68f24cc83900b1fe3fe149efef98` → v3.1.0
- `hmarr/auto-approve-action@f0939ea97e9205ef24d872e76833fa908a770363` → v4.0.0

