#### J. OpenSSF Scorecard (all repos)

**Workflow** (`.github/workflows/scorecard.yml`): install it with "Install a Workflow" in `SKILL.md`.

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

