### B2. Workflow Hardening (apply to ALL workflows)

Every workflow MUST include these patterns. Apply before deploying any component.

**Mandatory in every workflow file:**

```yaml
# 1. Path filtering — skip CI for docs-only changes (push only)
# ⚠️ Do NOT add paths-ignore to pull_request when this workflow is a required
# status check — GitHub leaves the check "Pending" on filtered-out PRs, blocking merge.
on:
  push:
    branches: [main]
    # WARNING: If you later add `paths:` to this trigger, remove `paths-ignore` —
    # do not combine both. See audit checks for details.
    paths-ignore:
      - '**/*.md'
      - 'docs/**'
      - 'LICENSE'
  pull_request:
    # No paths-ignore here — required status checks must always run

# 2. Concurrency — cancel stale runs on same PR, never on main
#
# Canonical group: workflow name + PR number (when on a PR) or commit SHA (push).
# Including `${{ github.workflow }}` is what prevents two different workflows
# from sharing a group accidentally and cancelling each other (a real footgun
# if multiple workflows on the same repo end up with `group: ${{ github.ref }}`).
# Cancel only on PRs: a new push to a PR supersedes the old one, but every
# commit on main must finish its run (it is what releases ship from).
# Pushes fall back to `github.sha`, not `github.ref`: `cancel-in-progress:
# false` protects only the RUNNING run — GitHub keeps one pending run per
# group and cancels it when the next push arrives, so a ref-keyed group would
# still skip the middle commit of three back-to-back pushes.
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

# Intentional exceptions (must not cancel):
#
#   release.yml:    group: release-${{ github.ref }}, cancel-in-progress: false
#   bypass-audit.yml: group: bypass-audit-${{ github.sha }}, cancel-in-progress: false
#
# Both are fully non-cancellable: releases must complete or fail cleanly
# without being interrupted (cancelling mid-tag-and-push leaves orphan tags on
# remote, so release serializes on the ref); the bypass audit must record one
# event per commit, never collapse overlapping pushes. Every other workflow
# follows the canonical group.
#
# Cron-only workflows (e.g. scorecard.yml) need no concurrency block —
# the trigger is single-fired by the schedule and cannot collide with itself.

# 3. Top-level deny-all — grant per-job only
permissions: {}

# 4. Explicit shell
defaults:
  run:
    shell: bash
```

**Mandatory on every job:**
```yaml
jobs:
  example:
    runs-on: ubuntu-latest
    timeout-minutes: 10  # Always set — no runaway jobs
```

**Security workflow path filtering is split** — the `push` trigger carries a `paths:` filter (no waste on docs-only pushes to `main`), while the `pull_request` trigger has **no** workflow-level `paths:` filter. If any scanner job is a required status check, a PR-side `paths:` filter would stop the workflow from starting on unmatched PRs — GitHub then reports the required check as absent and blocks merge. Instead a `changes` detection job does job-level gating on PRs. See **Section N. Security Scanning Backstop** for the full trigger + `changes`-job pattern and the canonical `paths:` list. (Do NOT add `paths-ignore` alongside `paths` on one trigger — undefined behavior in GitHub Actions.)

**SHA pin verification script** (`.github/scripts/check-pinned-uses.sh`):

Extract the inline grep to a reusable script. Handles quoted `uses:` values, local action refs, and docker:// refs:

```bash
#!/usr/bin/env bash
set -euo pipefail
status=0
while IFS= read -r -d '' file; do
  while IFS= read -r raw; do
    line_no="${raw%%:*}"
    line="${raw#*:}"
    ref="$(printf '%s' "$line" \
      | sed -E "s/^[[:space:]]*uses:[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]].*$//; s/^['\"]//; s/['\"]$//")"
    case "$ref" in
      ./*|docker://*) continue ;;  # Local refs + docker:// exempt
    esac
    if [[ ! "$ref" =~ ^[^@]+@[0-9a-f]{40}$ ]]; then
      echo "::error file=$file,line=$line_no::Unpinned or invalid action/workflow ref: $ref"
      status=1
    fi
  done < <(grep -nE '^[[:space:]]*uses:[[:space:]]*[^[:space:]]+@[^[:space:]]+' "$file" || true)
done < <(find .github/workflows -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 2>/dev/null; \
         find .github/actions  -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 2>/dev/null || true)
exit $status
```

**Reports summary job** — add to security.yml for a PR step-summary that aggregates the four scanner results and fails if any scanner failed. It requires the `changes` detection job and references the four scanner jobs, so the canonical `reports:` block lives inline in the security.yml template in **Section N. Security Scanning Backstop** — copy it from there. (Not duplicated here: Section N is the single source, the same way the SHA-pin script is canonical in this section and Section N points back to it.)

**`pull_request` over `pull_request_target`** — never use `pull_request_target` with untrusted code. All workflows use `pull_request`.

### B3. Deploy Components

Deploy in this order — each is independent (A to Q are the `b3-*.md` files; the table in `SKILL.md` lists them):

#### B3.0. Canonical Cache Policy (apply to every language template)

Cache the package manager's *store* (immutable, hash-keyed by lockfile) — never the `node_modules` / `venv` / `target` *install directory* (writable, partial, polluted by build outputs). The setup-* actions handle this correctly when given a `cache:` input; respect their default key strategy (lockfile hash) rather than rolling a manual `actions/cache` block.

| Language | Cache action | Cache key (managed automatically) | What's cached | Anti-pattern (don't) |
|---|---|---|---|---|
| TypeScript / JavaScript | `actions/setup-node` with `cache: npm` (or `pnpm` / `yarn`) | `package-lock.json` / `pnpm-lock.yaml` / `yarn.lock` hash | npm download cache (`~/.npm`), not `node_modules` | manual `actions/cache` keyed on `node_modules/**`; cross-OS sharing of the install dir |
| Python | `actions/setup-python` with `cache: pip` | `requirements.txt` / `pyproject.toml` hash | pip wheel cache (`~/.cache/pip`), not site-packages / `.venv` | caching the venv; `pip install --target` outputs |
| Go | `actions/setup-go` with `cache: true` | `go.sum` hash | module cache (`~/go/pkg/mod`) + build cache (`~/.cache/go-build`) | manual `actions/cache` for `vendor/`; caching workspace state |
| Rust | `Swatinem/rust-cache@<sha>` (purpose-built) | `Cargo.lock` + toolchain | `~/.cargo/registry`, `~/.cargo/git`, `target/` (selectively) | `actions/cache` on `target/` directly — too coarse, picks up build artifacts |
| Swift | `cache: true` on resolved-package step | `Package.resolved` hash | `~/Library/Caches/org.swift.swiftpm` | caching `.build/` |

Why this matters cost-wise: a cache *hit* saves the install time but a *miss* must still upload the cache, so caching the wrong thing (large install dirs) costs upload time on every miss without saving anything on the hit. GitHub also bills on the upload edge.

GitHub-managed cache storage is part of the org's free tier (10 GB on most plans, larger on Enterprise) — keep entries small to avoid LRU eviction of high-value (e.g. Rust) caches. Lint check below catches the most common drift.

**Audit rules** (added to the table in B0. Audit Checks):
- For each `setup-node` step in any workflow, verify a `cache:` input is set (`npm`, `pnpm`, or `yarn`).
- For each `setup-python` step, verify `cache: pip` (or `poetry`/`pipenv` if applicable).
- For each `setup-go` step, verify `cache: true`.
- Flag any `actions/cache` block whose `path:` includes `node_modules`, `.venv`, `vendor/`, or a bare `target/` — these are install-dir anti-patterns and almost always wrong.

