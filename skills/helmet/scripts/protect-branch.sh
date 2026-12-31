#!/usr/bin/env bash
# protect-branch.sh — require these checks on the default branch. Run it after the workflows ran on a PR.
#
# USAGE: protect-branch.sh [--dry-run] [--shipping] --sha <full SHA> --test <check> OWNER/REPO [CHECK...]
#        protect-branch.sh --self-test
#   --sha         the full SHA of a commit the checks ran on, normally the PR head
#   --test        a required check that runs the tests; repeat it for more. A name cannot show that, so the
#                 user confirms it. One is needed: it is easy to require lint and scanners but no test
#   --shipping    Shipping mode; needed when the default branch has a verify-* skill
#   --dry-run     print the writes and change nothing
# A branch without protection gets helmet's defaults. On a protected branch it writes only the required checks
# (in Shipping mode also "strict" and enforce_admins), and each is pinned to the app that the lock names.
# It stops if the list lacks a check that the branch required when it was read.
#
# NOT SAFE while somebody else edits the protection of the same branch: the GitHub API has no conditional write,
# so an edit between the read and the write (about a second) is lost, as between two people on the settings page.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

get() { # sets BODY; returns 1 on a 404; stops on any other failure
  if BODY=$(gh api "$@" 2> "$TMP/err"); then return 0; fi
  if grep -q 'HTTP 404' "$TMP/err"; then return 1; fi
  die "cannot read $1: $(cat "$TMP/err")"
}

send() { # METHOD PATH [JSON]
  if [[ -n "$DRY" ]]; then PLANNED=1; echo "would $*"; return; fi
  printf '%s' "${3:-}" > "$TMP/body" || return 1
  gh api "$2" -X "$1" ${3:+--input "$TMP/body"} > /dev/null
}

names() { printf '%s\n' "$@" | jq -Rnc '[inputs] | unique'; } # not --args, which rejects a name that starts with "-"

required() { # the required checks in BODY; app_id -1 means that any app may report it
  jq -c '.required_status_checks | (.checks // []) as $c
    | $c + ((.contexts // []) - ($c | map(.context)) | map({context: .}))
    | map({context, app_id: (.app_id // -1)}) | sort_by(.context)' <<< "$BODY"
}

self_test() {
  export FX="$TMP/fx"
  # shellcheck disable=SC2329 # the child scripts call it
  gh() { # serves the files in $FX; logs each write and applies it to the protection
    if [[ " $* " == *" -X "* ]]; then
      if [[ " $* " == *" $(cat "$FX/fail") "* ]]; then echo "gh: refused (HTTP 500)" >&2; return 1; fi
      local body=null
      if [[ "${5:-}" == --input ]]; then body=$(jq -c . "$6"); fi
      echo "$1 $2 $3 $4${5:+ $body}" >> "$FX/log"
      if [[ -f "$FX/ignore" ]]; then return; fi
      jq -n --arg way "$4" --argjson body "$body" --slurpfile old <(cat "$FX/prot" 2> /dev/null) '
        if $way == "PUT" then $body | .enforce_admins = {enabled: .enforce_admins}
        elif $way == "PATCH" then $old[0] | .required_status_checks = $body
        else $old[0] | .enforce_admins = {enabled: true} end' > "$FX/new"
      mv "$FX/new" "$FX/prot"; return
    fi
    local f
    case "$2" in
      */check-runs*) f=runs ;;
      */contents/.cursor/skills*) f=skills ;;
      */contents/.github/required-checks.lock*) f=lock ;;
      */contents*) f=contents ;;
      */protection) f=prot ;;
      *) f=repo ;;
    esac
    cat "$FX/$f" 2> /dev/null || { cat "$FX/$f.err" >&2 2> /dev/null || echo "gh: Not Found (HTTP 404)" >&2; return 1; }
  }
  export -f gh
  lock() { # names; "bot" and "old" come from another app
    names "$@" | jq '{required: map({name: ., source_app: (if test("bot|old") then "bot" else "github-actions" end)})}' > "$FX/lock"
  }
  reset() { # a private repo with three checks and no protection
    rm -rf "$FX"; mkdir "$FX"; : > "$FX/log"; echo none > "$FX/fail"
    echo '{"default_branch":"main","private":true,"allow_auto_merge":false}' > "$FX/repo"; echo '[]' > "$FX/contents"
    # two pages, as "gh api --paginate" prints them
    echo '{"check_runs":[{"name":"test (a, b)","app":{"id":15368,"slug":"github-actions"}}]}
      {"check_runs":[{"name":"e2e","app":{"id":15368,"slug":"github-actions"}},{"name":"bot","app":{"id":7,"slug":"bot"}}]}' > "$FX/runs"
    echo 'gh: Branch not protected (HTTP 404)' > "$FX/prot.err"
    lock "test (a, b)" e2e
  }
  protected() { # CHECKS, a JSON list
    echo '{"required_status_checks":{"strict":false,"contexts":[],"checks":'"$1"'},"enforce_admins":{"enabled":false},"required_pull_request_reviews":{"required_approving_review_count":2}}' > "$FX/prot"
  }
  local failed=0 dry
  expect() { # NAME, "ok" or the error to find, the writes to find, arguments
    local name=$1 err=$2 writes=$3 out rc=0; shift 3
    out=$("$BASH" "$0" "$@" 2>&1) || rc=$?
    if [[ "$err" == ok ]]; then [[ "$rc" == 0 ]] || { echo "FAIL $name: $out"; failed=1; }
    elif [[ "$rc" == 0 || "$out" != *"$err"* ]]; then echo "FAIL $name: expected '$err', got ($rc) $out"; failed=1; fi
    if [[ "$(cat "$FX/log")" != "$writes" ]]; then echo "FAIL $name: writes were:"; cat "$FX/log"; failed=1; fi
  }
  local P="repos/o/r/branches/main/protection" T="test (a, b)" S
  S=$(printf "%040d" 0)
  local put="api $P -X PUT {\"required_status_checks\":{\"strict\":true,\"contexts\":[],\"checks\":[{\"context\":\"e2e\",\"app_id\":15368},{\"context\":\"$T\",\"app_id\":15368}]},\"enforce_admins\":false,\"required_pull_request_reviews\":null,\"restrictions\":null}"
  local pins="{\"strict\":true,\"checks\":[{\"context\":\"e2e\",\"app_id\":15368},{\"context\":\"$T\",\"app_id\":15368}]}"

  reset; expect "new protection" ok "$put" --sha "$S" --test "$T" o/r e2e
  reset; expect "dry run" ok "" --dry-run --sha "$S" --test "$T" o/r e2e
  reset; echo "$P" > "$FX/fail"
  expect "the write fails" "protection was not applied" "" --sha "$S" --test "$T" o/r e2e
  reset; touch "$FX/ignore"; expect "the write has no effect" "is not protected after the write" "$put" --sha "$S" --test "$T" o/r e2e
  reset; protected '[{"context":"e2e","app_id":15368}]'; touch "$FX/ignore"
  expect "somebody else changed the checks" "now requires something else" "api $P/required_status_checks -X PATCH {\"strict\":false,\"checks\":[{\"context\":\"e2e\",\"app_id\":15368},{\"context\":\"$T\",\"app_id\":15368}]}" --sha "$S" --test "$T" o/r e2e
  reset; expect "a branch name is not a commit" "--sha <full SHA>" "" --sha main --test "$T" o/r e2e
  reset; protected '[{"context":"bot","app_id":7}]'; lock "$T" bot
  expect "a protected branch only gets the new check" ok "api $P/required_status_checks -X PATCH {\"strict\":false,\"checks\":[{\"context\":\"bot\",\"app_id\":7},{\"context\":\"$T\",\"app_id\":15368}]}" --sha "$S" --test "$T" o/r bot
  reset; protected '[{"context":"e2e","app_id":15368}]'; lock e2e
  expect "nothing to change" ok "" --sha "$S" --test e2e o/r
  dry=$("$BASH" "$0" --dry-run --sha "$S" --test e2e o/r)
  if [[ "$dry" != *"nothing to write"* ]]; then echo "FAIL a dry run without a write: $dry"; failed=1; fi
  reset; protected '[{"context":"e2e","app_id":null}]'; lock e2e
  dry=$("$BASH" "$0" --dry-run --sha "$S" --test e2e o/r)
  if [[ "$dry" != *"would PATCH"* || "$dry" == *"nothing to write"* ]]; then echo "FAIL a dry run with a write: $dry"; failed=1; fi
  expect "a check that any app may report is pinned" ok "api $P/required_status_checks -X PATCH {\"strict\":false,\"checks\":[{\"context\":\"e2e\",\"app_id\":15368}]}" --sha "$S" --test e2e o/r
  expect "a name with a line break" "line break" "$(cat "$FX/log")" --sha "$S" --test $'e2e\nlint' o/r
  reset; protected '[{"context":"e2e","app_id":null},{"context":"old","app_id":null}]'
  expect "a live check is missing from the list" "old" "" --sha "$S" --test "$T" o/r e2e
  reset; echo '{"enforce_admins":{"enabled":true}}' > "$FX/prot"
  expect "protection without required checks" "turn on" "" --sha "$S" --test "$T" o/r e2e
  reset; echo 'gh: Not Found (HTTP 404)' > "$FX/prot.err"
  expect "protection cannot be read" "administrator" "" --sha "$S" --test "$T" o/r e2e
  reset; echo 'gh: Server Error (HTTP 500)' > "$FX/prot.err"
  expect "GitHub fails" "HTTP 500" "" --sha "$S" --test "$T" o/r e2e
  reset; lock "$T" typo; expect "a check that never ran" "typo" "" --sha "$S" --test "$T" o/r typo
  reset; expect "no test check" "--test" "" --sha "$S" o/r e2e
  reset; protected '[{"context":"old","app_id":null}]'; lock "$T" old
  expect "a required check no longer runs" "the lock names: old" "" --sha "$S" --test "$T" o/r old
  reset; protected '[{"context":"bot","app_id":9}]'; lock bot
  expect "a required test is pinned to another app" "takes these from another app than the lock says; the user must decide: bot" "" --sha "$S" --test bot o/r
  reset; protected '[{"context":"e2e","app_id":7}]'
  echo '{"check_runs":[{"name":"test (a, b)","app":{"id":15368,"slug":"github-actions"}},{"name":"e2e","app":{"id":7,"slug":"bot"}}]}' > "$FX/runs"
  expect "a live check comes from another app than the lock says" "the lock names: e2e" "" --sha "$S" --test "$T" o/r e2e
  reset; echo '{"check_runs":[{"name":"e2e","app":{"id":7,"slug":"bot"}}]}' > "$FX/runs"; lock e2e
  expect "a new test ran in another app than the lock says" "the lock names: e2e" "" --sha "$S" --test e2e o/r
  reset; lock -x e2e; expect "a name that starts with a dash" "the lock names: -x" "" --sha "$S" --test e2e o/r -x
  reset; lock e2e; sed 's/e2e/coverage/;s/github-actions/codecov/' "$FX/lock" > "$FX/lock2"; mv "$FX/lock2" "$FX/lock"
  echo '{"check_runs":[{"name":"coverage","app":{"id":15368,"slug":"github-actions"}}]}' > "$FX/runs"
  expect "an external check ran in Actions" "the lock names: coverage" "" --sha "$S" --test coverage o/r
  reset; echo '{"required":[{"name":"e2e","source_app":"github-actions"},{"name":"e2e","source_app":"bot"}]}' > "$FX/lock"
  expect "the lock names a check twice" "twice" "" --sha "$S" --test e2e o/r
  reset; echo '{"required":[{"name":"e2e"}]}' > "$FX/lock"
  expect "a lock entry without an app" "no source_app" "" --sha "$S" --test e2e o/r
  reset; lock bot; echo '{"check_runs":[{"name":"bot","app":{"id":7,"slug":"bot"}},{"name":"bot","app":{"id":8,"slug":"bot"}}]}' > "$FX/runs"
  expect "two apps with one name" "cannot tell which app" "" --sha "$S" --test bot o/r
  reset; lock e2e; expect "the lock differs" "differs from" "" --sha "$S" --test "$T" o/r e2e
  reset; echo '[{"type":"dir","name":"verify-r"}]' > "$FX/skills"; protected '[{"context":"e2e","app_id":null}]'
  expect "a Shipping repo needs --shipping" "this is a Shipping repo" "" --sha "$S" --test "$T" o/r e2e
  expect "Shipping mode pins and enforces" ok "api $P/required_status_checks -X PATCH $pins
api $P/enforce_admins -X POST" --shipping --sha "$S" --test "$T" o/r e2e
  reset; rm "$FX/lock"; expect "there is no lock" "there is no .github/required-checks.lock" "" --sha "$S" --test "$T" o/r e2e
  reset; echo '{"required":[{"name":"e2e","source_app":"codecov"}]}' > "$FX/lock"
  expect "Shipping mode needs a lock for GitHub Actions" "the lock says: {" "" --shipping --sha "$S" --test e2e o/r
  reset; lock "$T" bot; expect "Shipping mode needs GitHub Actions" "the lock says: {" "" --shipping --sha "$S" --test "$T" o/r bot
  reset; protected '[{"context":"e2e","app_id":7}]'
  expect "Shipping mode does not re-pin another app" "another app" "" --shipping --sha "$S" --test "$T" o/r e2e
  reset; echo '{"default_branch":"main","private":false}' > "$FX/repo"
  expect "Shipping mode needs a private repo" "private" "" --shipping --sha "$S" --test "$T" o/r e2e
  reset; echo '{"default_branch":"main","private":true,"allow_auto_merge":true}' > "$FX/repo"
  expect "Shipping mode needs auto-merge off" "auto-merge is not off" "" --shipping --sha "$S" --test "$T" o/r e2e
  reset; echo '{"default_branch":"main","private":true}' > "$FX/repo"
  expect "Shipping mode must see that auto-merge is off" "auto-merge is not off" "" --shipping --sha "$S" --test "$T" o/r e2e
  reset; echo '{"check_runs":[{"name":"bot","app":{"slug":"bot"}}]}' > "$FX/runs"; lock bot
  expect "a run without an app id" "the lock names: bot" "" --sha "$S" --test bot o/r
  reset; rm "$FX/contents"; expect "contents cannot be read" "contents" "" --sha "$S" --test "$T" o/r e2e
  [[ "$failed" == 0 ]] || exit 1
  echo "self-test: PASS"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
DRY="" PLANNED="" SHIPPING="" SHA="" TESTS=()
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --self-test) self_test; exit ;;
    --dry-run) DRY=1 ;;
    --shipping) SHIPPING=1 ;;
    --sha) [[ $# -ge 2 ]] || die "--sha needs a commit"; SHA=$2; shift ;;
    --test) [[ $# -ge 2 ]] || die "--test needs a check name"; TESTS+=("$2"); shift ;;
    *) die "unknown option $1" ;;
  esac
  shift
done
[[ "$SHA" =~ ^[0-9a-f]{40}$ && ${#TESTS[@]} -gt 0 && "${1:-}" == */* ]] \
  || die "usage: protect-branch.sh [--dry-run] [--shipping] --sha <full SHA> --test <check> OWNER/REPO [CHECK...]"
FULL=$1; shift
WANT=$(names "${TESTS[@]}" "$@")
jq -e 'all(test("\\S"))' <<< "$WANT" > /dev/null || die "a check name is empty"
[[ "${TESTS[*]}$*" != *$'\n'* ]] || die "a check name has a line break"

if [[ -n "$DRY" ]]; then echo "dry run: nothing is changed"; fi
get "repos/$FULL" || die "$FULL does not exist or you cannot read it"
BRANCH=$(jq -r .default_branch <<< "$BODY")
PRIVATE=$(jq -r .private <<< "$BODY")
CAN_AUTO_MERGE=$(jq -r .allow_auto_merge <<< "$BODY")
case "$BRANCH" in # the name goes into API paths as it is
  '' | *[!A-Za-z0-9._-]*) die "default branch '$BRANCH' needs URL-encoding; set its protection by hand" ;;
esac

if get "repos/$FULL/contents/.cursor/skills?ref=$BRANCH"; then
  VERIFY=$(jq -r 'any(.[]; .type == "dir" and (.name | startswith("verify-")))' <<< "$BODY")
  [[ "$VERIFY" != true || -n "$SHIPPING" ]] || die "this is a Shipping repo; run Step 1 of B1b in Shipping mode, then add --shipping"
else # GitHub also answers 404 when you may not read the contents
  get "repos/$FULL/contents?ref=$BRANCH" || die "cannot read the contents of $FULL"
fi
if [[ -n "$SHIPPING" ]]; then
  [[ "$PRIVATE" == true ]] || die "Shipping mode needs a private repo"
  [[ "$CAN_AUTO_MERGE" == false ]] || die "auto-merge is not off; run Step 1 of B1b in Shipping mode first"
fi

if get "repos/$FULL/contents/.github/required-checks.lock?ref=$SHA" -H "Accept: application/vnd.github.raw+json"; then
  LOCKED=$(jq -c '[.required[].name] | unique' <<< "$BODY") || die "cannot parse .github/required-checks.lock at $SHA"
  APPS=$(jq -c '.required | map({key: .name, value: .source_app}) | from_entries' <<< "$BODY")
  jq -e '.required | length == (map(.name) | unique | length)' <<< "$BODY" > /dev/null || die "the lock names a required check twice"
  jq -e 'all(.[]; type == "string" and . != "")' <<< "$APPS" > /dev/null || die "a required check in the lock has no source_app: $APPS"
  [[ "$LOCKED" == "$WANT" ]] || die "the list differs from .github/required-checks.lock at $SHA; make them equal first
  lock: $LOCKED
  list: $WANT"
  jq -e --arg ship "$SHIPPING" '$ship == "" or all(. == "github-actions")' <<< "$APPS" > /dev/null \
    || die "Shipping mode needs GitHub Actions to report every required check; the lock says: $APPS"
else
  die "there is no .github/required-checks.lock at $SHA; add it to the PR first (B1c)"
fi

gh api "repos/$FULL/commits/$SHA/check-runs?per_page=100" --paginate > "$TMP/runs" || die "cannot read the check runs of $SHA"

# Read this last, to keep the time until the write short.
if get "repos/$FULL/branches/$BRANCH/protection"; then
  jq -e .required_status_checks <<< "$BODY" > /dev/null \
    || die "$BRANCH is protected but requires no checks; turn on \"Require status checks to pass\" in its settings, then run this again"
  STRICT=$(jq .required_status_checks.strict <<< "$BODY")
  ENFORCED=$(jq .enforce_admins.enabled <<< "$BODY")
  LIVE=$(required)
elif grep -q 'Branch not protected' "$TMP/err"; then
  STRICT=true ENFORCED="" LIVE='[]'
else
  die "cannot read the protection of $BRANCH (it needs administrator access): $(cat "$TMP/err")"
fi
DROPPED=$(jq -r --argjson want "$WANT" 'map(.context) - $want | join(", ")' <<< "$LIVE")
[[ -z "$DROPPED" ]] || die "$BRANCH also requires: $DROPPED. Add these to the list, or let the user remove them first"
if [[ -n "$SHIPPING" ]]; then STRICT=true; fi

# The id of the app that the lock names for each check, if that app ran the check on this commit.
IDS=$(jq -cs --argjson apps "$APPS" '[.[].check_runs[]
  | select($apps[.name] == .app.slug and (.app.id | type) == "number" and (.app.slug != "github-actions" or .app.id == 15368)) | {key: .name, value: .app.id}]
  | unique | if length == (unique_by(.key) | length) then from_entries else error("two apps with one name") end' "$TMP/runs") \
  || die "cannot tell which app reports each check on $SHA"
REPINNED=$(jq -r --argjson ids "$IDS" 'map(select(.app_id != -1 and $ids[.context] and $ids[.context] != .app_id) | .context) | join(", ")' <<< "$LIVE")
[[ -z "$REPINNED" ]] || die "$BRANCH takes these from another app than the lock says; the user must decide: $REPINNED"
MISSING=$(jq -r --argjson ids "$IDS" '. - ($ids | keys) | join(", ")' <<< "$WANT")
[[ -z "$MISSING" ]] || die "these did not run on $SHA in the app that the lock names: $MISSING"

CHECKS=$(jq -c --argjson ids "$IDS" 'map({context: ., app_id: $ids[.]})' <<< "$WANT")
RULE=$(jq -nc --argjson strict "$STRICT" --argjson checks "$CHECKS" '{strict: $strict, checks: $checks}')

if [[ "$LIVE" == '[]' && -z "$ENFORCED" ]]; then
  send PUT "repos/$FULL/branches/$BRANCH/protection" "$(jq -c --arg ship "$SHIPPING" '{
    required_status_checks: {strict, contexts: [], checks}, enforce_admins: ($ship != ""),
    required_pull_request_reviews: null, restrictions: null}' <<< "$RULE")" || die "protection was not applied"
else
  if [[ "$CHECKS" != "$LIVE" || "$(jq .required_status_checks.strict <<< "$BODY")" != "$STRICT" ]]; then
    send PATCH "repos/$FULL/branches/$BRANCH/protection/required_status_checks" "$RULE" || die "the required checks were not changed"
  fi
  if [[ -n "$SHIPPING" && "$ENFORCED" != true ]]; then
    send POST "repos/$FULL/branches/$BRANCH/protection/enforce_admins" || die "enforce_admins was not turned on"
  fi
fi
if [[ -n "$DRY" ]]; then
  if [[ -z "$PLANNED" ]]; then echo "nothing to write: $BRANCH already requires $WANT"; fi
  exit
fi

# Read it back: GitHub, or somebody else, may have left something different.
get "repos/$FULL/branches/$BRANCH/protection" || die "$BRANCH is not protected after the write"
NOW=$(required)
[[ "$NOW" == "$CHECKS" && "$(jq .required_status_checks.strict <<< "$BODY")" == "$STRICT" ]] || die "$BRANCH now requires something else: $NOW"
[[ -z "$SHIPPING" || "$(jq .enforce_admins.enabled <<< "$BODY")" == true ]] || die "enforce_admins is not on"
echo "$BRANCH requires: $(jq -r 'join(", ")' <<< "$WANT")"
