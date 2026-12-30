#!/usr/bin/env bash
# The comment step in dependabot-auto-merge.yml must find its own earlier comment (#101).
# Runs the step's own --jq filter on comments in the shape `gh pr view --json comments` returns.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

filter=$(sed -n "s/.*--jq '\(.comments\[\] .*\)' 2>.*/\1/p" .github/workflows/dependabot-auto-merge.yml)
[[ -n "$filter" ]] || { echo "FAIL: no comment filter in dependabot-auto-merge.yml"; exit 1; }

got=$(jq -r "$filter" <<'EOF'
{"comments": [
  {"author": {"login": "github-actions"}, "body": "own"},
  {"author": {"login": "someone"}, "body": "a person"},
  {"author": {"login": "dependabot"}, "body": "another bot"}
]}
EOF
)
[[ "$got" == "own" ]] || { echo "FAIL: want only the workflow's own comment, got '$got'"; exit 1; }
echo "ok: the workflow finds its own comment and no other"
