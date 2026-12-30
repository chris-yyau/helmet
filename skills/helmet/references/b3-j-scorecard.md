#### J. OpenSSF Scorecard (all repos)

**Workflow** (`.github/workflows/scorecard.yml`):

```yaml
# NOTE: scorecard-action publish verification rejects workflows containing
# any top-level `env:` or `defaults:` block. The B0 audit rule that requires
# `defaults.run.shell: bash` elsewhere explicitly exempts this file.
# https://github.com/ossf/scorecard-action#workflow-restrictions
name: OpenSSF Scorecard

on:
  schedule:
    - cron: "0 6 * * 1"  # Weekly Monday 6am UTC — schedule-only (push trigger removed 2026-03-25, saves ~55 min/mo across 10 repos)

jobs:
  scorecard:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      id-token: write
      contents: read
      actions: read
      issues: read
      checks: read
      pull-requests: read
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          persist-credentials: false
      - name: Run Scorecard
        uses: ossf/scorecard-action@4eaacf0543bb3f2c246792bd56e8cdeffafb205a # v2.4.3
        with:
          results_file: results.sarif
          results_format: sarif
          publish_results: false  # CHANGEME: flip to `true` only on a public repo. This input publishes signed results to the public OSSF scorecard.dev / api.scorecard.dev database (distinct from the private-repo SARIF upload path, which is documented separately). Private repos should leave this `false` regardless of GHAS. See "When going public checklist" below.
          repo_token: ${{ secrets.GITHUB_TOKEN }}
      - name: Upload results as artifact
        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1
        with:
          name: scorecard-results
          path: results.sarif
          retention-days: 14
```

**Key points:**
- **NEVER** add top-level `env:` or `defaults:` blocks — `scorecard-action`'s publish-verification step rejects them (`workflow contains global env vars or defaults`). Job fails even though scoring succeeds. The B0 audit's `defaults.run.shell: bash` rule explicitly exempts this file. See https://github.com/ossf/scorecard-action#workflow-restrictions
- `publish_results: false` for private repos (API rejects private repos). Flip to `true` when going public.
- `repo_token` must be explicit — Scorecard's GraphQL queries fail with "Resource not accessible by integration" without it
- Job-level permissions include `issues`, `checks`, `pull-requests` read — Scorecard checks these for its 18 scoring categories
- Do NOT use top-level `permissions: read-all` alongside job-level permissions — they conflict and the job-level overrides, dropping the top-level grants
- SARIF upload to Security tab requires GitHub Advanced Security (paid for private repos). Use `upload-artifact` instead on free plan. When going public, add `security-events: write` and the `codeql-action/upload-sarif` step.
- Results are downloadable as artifact from the Actions run for 14 days (see canonical retention table)

**When going public checklist:**
1. Set `publish_results: true`
2. Add `security-events: write` to job permissions
3. Add `upload-sarif` step after `upload-artifact`
4. The OpenSSF badge will appear at `https://scorecard.dev/viewer/?uri=github.com/ORG/REPO`

