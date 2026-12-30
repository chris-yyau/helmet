#### P. Admin Bypass Audit (all repos with `enforce_admins: false`)

Detects commits pushed directly to `main` without a PR — i.e., admin bypasses of the required-status-checks gate. Creates a GitHub Issue with label `admin-bypass` and emits a workflow warning annotation.

**Why this exists:** With `enforce_admins: false` (solo-dev default), GitHub branch protection does NOT apply to repo admins. Any "BLOCK" gate enforced by branch protection is advisory for admins (direct push + `gh pr merge --admin` both bypass). This workflow makes those bypasses visible and auditable after the fact, so the honest "BLOCK vs advisory" labeling can be operationalized instead of left as documentation.

**Workflow** (`.github/workflows/bypass-audit.yml`): install it with "Install a Workflow" in `SKILL.md`.

**Detection logic:**
1. If actor is a bot (`[bot]` suffix or `github-actions`) → skip. **IDENTITY-based skip only** — never skip on commit-message content (`[skip ci]` / `chore(release)` are attacker-controllable; legitimate release commits are authored by a bot actor and are already skipped by this rule).
2. Read the pushed commit list from `$GITHUB_EVENT_PATH` (the event JSON on disk) with `jq` — **never** `toJSON(github.event.commits)` through an env var (a large push can exceed the runner env/ARG_MAX limit and make the step fail to exec before any audit logic runs). **Fail the run** if the payload is unreadable / not JSON / `.commits` is not an array (indeterminate); a valid-but-empty list falls back to HEAD.
3. **Audit every pushed commit, not just HEAD** (a multi-commit direct push whose HEAD is PR-associated would otherwise hide earlier commits). Capped at `MAX_AUDIT=256`; on overflow, **fail the run** so the unaudited remainder isn't silently passed. For each commit, look up `/commits/{sha}/pulls`.
4. **If `gh api` fails OR returns a non-array → indeterminate → fail the run** (durable red-X in Actions history). Capture stderr separately (not `2>&1`) so a benign warning can't manufacture a false indeterminate. Never silently skip, never coerce a garbled response into a false-positive bypass issue.
5. Count **only PRs MERGED INTO main** (`merged_at != null` AND `base.ref == "main"`) — `/commits/{sha}/pulls` also returns PRs that merely *contain* the commit, so a commit living on an unmerged/other-branch PR must not read as "no bypass".
6. Commits with no merged-into-main PR → direct-push bypass → accumulate into **ONE summary issue** (no per-commit issue spam / content-creation rate-limit). **No dedup** (mutable issue metadata is an unsafe suppression primitive — see below / ADR-0001).

**Known limitations (accepted):**
- `gh pr merge --admin` associates the merge commit with a PR, so this won't flag admin-merges — that is pr-grind's authorized path, logged to `.claude/bypass-log.jsonl`.
- A native CI-skip marker (`[skip ci]`, `[skip actions]`, …) in the head commit suppresses the whole workflow run. **Not an audit gap:** for org-owned repos the **GitHub org audit log** (`protected_branch.policy_override` events) is the authoritative, tamper-proof trail — this workflow is a convenience layer. A post-hoc "sweep" was evaluated and rejected (a workflow can't distinguish legitimate automation from a forged bypass after the fact).
- Detective, not preventive: runs after the push lands.
- **No dedup.** Issue title/body are mutable (anyone with `issues:write` can pre-create or edit a matching issue — even an author filter is defeated by editing a bot-authored issue), so a title/SHA dedup is an insider-editable suppression primitive. A duplicate issue on a rare manual re-run is the safer trade. See ADR-0001.

**Key points:**
- **Creates a permanent audit trail** — GitHub Issues are durable, searchable, and trigger notifications. Step-summary-only alerts get forgotten.
- **Label `admin-bypass`** is auto-created on first run (idempotent). Enables filtering: `gh issue list --label admin-bypass`.
- **Never interpolates `${{ github.event.* }}` into shell** (workflow injection prevention): the actor name is passed via the `env:` block and quoted; the commit list and messages are read from `$GITHUB_EVENT_PATH` with `jq` (file data, never a shell-expanded expression).
- **Honest about scope** — see "Known limitations (accepted)" above for what it does not catch.

**N/A condition:** If `enforce_admins: true` on the repo's branch protection, this workflow provides no value (admins can't bypass in the first place). Safe to omit.

