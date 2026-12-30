# Phase D: CodeGraph Index

Build a tree-sitter-parsed symbol/call graph for the repo via [CodeGraph](https://github.com/colbymchenry/codegraph). Once indexed, any agent wired to codegraph answers structural questions ("where is X defined?", "what calls Y?", "what would break if I change Z?") directly from the index instead of fanning out grep/glob/Read subagents — the upstream benchmark reports ~35% cheaper, ~57% fewer tokens, ~71% fewer tool calls on larger codebases. Phase D builds (or refreshes) this repo's index; wiring codegraph into your agents is a separate one-time setup (see D0).

## When to Use

- Onboarding any repo that contains code in a codegraph-supported language — Phase D auto-runs after Phase C when the `codegraph` CLI is on PATH
- Refreshing the index after a large refactor — codegraph's built-in file watcher (~500 ms debounce after file write) normally keeps the index current, so manual refresh is rare. Manual `codegraph sync` matters mainly when the watcher cannot run (network mounts, WSL2 `/mnt`, `CODEGRAPH_NO_WATCH=1`) or after batch operations the watcher missed
- Adding code intelligence to a repo that already has tests + CI + CLAUDE.md but no `.codegraph/` index
- Auditing or refreshing a repo's index (re-running Phase D runs `codegraph sync` on an already-indexed repo and reports current index counts)

**Supported languages** (helmet's set **bolded**; full list per upstream README, verified against `src/extraction/languages/`):
**TypeScript/JavaScript**, **Python**, **Go**, **Rust**, **Swift**, Java, Kotlin, C#, C, C++, Dart, Ruby, Scala, Vue, Svelte, Liquid, Lua, Luau, PHP, Pascal/Delphi

## D0. Precondition Check

Phase D NEVER blocks the helmet run. If any precondition fails, print a single `[d] Skipped — <reason>` line and proceed cleanly.

| Check | How | If fails |
|-------|-----|----------|
| `codegraph` CLI on PATH | `command -v codegraph >/dev/null 2>&1` | Print install hint (below), emit `[d] Skipped — codegraph CLI not installed`, exit Phase D |
| Supported language detected | Detect codegraph-supported languages directly using the same signals as [A1a Language Detection](a-tests.md#a1a-language-detection) (config files first, file extensions as fallback) — proceed if any of TypeScript/JavaScript, Python, Go, Rust, Swift, Java, Kotlin, C#, C, C++, Dart, Ruby, Scala, Vue, Svelte, Liquid, Lua, Luau, PHP, Pascal/Delphi is present. When Phase D is chained after Phase A in the same helmet run, reuse Phase A's detection result to avoid double work | Emit `[d] Skipped — no codegraph-supported language detected`, exit Phase D |
| Repo is a git repo OR has source files | `git rev-parse --show-toplevel` succeeds OR Phase A counted source files | Emit `[d] Skipped — no source code to index`, exit Phase D |

**Install hint (shown only when the CLI is missing):**
```
CodeGraph is not installed. Install it once globally to enable Phase D on every helmet run:

  curl -fsSL https://raw.githubusercontent.com/colbymchenry/codegraph/main/install.sh | sh

After install completes, re-run /helmet — Phase D will pick up automatically.
Already have Node? `npm install -g @colbymchenry/codegraph` works on any version.
```

Do NOT auto-install the codegraph CLI on the user's behalf. The standalone installer drops files into `~/.codegraph/` and `~/.local/bin/`, which is a deliberate one-time decision the user should consent to.

**One-time agent wiring (prerequisite — NOT run by Phase D):** Phase D builds the index but does not register codegraph with your agents. Once per machine, wire every installed agent so each can query any repo's index:
```bash
codegraph install --target auto --location global --yes
```
`--target auto` detects and wires each installed agent (claude, cursor, codex, opencode, hermes, gemini, antigravity, kiro); `--location global` registers once for all repos. It's idempotent and machine-global — do it once, not per repo. Helmet does NOT run this automatically: it writes to your agents' global configs (`~/.claude.json`, `~/.codex/config.toml`, …), a deliberate one-time decision. If the index is built but wiring was skipped, the index exists but no agent can query it — Phase D's completion report (both first-install and re-run shapes) prints a reminder.

## D1. Capture Pre-Run Signal

Capture one pre-run signal before D2 mutates the repo: whether the per-repo index already exists. It chooses `codegraph init` (fresh build) vs `codegraph sync` (incremental refresh) for the index step, and drives the completion report's shape (first-install vs re-run).

| Signal | Detection | Means |
|--------|-----------|-------|
| Index DB | `./.codegraph/codegraph.db` exists | SQLite index already built — use `sync`, not `init` |

**Capture must happen BEFORE D2 runs AND in the same Bash invocation as the index step.** Two reasons:

1. The index step writes `.codegraph/codegraph.db`, so re-checking afterward always returns T and defeats the init-vs-sync branch.
2. Claude Code's Bash tool spawns a fresh process per call — shell variables (`SIGNAL_*`) do NOT persist across separate Bash invocations. D1, D2, D4, and the status read must therefore run as **one combined Bash call**.

See the combined snippet in D2 below — D1 lives at the top of that snippet, NOT as a separate Bash call.

**On the init-vs-sync branch:**

- Fresh repo, or an interrupted prior run (no `.codegraph/codegraph.db`): `codegraph init` builds the index from scratch.
- Existing index (signal T): `codegraph sync` refreshes incrementally, catching drift the watcher daemon may have missed (daemon down during a batch rename, network mount, `CODEGRAPH_NO_WATCH=1`).
- Both run with stdin redirected from `/dev/null` so they stay non-interactive even on a filesystem where the watch-fallback would otherwise prompt.

## D2. Build Repo Index (Unified)

Run D1's signal capture, the per-repo index build (init or sync), D4's gitignore append, and the final status read as a **single combined Bash invocation** — Claude Code's Bash tool spawns a fresh process per call, so the `SIGNAL_*` variable MUST stay in the same shell session. Phase D does NOT wire agents — that's a one-time `codegraph install` prerequisite (see D0); Phase D only builds this repo's index.

```bash
set -e  # backstops the few genuinely unguarded commands (notably the mktemp for the status tempfile — the SIGNAL_INDEX_DB assignment always exits 0 via `|| echo F`, so set -e never fires there); the index build, gitignore append, and status read are each downgraded with `|| printf ...` so a failure there still lets the completion report emit

# D1: capture the one pre-run signal (must precede the index step). Check the
# index DB file, NOT just the .codegraph/ dir — an interrupted prior run can
# leave the dir without a codegraph.db, and `sync` on a dir-without-db fails;
# requiring the db means that case correctly falls to `init` (fresh build).
SIGNAL_INDEX_DB=$([ -f .codegraph/codegraph.db ] && echo T || echo F)

# Emit the signal to stdout BEFORE D2 mutates state — the caller parses it out
# of the combined output to choose report shape (first-install vs re-run)
printf 'PHASE_D_SIGNAL SIGNAL_INDEX_DB=%s\n' "$SIGNAL_INDEX_DB"

# D2: build the per-repo index — Phase D's one job. init on a fresh repo, sync
# when .codegraph/codegraph.db already exists. stdin from /dev/null keeps both non-interactive
# even on a filesystem where the watch-fallback would otherwise prompt. Non-fatal:
# a stale watcher state or DB-lock contention from codegraph's own daemon
# shouldn't kill the rest of Phase D. The caller detects PHASE_D_SYNC_FAILED /
# PHASE_D_INDEX_FAILED in stdout and annotates the report accordingly. Agent
# wiring is NOT done here — it's a one-time `codegraph install` prerequisite (D0).
if [ "$SIGNAL_INDEX_DB" = "T" ]; then
  codegraph sync </dev/null || printf 'PHASE_D_SYNC_FAILED=1\n'
else
  codegraph init </dev/null || printf 'PHASE_D_INDEX_FAILED=1\n'
fi

# D4 (gitignore append) — non-fatal; idempotent across common variants.
# The grep covers: literal '.codegraph/', no trailing slash ('.codegraph'),
# leading slash ('/.codegraph/'), trailing whitespace, and inline comments
# (`.codegraph/  # local index`). Prevents duplicate appends on re-runs.
if ! ( [ -f .gitignore ] && grep -Eq '^[[:space:]]*/?\.codegraph/?([[:space:]]|#|$)' .gitignore ); then
  printf '\n# CodeGraph local index (regenerable from source — never commit)\n.codegraph/\n' >> .gitignore || printf 'PHASE_D_GITIGNORE_FAILED=1\n'
fi

# Status read — captured to a tempfile FIRST so a codegraph crash mid-write
# can't produce truncated JSON concatenated with the error sentinel. Only
# after a clean exit do we emit the JSON inside the BEGIN/END sentinels.
# Non-fatal: status failure (DB locked by concurrent watcher write, codegraph
# crash, etc.) shouldn't crash Phase D — the caller falls back to a "status
# unavailable" report variant via the error sentinel.
CG_STATUS_TMP=$(mktemp -t cg-status.XXXXXX)
trap 'rm -f "$CG_STATUS_TMP"' EXIT
printf 'PHASE_D_STATUS_BEGIN\n'
if codegraph status --json > "$CG_STATUS_TMP" 2>/dev/null; then
  cat "$CG_STATUS_TMP"
else
  printf '{"error":"status read failed"}'
fi
printf '\nPHASE_D_STATUS_END\n'
```

**Reading the signal + status back after the Bash call returns:** Claude parses three deterministic regions from the combined stdout:

1. `PHASE_D_SIGNAL SIGNAL_INDEX_DB=...` — the first output line, fixed prefix. Drives report-shape (first-install when F, re-run when T).
2. Between `PHASE_D_STATUS_BEGIN` and `PHASE_D_STATUS_END` sentinels — the `codegraph status --json` payload (or `{"error":...}` fallback on failure).
3. Optional fault flags: `PHASE_D_SYNC_FAILED=1` (the re-run `codegraph sync` failed; status counts reflect the pre-run index state and may be stale until the user manually re-runs `codegraph sync`); `PHASE_D_INDEX_FAILED=1` (the fresh `codegraph init` failed; no usable index was built — the failing command's stderr appears in the raw Bash output alongside the fault flag, not in a structured stdout region; surface it and tell the user to re-run `codegraph init`); `PHASE_D_GITIGNORE_FAILED=1` (gitignore append failed; user must add `.codegraph/` manually).

Shell variables themselves do not survive the Bash call's exit — the stdout-emission is the only persistence channel.

Use the combined block above as Phase D's primary action. The standalone commands shown below are for human reference and documentation only — they omit D1's signal capture, the init-vs-sync branch, and the gitignore step.

```bash
# Phase D's actual action — build this repo's index:
codegraph init </dev/null                                 # or: codegraph sync, if .codegraph/codegraph.db already exists

# One-time per machine — wire codegraph into your agents (NOT run by Phase D;
# without it the index builds but no agent can query it). See the D0 prerequisite:
codegraph install --target auto --location global --yes
```

Phase D runs only `codegraph init`/`sync`, which does the following (verified against the `codegraph` CLI v0.9.9):

1. **Builds the project index** — `codegraph init` creates `.codegraph/` at the repo root and parses every supported source file with tree-sitter, persisting the symbol/edge graph to a local SQLite database. On a re-run, `codegraph sync` refreshes it incrementally.
2. **Stays non-interactive** — `init` has no `--yes` flag and can prompt for a watch-fallback decision on filesystems where live watching can't be set up (network mount, WSL2 `/mnt`, `CODEGRAPH_NO_WATCH=1`); the `</dev/null` redirect feeds EOF so the run can't hang. `init` only *builds* the index — ongoing auto-refresh is handled by codegraph's watcher daemon (`.codegraph/daemon.pid`/`daemon.sock`), which runs alongside the MCP server (`codegraph serve --mcp`) once an agent opens the project. If no agent has the server open, the index does not refresh on its own — pick up drift with `codegraph sync`.

The one-time `codegraph install` (run separately — see the D0 prerequisite) is what makes the index *reachable*: it registers codegraph in each detected agent's global config (table below) plus Claude Code's `~/.claude/settings.json` auto-allow. That install writes nothing into the repo; Phase D's only repo writes are the `.codegraph/` index and the `.gitignore` entry (D4).

**What the one-time `codegraph install` writes** (global config per agent; `--target auto` only touches installed ones):

| Agent | File | Notes |
|-------|------|-------|
| claude | `~/.claude.json` (MCP) + `~/.claude/settings.json` (auto-allow) | `{ "mcpServers": { "codegraph": { "type": "stdio", "command": "codegraph", "args": ["serve", "--mcp"] } } }` |
| cursor | `~/.cursor/mcp.json` | args include `--path ${workspaceFolder}` so the server resolves the active project |
| codex | `~/.codex/config.toml` | `[mcp_servers.codegraph]` TOML block |
| opencode | `~/.config/opencode/opencode.jsonc` | `mcp.codegraph` entry |
| hermes | `~/.hermes/config.yaml` | `mcp_servers.codegraph` + `mcp-codegraph` toolset |
| gemini / antigravity / kiro | their respective global config paths | written only when detected |

**The only per-repo artifact:**

| Path | Purpose | Idempotent behavior |
|------|---------|---------------------|
| `./.codegraph/` | SQLite database of parsed symbols + edges (gitignored — see D4) | First-build on fresh repo via `init`; on re-run `sync` refreshes incrementally |

**First-run index timing (single-threaded, per-project):**

| Repo size | Approximate timing |
|-----------|---------------------|
| <500 source files | seconds |
| 500–3,000 | <1 min |
| 3,000–10,000 | 1–3 min |
| >10,000 | 3–10 min |

Stream the codegraph output so the user can see progress on large repos. Do NOT background the command — Phase D's completion report depends on `codegraph status --json` returning real counts.

**Why the one-time install uses `--location global --target auto`:** this machine runs multiple agents (Claude Code, Codex CLI, Gemini/Antigravity, etc.), and each reads its own config file — a per-repo `.mcp.json` only wires Claude Code, leaving every other agent blind to the index. `--target auto` detects and wires all of them; `--location global` registers once for every repo instead of re-writing config into each one. Because it's global and effectively static (it changes only when you add or remove an agent), it belongs *outside* Phase D — running it on every helmet invocation would re-touch global config for no gain. That's why Phase D builds the index only and leaves wiring as a one-time prerequisite.

**What the auto-allow covers:** the seven pre-permitted tools are codegraph's query and navigation surface — symbol search, call-graph traversal (`callers`, `callees`), impact analysis, single-node inspection, composite context, and index status. Two of them (`codegraph_node` and `codegraph_context`) can optionally return source snippets when the caller passes `includeCode=true` — in routine "where is X defined" queries this is benign, but be aware the auto-allow is not a hard read-only gate; it's "allow the normal index-query surface." The two tools that bulk-return data (`codegraph_explore`, which returns source verbatim across multiple symbols; and `codegraph_files`, which returns the project file tree) are deliberately NOT pre-allowed by codegraph's installer — they prompt the first time Claude Code calls them. Do NOT pass `--no-permissions` (would force the user to approve every search query interactively).

**On failure:** if the index step (`init`/`sync`) fails, it is downgraded to `PHASE_D_INDEX_FAILED=1` / `PHASE_D_SYNC_FAILED=1` rather than aborting, so the completion report still emits; report the stderr and tell the user to re-run `codegraph init`. Phase D does not roll back partial state — a half-built `.codegraph/` is easier to inspect and rebuild (`rm -rf .codegraph && codegraph init </dev/null`) than to undo. The most common build failures are out-of-memory on very large repos (codegraph documents a `--max-memory` flag) and individual files with unsupported syntax (codegraph logs and skips them, then continues — these are warnings, not errors).

**Index step rationale (already embedded in D2's combined block):** the `if [ "$SIGNAL_INDEX_DB" = "T" ]; then codegraph sync ...; else codegraph init ...; fi` branch builds the index fresh on the first run (`SIGNAL_INDEX_DB=F`) and refreshes it incrementally on a re-run (`T`), catching drift the file watcher may have missed (daemon down during a batch rename, network-mount filesystem, `CODEGRAPH_NO_WATCH=1`). Do NOT execute `codegraph init` or `codegraph sync` as a separate Bash call here — the branch is already in the combined block above.

## D3. Manual Override Commands

D2's unified block handles every signal state correctly. Reach for the targeted commands below only when the user explicitly requests a manual override (debug workflow, force rebuild, repair after codegraph upgrade):

| User scenario | Command | Notes |
|---------------|---------|-------|
| "Force rebuild from scratch — the index seems corrupted" | `rm -rf .codegraph && codegraph init </dev/null` | Re-creates the index from source; global agent wiring is untouched |
| "Just refresh the index, don't touch anything else" | `codegraph sync </dev/null` | Incremental refresh only; safe to run repeatedly |
| "Re-wire an agent I just installed" | `codegraph install --target auto --location global --yes` | Idempotent; picks up newly-installed agents, no-ops on already-wired ones |

**`codegraph init` builds the index by default** (the old `-i`/`--index` flag is now a deprecated no-op). It can prompt for the watch-fallback when the file watcher cannot run, so helmet always invokes it with stdin redirected from `/dev/null` to stay non-interactive — keep that redirect on any scripted `init`/`sync`.

## D4. Gitignore Append (Reference — Already Embedded in D2)

D4's gitignore append is part of D2's combined Bash block (the conditional starting with `if ! ( [ -f .gitignore ] && grep -Eq '^[[:space:]]*/?\.codegraph/?([[:space:]]|#|$)' .gitignore ); then ...` — extended regex idempotent across `.codegraph/`, `.codegraph`, `/.codegraph/`, and inline-comment variants). Do NOT execute this step as a separate Bash call — the combined block already handles it idempotently and emits `PHASE_D_GITIGNORE_FAILED=1` to stdout on failure (read-only FS, permission error).

**Rationale (why this step exists):** the `.codegraph/` directory contains a SQLite database derived deterministically from source files. Committing it would balloon the repo, churn diffs on every edit, and produce merge conflicts on every branch sync. Local-only is the only sensible mode. The combined block creates `.gitignore` if absent — some repos rely entirely on global gitignore, so a missing project `.gitignore` is normal; in that case the block writes a new one with just the codegraph entry (no boilerplate ignores, that's the user's call).

## Phase D Complete: CodeGraph Index

Read `codegraph status --json` for the report numbers. Verified fields (from `src/bin/codegraph.ts`):

| Field | Type | Use |
|-------|------|-----|
| `fileCount` | number | Indexed file count |
| `nodeCount` | number | Total symbol/node count |
| `edgeCount` | number | Total relationship count |
| `dbSizeBytes` | number | SQLite DB size on disk |
| `languages` | string[] | Languages with any indexed files |
| `pendingChanges` | `{added, modified, removed}` | Counts of files awaiting sync |
| `backend` | string | SQLite backend (e.g., `node-sqlite`) |
| `journalMode` | string | `wal` is healthy; anything else means reads can block on writes |
| `nodesByKind` | object | Breakdown of node kinds (function, class, method, etc.) |

Report format (first-install):
```text
✅ Phase D complete — CodeGraph index built

**Indexed:** <fileCount> files · <nodeCount> nodes · <edgeCount> edges
**Languages:** <languages joined with ", ">
**Index size:** <dbSizeBytes formatted as MB>
**Index location:** .codegraph/ (gitignored)

Try it: in any agent session in this repo, ask "where is <Symbol> defined?" or "what calls <Symbol>?" — it answers from the index in one MCP call instead of running grep.
→ One-time setup: if codegraph isn't wired into your agents yet, run `codegraph install --target auto --location global --yes` once — without it the index exists but no agent can query it.
```
(The first-install report always shows the one-time-setup line — Phase D builds the index but does not wire agents, and it has no cheap way to know whether wiring already happened, so it reminds rather than assumes.)

Report format (re-run — parsed `PHASE_D_SIGNAL` showed `SIGNAL_INDEX_DB=T` pre-D2):
```text
✅ Phase D re-run — CodeGraph index refreshed

**Indexed:** <fileCount> files · <nodeCount> nodes · <edgeCount> edges
**Pending sync:** <pendingChanges.added + modified + removed> files
  (append `(sync failed — counts may be stale)` if `PHASE_D_SYNC_FAILED=1` was also emitted)
→ Reachable only if codegraph is wired into your agents — one-time `codegraph install --target auto --location global --yes` if you haven't.
```
(Both reports carry the wiring reminder: Phase D builds `.codegraph/` but never wires agents and never checks, so even a re-run with an existing index can't assume wiring happened.)
The re-run shape is selected when the parsed `PHASE_D_SIGNAL` showed `SIGNAL_INDEX_DB=T`. Reminder: `SIGNAL_INDEX_DB` is parsed from stdout's `PHASE_D_SIGNAL` line — the shell variable itself did not survive the Bash call's exit.

If `journalMode != "wal"`, append a warning line: `⚠ Journal mode is "<journalMode>" — reads may block on writes; this filesystem (network mount, WSL2 /mnt) doesn't support WAL.`

If `pendingChanges.added + modified + removed > 0` after the re-run `codegraph sync`, append a hint: `→ <count> file(s) still pending — run `codegraph sync` again or check the file watcher.`

When Phase D is skipped, emit a single one-line `[d] Skipped — <reason>` and proceed to the helmet wrap-up summary.

## Key Decisions

- **Phase D runs last** — reuses Phase A's language detection when chained in the same helmet run; runs its own D0 detection when invoked standalone. Functionally decoupled from B and C: no CI involvement and no CLAUDE.md write — Phase D no longer touches CLAUDE.md
- **Phase D builds the index only; wiring is a one-time prerequisite** — agent registration (`codegraph install --target auto --location global`) is machine-global and effectively static, so it lives *outside* Phase D — run once per machine, not on every helmet invocation. Phase D's only write is the per-repo `.codegraph/` index (`init`/`sync`); D0 surfaces the one-time install command and the first-install report reminds the user if it hasn't been done. The global install, when run, wires every detected agent (Claude Code, Cursor, Codex, …) via `--target auto`, so each agent — not just Claude Code — can query the index
- **Auto-allow the query surface, not source-bulk** — Pre-permits the seven query/navigation tools (`search`, `context`, `callers`, `callees`, `impact`, `node`, `status`). Two of them (`node`, `context`) optionally surface source snippets via `includeCode=true`; not a hard read-only gate, but matches what routine "where is X" queries actually need. The two bulk tools (`explore` for verbatim source across symbols, `files` for the project file tree) are not pre-allowed and prompt on first use
- **Fail-soft** — Phase D never blocks Phase A/B/C value. If codegraph is missing, fails, or skipped, helmet still ships test infra + CI/CD + CLAUDE.md cleanly
- **No auto-install of the CLI** — `curl … install.sh | sh` is a one-time decision the user consents to. Auto-installing would surprise users with `~/.codegraph/` and `~/.local/bin/codegraph` files they didn't expect
- **`.codegraph/` is gitignored, not committed** — The index is derived deterministically from source; committing it inflates the repo and produces merge conflicts on every edit
- **Idempotent by design** — re-running Phase D on an already-indexed repo runs `codegraph sync`, a safe incremental refresh that no-ops when nothing changed and surfaces the current index status
- **Standalone invocable** — Phase D can run independently of A/B/C for repos that already have everything except a CodeGraph index
