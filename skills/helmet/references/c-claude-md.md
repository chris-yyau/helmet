# Phase C: CLAUDE.md Generation


Generate a `.claude/CLAUDE.md` file so every new Claude Code session starts with full project context. Runs automatically after Phase B completes during onboarding, or standalone when refreshing a stale CLAUDE.md.

## When to Use

- After Phase A + B onboarding completes (auto-triggered)
- Repo has no `.claude/CLAUDE.md`
- Existing CLAUDE.md is boilerplate (only version sync or empty)
- User asks to refresh CLAUDE.md after significant changes

## C1. Analysis

Gather project metadata from what already exists. Do NOT ask the user — everything is derivable.

### C1a. Tech Stack

Read config files to determine languages, frameworks, and tooling:

| Source | Extract |
|--------|---------|
| `package.json` | Language (TS/JS), dependencies, scripts (`test`, `build`, `lint`, `dev`, `start`) |
| `go.mod` | Language (Go), module path |
| `Cargo.toml` | Language (Rust), crate name, dependencies |
| `pyproject.toml` / `setup.py` / `requirements.txt` | Language (Python), framework, dependencies |
| `Package.swift` / `*.xcodeproj` | Language (Swift), platform targets |
| `*.sln` / `*.csproj` | Language (C#), .NET version |
| `build.gradle.kts` / `pom.xml` | Language (Kotlin/Java), framework |
| `.claude-plugin/plugin.json` | Claude Code plugin (name, version, description) |

### C1b. Project Structure

Map the top-level directory tree. For each directory, note its purpose:

```bash
ls -1 <repo-root>
```

Count key assets where relevant (e.g., number of skills, agents, hooks, tests, workflows).

### C1c. Commands

Extract runnable commands from:
- `package.json` scripts (npm/yarn/pnpm)
- `Makefile` targets
- `Taskfile.yml` tasks
- `scripts/` directory (executable shell/JS/Python scripts)
- `go generate` directives
- `cargo` subcommands in CI

### C1d. CI Configuration

Read `.github/workflows/*.yml` to document:
- Workflow names and triggers
- What each workflow does (one line)
- Required secrets or environment variables

### C1e. Conventions

Detect from existing files:
- Commit format (commitlint config, `.releaserc.json`)
- Linting (ESLint, Prettier, ShellCheck, gofmt, rustfmt, etc.)
- Test patterns (test file location, naming, framework)
- Version management (`.version-bump.json`, semantic-release)
- Hook enforcement (hooks.json, gate scripts)

### C1f. Gotchas

Identify non-obvious patterns that would trip up a new session:
- Gate scripts that block commits/PRs (and their escape hatches)
- Files that must stay in sync (version manifests)
- Environment variables required for local dev
- Private repo constraints (no external collaborators, local tooling preference)

## C2. Generation

Write `.claude/CLAUDE.md` with this structure:

```markdown
# <Project Name>

<One-line description from package.json, plugin.json, Cargo.toml, etc.>

## Tech Stack

- **Language:** <detected languages>
- **Framework:** <if applicable>
- **Runtime:** <Node, Deno, Bun, Go, etc.>
- **Package manager:** <npm, pnpm, yarn, cargo, pip, etc.>
- **Linting:** <detected linters>
- **Commit format:** <conventional commits, etc.>

## Project Structure

\```
<directory tree with counts and purposes>
\```

## Commands

| Command | What it does |
|---------|-------------|
| `npm test` | ... |
| `npm run build` | ... |
| ... | ... |

## CI Workflows

| Workflow | Trigger | What it does |
|----------|---------|-------------|
| ... | ... | ... |

## Conventions

- <bullet list of detected conventions>

## Version Sync (if applicable)

<version management details if .version-bump.json or similar exists>
```

### Generation Rules

- **Only include sections with content.** Skip "Commands" if there are no scripts. Skip "CI Workflows" if there are no workflow files.
- **If property tests are present** (detected as `tests/test_properties*.py`, `__tests__/properties*.test.ts`, `properties_test.go`, `tests/properties.rs`, or `PropertyTests.swift`), add a bullet to Conventions: *"Property-based tests under `<path>` — for parsers, validators, serializers, crypto, state machines. Regular example-based tests for CRUD, UI, and plumbing."*
- **Be specific, not generic.** Write "ShellCheck for `hooks/gate-scripts/*.sh`" not "linting is configured."
- **Include counts.** Write "204 skill definitions" not "many skills."
- **Document escape hatches.** If gate scripts block operations, list how to bypass them.
- **No opinions.** Document what IS, not what should be. This is a factual project map.
- **Keep it under 100 lines.** CLAUDE.md is loaded into every conversation — bloat wastes context tokens.

## C3. Verification

After writing, verify:
- [ ] `.claude/` directory exists (create if needed)
- [ ] CLAUDE.md accurately reflects current state (spot-check 3 claims against actual files)
- [ ] No secrets or credentials leaked into CLAUDE.md
- [ ] File is under 100 lines

## C4. Refresh Mode

When updating an existing CLAUDE.md (not generating from scratch):

1. Read current `.claude/CLAUDE.md`
2. Run C1 analysis
3. Diff current content against analysis results
4. Update only sections that have drifted — preserve manual additions the user may have made
5. Report what changed

**Do NOT overwrite the entire file during refresh.** Users may have added custom sections (e.g., "Things to avoid", project-specific notes). Merge, don't replace.

## Phase C Complete: CLAUDE.md

Report format:
```
✅ Phase C complete — .claude/CLAUDE.md generated

**Sections:** <list of sections written>
**Lines:** <line count>
**Refresh or new:** <new | refreshed — N sections updated>

This file is loaded automatically at the start of every Claude Code session.
To refresh later: run `/helmet` with Phase C only, or manually edit .claude/CLAUDE.md.

---

**Observability — review + bypass logs**

Busdriver's gates write per-project JSONL logs. Once the repo accumulates a few reviews, you can see pipeline health trends:

- **Raw logs** (always present once gates have fired):
  - `tail .claude/review-metrics.jsonl` — litmus review outcomes (PASS/FAIL, issue count, severity, iteration, CLI, mode, commit SHA, diff size)
  - `tail .claude/bypass-log.jsonl` — skip events (litmus + seatbelt). Event types: `skip-review-consumed`, `skip-pr-grind-consumed`, `review-skipped-none`, `narrative-fallback-triggered`, `short-circuit-pass`, `pr-fast-bypass`, `seatbelt-skip`. `seatbelt-skip` events (since seatbelt 1.8.0) carry `scanner` (e.g. `gitleaks`, `trivy`) and `reason` (the env var that tripped the skip, e.g. `SKIP_SEATBELT`, `SKIP_GITLEAKS`) — query with `jq 'select(.event=="seatbelt-skip") | {scanner,reason,head}' .claude/bypass-log.jsonl` to see which scanners are routinely bypassed
- **Dashboard script** (optional — provided by busdriver, not this repo):
  - `bash /path/to/busdriver/scripts/litmus-metrics-report.sh` — pass rate, severity distribution, iteration trends
  - Typical install path: `~/.claude/plugins/marketplaces/busdriver/scripts/litmus-metrics-report.sh` (adjust if your marketplaces directory differs). The script reads `.claude/review-metrics.jsonl` in the current working directory.

Review monthly to spot drift: scanners you keep bypassing, reviews that consistently FAIL on first iteration, or persistent short-circuit patterns.
```

## Key Decisions

- **Phase C runs after A and B but before D** — it needs Phase A (test info) and Phase B (CI info) to generate complete content. Running it earlier would miss CI workflows that Phase B just created
- **Under 100 lines** — CLAUDE.md is context tax on every conversation. Dense and factual beats comprehensive and long
- **Refresh preserves manual edits** — users add custom sections. Diff-and-merge, don't overwrite
- **No opinions, only facts** — CLAUDE.md documents what IS, not best practices or recommendations. Those belong in rules/ or skills/
- **Standalone invocable** — Phase C can run independently of A+B for repos that already have test + CI infrastructure but no CLAUDE.md

---

