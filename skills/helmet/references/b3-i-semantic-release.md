#### I. Semantic Release + Commitlint (open-source repos)

For repos that need automated versioning, changelogs, and GitHub Releases. Only add when the repo has external consumers (npm, PyPI, crates.io, or GitHub Releases).

**Prerequisites:** Repo must already use conventional commits (`feat:`, `fix:`, etc.).

**Step 1: commitlint config** (`commitlint.config.mjs` at repo root):

```js
// subject-case relaxed so Dependabot's start-case "Bump ..." titles pass (the
// PR-title lint sees only the title, which carries no dependabot trailer, so
// the `ignores` rule below cannot cover it); PascalCase/UPPER-CASE still blocked.
// body-max-line-length is off (Dependabot commit bodies run long); the `ignores`
// rule skips lint entirely for Dependabot-signed commits, so hand-written commits
// still get every rule except body length. The trailer is not cryptographically
// bound — this is a commit-message format gate, not a security control.
export default {
  extends: ['@commitlint/config-conventional'],
  rules: {
    'subject-case': [2, 'never', ['pascal-case', 'upper-case']],
    'body-max-line-length': [0, 'always'],
  },
  ignores: [
    (message) => message.includes('Signed-off-by: dependabot[bot]'),
  ],
};
```

**Step 2: semantic-release config** (`.releaserc.json` at repo root):

```json
{
  "branches": ["main"],
  "plugins": [
    "@semantic-release/commit-analyzer",
    "@semantic-release/release-notes-generator",
    ["@semantic-release/github", {
      "successComment": false,
      "failTitle": false
    }]
  ]
}
```

Release notes are published to GitHub Releases (`release-notes-generator` + `@semantic-release/github`), so no committed `CHANGELOG.md` — `@semantic-release/changelog` and `@semantic-release/git` are intentionally omitted (a committed changelog requires `@semantic-release/git` pushing to protected `main`, which needs a push token that can bypass branch protection). helmet's own `release.yml` additionally commits `CHANGELOG.md` + version manifests via `@semantic-release/git` — see it for the full pattern if you need a committed changelog.

Add `@semantic-release/npm` plugin if publishing to npm. Add `@semantic-release/exec` for custom release scripts (e.g., `cargo publish`).

**Step 3: CI workflow** (`.github/workflows/release.yml`):

```yaml
name: Release

on:
  push:
    branches: [main]

permissions: {}

defaults:
  run:
    shell: bash

concurrency:
  group: release-${{ github.ref }}
  cancel-in-progress: false

jobs:
  release:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: write
      issues: write
      pull-requests: write
    steps:
      - name: Harden Runner
        uses: step-security/harden-runner@bf7454d06d71f1098171f2acdf0cd4708d7b5920 # v2.20.0
        with:
          egress-policy: audit
      - uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
        with:
          fetch-depth: 0
      - uses: actions/setup-node@48b55a011bda9f5d6aeb4c2d9c7362e8dae4041e # v6.4.0
        with:
          node-version: 22  # semantic-release v25 requires Node ^22.14 || >=24.10; keep in lockstep with the pinned npx set below
      - name: Release
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        # Pin the semantic-release toolchain — unpinned npx resolves to latest at run time (supply-chain drift).
        # Refresh cadence tracked in issue #67. Node pin above must satisfy these engines.
        run: npx -y -p semantic-release@25.0.7 -p @semantic-release/github@12.0.9 semantic-release
```

**IMPORTANT:**
- Do NOT use `persist-credentials: false` on checkout — semantic-release needs push access to create tags
- Do NOT use `npm ci` — repos may not have lockfiles. Always use the npx CI-only approach
- semantic-release bundles `@semantic-release/npm` and loads it by default. Non-Node repos need a minimal root `package.json` with `"private": true` to satisfy its `verifyConditions` check

**Step 4: Commitlint CI check** — add to `tests.yml`:

```yaml
  commitlint:
    if: github.event_name == 'pull_request'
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
          fetch-depth: 0
          persist-credentials: false
      - uses: actions/setup-node@48b55a011bda9f5d6aeb4c2d9c7362e8dae4041e # v6.4.0
        with:
          node-version: 20
      # CI-only, exact-pinned dev install; repo is deliberately lockfile-less
      - run: npm install --no-save --no-package-lock --no-audit --no-fund @commitlint/cli@20.5.0 @commitlint/config-conventional@20.5.0 # zizmor: ignore[adhoc-packages]
      - name: Lint PR title (squash merge message)
        env:
          PR_TITLE: ${{ github.event.pull_request.title }}
        run: echo "$PR_TITLE" | npx commitlint
      - name: Lint commits
        env:
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
          HEAD_SHA: ${{ github.event.pull_request.head.sha }}
        run: npx commitlint --from "$BASE_SHA" --to "$HEAD_SHA"
```

**Step 5: No dev dependencies required** — CI installs everything via npx / `npm install --no-save` (Steps 3–4); the repo is deliberately lockfile-less, so there is no `npm install -D` step.

For non-Node repos (Go, Rust, Python, Swift), create a minimal root `package.json`:

```json
{
  "private": true,
  "version": "0.0.0-development",
  "name": "repo-name",
  "description": "repo description"
}
```

`private: true` tells the bundled `@semantic-release/npm` plugin to skip npm publishing. Without this file, semantic-release fails with `ENOPKG Missing package.json file`.

**Key points:**
- `fetch-depth: 0` is required — semantic-release reads full git history for version calculation
- `successComment: false` prevents noisy bot comments on every merged PR
- `failTitle: false` prevents auto-creating issues on release failure
- Commitlint runs on PRs only (validates all commits in the PR range)
- semantic-release runs on push to main only (after merge)
- All repos use the npx CI-only approach (no dev dependencies needed)
- For **forge** (Rust binary): semantic-release creates the GitHub Release (with tag) via `release.yml`, then `release-build.yml` (triggered by `release: types: [published]`) handles cross-compilation + Cosign signing. Two workflows, clean separation. This needs another token than the default `GITHUB_TOKEN` (see G).

