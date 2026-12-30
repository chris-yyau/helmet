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

**Auto-merge workflow** (`.github/workflows/dependabot-auto-merge.yml`):

```yaml
name: Dependabot Auto-Merge

# Approves AND enqueues auto-merge on Dependabot PRs based on update-type,
# dependency-type, and package-ecosystem — but ONLY on repos where
# `vars.DEPENDABOT_AUTO_APPROVE == 'true'`. On other repos the workflow
# becomes annotate-only: it posts a comment for safe bumps explaining the
# repo is opted out of auto-merge (manual merge needed) AND posts the
# manual-review comment for unsafe bumps. Approve + auto-merge steps
# skip cleanly on opted-out repos — no failed step, no red X.
#
# Auto-approve + auto-merge enqueued (var=true, safe bucket):
#   - patch (any ecosystem, any dependency-type)
#   - minor (dev dependencies, indirect/transitive, OR github_actions ecosystem)
#
# Comment + manual flow (always — fires on every Dependabot PR that doesn't
# fall into the auto-approve+merge bucket above):
#   - safe bump on opted-out repo: "manual merge needed" annotation
#   - major (any): "manual review required"
#   - production direct-dependency minor (non-github_actions ecosystem): "manual review required"
#   - unknown / unrecognized update-type: "inspect bump type" annotation
#
# Why a per-repo variable: GitHub's two ways to satisfy
# `required_approving_review_count` from a workflow are tier-asymmetric:
#
#   * `can_approve_pull_request_reviews: true` lets `hmarr/auto-approve-action`
#     post an approving review as `github-actions[bot]`. Available on
#     Free/Pro/Team and most Enterprise — but enterprise admins can disable it
#     globally, in which case the action errors with "GitHub Actions is not
#     permitted to approve pull requests" and the merge step never satisfies
#     the review gate.
#
#   * `bypass_pull_request_allowances.apps: ["dependabot"]` (Enterprise-only,
#     classic branch protection) was *intended* as the fallback for
#     enterprise-blocked repos, but empirically does not apply when
#     `gh pr merge --auto` is enabled by `github-actions[bot]` — bypass
#     evaluates against the merge actor, and there is no way to make
#     `github-actions[bot]` the actor and a bypass-listed actor at the same
#     time on plans we have. Dependabot's own `@dependabot squash and merge`
#     command is silently dropped on enterprise-restricted orgs as well.
#
# So the honest design is: ON repos where (a) is permitted, fully automate.
# OFF repos where (a) is blocked, run the workflow but skip the auto-merge
# steps — fall back to manual merge for safe bumps. The unsafe-bumps comment
# still fires on both tiers.
#
# Per-repo opt-in: set `vars.DEPENDABOT_AUTO_APPROVE` to the string `"true"`
# (`gh variable set DEPENDABOT_AUTO_APPROVE --body "true" --repo OWNER/REPO`).
# Anything else (unset, "false", "0") leaves the repo in annotate-only mode.
#
# Prerequisites (helmet sets these in B1b. Configure Repo Settings):
# - allow_auto_merge: true on the repo
# - Branch protection with required status checks (strict: true)
# - On AUTO_APPROVE=true repos:
#     - `can_approve_pull_request_reviews: true` on workflow permissions
#     - `hmarr/auto-approve-action@*` in the org/repo Actions allowlist
# - `dependabot/fetch-metadata@*` in the org/repo Actions allowlist (always)
#
# Token note: Dependabot-triggered workflow runs receive a read-only
# GITHUB_TOKEN by default. The explicit `permissions:` block below restores
# write scope (including `pull-requests: write` for the approve step).
# `gh pr merge --auto` only enqueues — actual merge waits for branch-protection
# checks, so no PAT is needed.

on:
  pull_request:

# Workflow-level read baseline. An empty `permissions: {}` denies all scopes —
# including metadata — and was observed to cause `startup_failure` on every
# Dependabot-triggered run (the harden-runner setup step needs at least the
# metadata-read default to initialize). `contents: read` matches the canonical
# pattern in `security.yml`. Per-job blocks below still escalate to `contents:
# write` and `pull-requests: write` where actually required for `gh pr merge`
# and `gh pr comment`.
permissions:
  contents: read

concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: true

defaults:
  run:
    shell: bash

jobs:
  auto-merge:
    name: Enqueue Dependabot auto-merge
    # Use the PR object's user.login (immutable) instead of github.actor (spoofable)
    if: github.event.pull_request.user.login == 'dependabot[bot]'
    runs-on: ubuntu-latest
    timeout-minutes: 5
    permissions:
      contents: write          # required to enable auto-merge on the branch
      pull-requests: write     # required to enqueue auto-merge + post comment

    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit

      - name: Fetch Dependabot metadata
        id: metadata
        uses: dependabot/fetch-metadata@25dd0e34f4fe68f24cc83900b1fe3fe149efef98 # v3.1.0
        with:
          github-token: ${{ secrets.GITHUB_TOKEN }}

      - name: Compute auto-merge policy
        id: policy
        # Single source of truth for "is this PR in the safe auto-merge bucket?"
        # All gating below references steps.policy.outputs.safe — keeps the
        # policy expression in one place instead of duplicating the same
        # boolean across approve/merge/comment steps.
        env:
          UPDATE_TYPE: ${{ steps.metadata.outputs.update-type }}
          DEP_TYPE: ${{ steps.metadata.outputs.dependency-type }}
          PKG_ECO: ${{ steps.metadata.outputs.package-ecosystem }}
        run: |
          safe=false
          if [ "$UPDATE_TYPE" = "version-update:semver-patch" ]; then
            safe=true
          elif [ "$UPDATE_TYPE" = "version-update:semver-minor" ]; then
            case "$DEP_TYPE" in
              direct:development|indirect) safe=true ;;
            esac
            if [ "$PKG_ECO" = "github_actions" ]; then
              safe=true
            fi
          fi
          echo "safe=$safe" >> "$GITHUB_OUTPUT"
          echo "policy: update-type=$UPDATE_TYPE dep-type=$DEP_TYPE pkg-ecosystem=$PKG_ECO safe=$safe"

      - name: Approve PR — patch + safe minor
        # Posts an approving review as github-actions[bot], satisfying branch
        # protection's required_approving_review_count so `gh pr merge --auto`
        # below can fire. Only runs when both:
        #   - policy.safe == 'true' (it's a safe bucket bump)
        #   - vars.DEPENDABOT_AUTO_APPROVE == 'true' (this repo opted in)
        # On opted-out repos this step is skipped cleanly — no failed-step red
        # X, no `!cancelled()` workaround.
        if: steps.policy.outputs.safe == 'true' && vars.DEPENDABOT_AUTO_APPROVE == 'true'
        uses: hmarr/auto-approve-action@f0939ea97e9205ef24d872e76833fa908a770363 # v4.0.0
        with:
          github-token: ${{ secrets.GITHUB_TOKEN }}

      - name: Enqueue auto-merge — patch + safe minor
        # `gh pr merge --auto` only enqueues — actual merge waits for branch
        # protection checks. Same gate as the approve step: only on opted-in
        # repos, only for safe bucket bumps.
        if: steps.policy.outputs.safe == 'true' && vars.DEPENDABOT_AUTO_APPROVE == 'true'
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          PR_URL: ${{ github.event.pull_request.html_url }}
        run: |
          # Idempotency: Dependabot rebases re-trigger this workflow, hitting
          # "already enabled" on the second run. Tolerate ONLY that specific
          # string; surface every other failure (auth, rate limit, org setting
          # off) so misconfiguration is visible instead of silently leaving
          # PRs stuck.
          out=$(gh pr merge --auto --squash "$PR_URL" 2>&1) || rc=$?
          if [ "${rc:-0}" -ne 0 ]; then
            if [[ "$out" == *"already enabled"* ]]; then
              echo "auto-merge enqueue skipped: already enabled"
            else
              echo "$out" >&2
              exit "$rc"
            fi
          else
            echo "$out"
          fi

      - name: Comment — manual review or manual merge required
        # Two cases handled here:
        #   (1) safe bumps on opted-out repos — workflow can't auto-merge so
        #       posts a "please merge manually" annotation.
        #   (2) unsafe bumps (major / production-direct minor) on any tier —
        #       always require human review.
        # Mutually exclusive per PR (a given Dependabot PR has fixed metadata
        # so it stays in one bucket). Both cases share dedup infrastructure
        # but use distinct hidden markers so future re-classification doesn't
        # accidentally collide.
        if: |
          steps.policy.outputs.safe == 'false' ||
          (steps.policy.outputs.safe == 'true' && vars.DEPENDABOT_AUTO_APPROVE != 'true')
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          PR_URL: ${{ github.event.pull_request.html_url }}
          UPDATE_TYPE: ${{ steps.metadata.outputs.update-type }}
          DEPENDENCY_TYPE: ${{ steps.metadata.outputs.dependency-type }}
          PACKAGE_ECOSYSTEM: ${{ steps.metadata.outputs.package-ecosystem }}
          DEPENDENCY_NAMES: ${{ steps.metadata.outputs.dependency-names }}
          POLICY_SAFE: ${{ steps.policy.outputs.safe }}
        run: |
          set -eo pipefail
          # Distinct markers per case so dedup is scoped correctly.
          if [ "$POLICY_SAFE" = "true" ]; then
            MARKER="<!-- dependabot-auto-merge: annotate-only -->"
          else
            MARKER="<!-- dependabot-auto-merge: manual-review-required -->"
          fi

          # Capture existing-comments fetch OUTSIDE the if-condition. Bash
          # suspends `set -e` for commands used as `if` test conditions (per
          # `man bash`), so `if gh ... | grep -qF` would let gh failures fall
          # through to the else branch → post comment. Same set-e-suspension
          # class as the security.yml `changes` detector. Here the harm is
          # fail-noisy (duplicate comment) rather than fail-open (silent
          # scanner skip), but the canonical pattern keeps the failure mode
          # explicit instead of implicit.
          existing_comments=$(gh pr view "$PR_URL" --json comments \
              --jq '.comments[] | select(.author.login == "github-actions[bot]") | .body' 2>&1) || {
            echo "::warning::gh pr view failed — posting comment without dedup check (fail-closed)"
            echo "$existing_comments" >&2
            existing_comments=""
          }

          # Capture grep's exit status explicitly. Same class of set-e
          # suspension bug as above. Exit 0 = found, 1 = not found,
          # 2+ = grep error (regex compile, I/O); on grep error, post the
          # comment (better noisy than missed alert).
          grep_status=0
          grep -qF "$MARKER" <<< "$existing_comments" || grep_status=$?
          case "$grep_status" in
            0)
              echo "already commented on this PR — skipping"
              exit 0
              ;;
            1) ;;  # no prior marker found — fall through and post
            *)
              echo "::warning::grep failed (exit $grep_status) — posting comment (fail-closed)"
              ;;
          esac

          # Body composition by case.
          # printf so the run: | block contains no literal newlines mid-string —
          # earlier `--body "${MARKER}\n${REASON}…"` form broke Dependabot's
          # stricter YAML parser (the second line was column-1, terminating the
          # block scalar; Dependabot's update engine reported
          # "/.github/workflows/dependabot-auto-merge.yml not parseable" even
          # though GitHub Actions accepted it).
          if [ "$POLICY_SAFE" = "true" ]; then
            REASON="Safe bump (${PACKAGE_ECOSYSTEM} / ${DEPENDENCY_NAMES})"
            CTA="Auto-merge skipped — this repo runs the auto-merge workflow in annotate-only mode (vars.DEPENDABOT_AUTO_APPROVE != 'true', usually because the org or enterprise blocks GitHub Actions from approving PRs). Please merge manually once required checks pass."
          elif [ "$UPDATE_TYPE" = "version-update:semver-major" ]; then
            REASON="Major version bump detected (${PACKAGE_ECOSYSTEM} / ${DEPENDENCY_NAMES})"
            CTA="Auto-merge skipped — please review changes manually before merging."
          elif [ "$UPDATE_TYPE" = "version-update:semver-minor" ]; then
            REASON="Production direct-dependency minor bump (${PACKAGE_ECOSYSTEM} / ${DEPENDENCY_NAMES})"
            CTA="Auto-merge skipped — please review changes manually before merging."
          else
            REASON="Unsafe Dependabot bump — update-type='${UPDATE_TYPE}' dependency-type='${DEPENDENCY_TYPE}' (${PACKAGE_ECOSYSTEM} / ${DEPENDENCY_NAMES})"
            CTA="Auto-merge skipped — please inspect the bump type and merge manually if appropriate."
          fi
          BODY=$(printf '%s\n\n%s. %s\n' "$MARKER" "$REASON" "$CTA")
          gh pr comment "$PR_URL" --body "$BODY"
```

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

